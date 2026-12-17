import Foundation
import Metal
import CoreGraphics
import QuartzCore
import MLCore

/// Metal-Darstellung des Music Visualizers. Je Bild zwei Durchgänge: das Theme zeichnet in eine Feedback-Textur und
/// liest dabei das vorige Bild (Spuren, Tunnel, Farbsäume), dann bringt ein kleiner Shader das Ergebnis auf den
/// Bildschirm. Die Shader werden einmal im Hintergrund übersetzt. Werte gehen per `setFragmentBytes` an die GPU
/// (480 Byte, keine Puffer je Bild).
public final class VisualizerRenderer: @unchecked Sendable {
    /// Gemeinsame Instanz (nil ohne Metal-Gerät).
    public static let shared: VisualizerRenderer? = VisualizerRenderer()

    public let device: MTLDevice
    public let queue: MTLCommandQueue
    /// Pixelformat des Bildschirms.
    public static let drawablePixelFormat: MTLPixelFormat = .bgra8Unorm
    /// Pixelformat der Feedback-Texturen (Gleitkomma: weiche Spuren ohne Farbstufen).
    public static let feedbackPixelFormat: MTLPixelFormat = .rgba16Float
    /// Apple Silicon – mehr Bildpunkte, sonst sparsamer.
    public let isAppleGPU: Bool

    private let lock = NSLock()
    private var themePipelines: [Int: MTLRenderPipelineState] = [:]
    private var presentPipeline: MTLRenderPipelineState?
    private var compiling = false
    private var failureText: String?
    private var readyTime: CFTimeInterval?
    private var gpuAverage: Double = 0

    private func locked<R>(_ body: () -> R) -> R {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    private init?() {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { return nil }
        self.device = device
        self.queue = queue
        queue.label = "Music Visualizer"
        isAppleGPU = device.supportsFamily(.apple7)
    }

    /// Fertig übersetzt?
    public var isReady: Bool { locked { presentPipeline != nil } }
    /// Zeitpunkt, ab dem gezeichnet werden kann (für das weiche Einblenden).
    public var readyAt: CFTimeInterval? { locked { readyTime } }
    /// Fehler beim Übersetzen (sollte nie vorkommen – Tests prüfen es).
    public var failure: String? { locked { failureText } }
    /// Gleitender Mittelwert der GPU-Zeit je Bild (ms), für die Anpassung der Auflösung.
    public var gpuMillis: Double { locked { gpuAverage } }

    /// Shader im Hintergrund übersetzen (einmal; weitere Aufrufe tun nichts).
    public func prepare() {
        let start = locked { () -> Bool in
            guard presentPipeline == nil, !compiling else { return false }
            compiling = true
            return true
        }
        guard start else { return }
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            _ = buildPipelines()
        }
    }

    /// Shader sofort übersetzen (Tests, Vorschaubilder). Rückgabe: Fehlertext oder nil.
    @discardableResult
    public func prepareSynchronously() -> String? {
        if isReady { return nil }
        return buildPipelines()
    }

    private func buildPipelines() -> String? {
        do {
            let options = MTLCompileOptions()
            options.fastMathEnabled = true
            let library = try device.makeLibrary(source: VisualizerShaderSource.source, options: options)
            guard let vertex = library.makeFunction(name: VisualizerShaderSource.vertexFunction) else { throw RendererError.missing("vis_vertex") }
            var built: [Int: MTLRenderPipelineState] = [:]
            for (i, name) in VisualizerShaderSource.functionNames.enumerated() {
                guard let fragment = library.makeFunction(name: name) else { throw RendererError.missing(name) }
                let d = MTLRenderPipelineDescriptor()
                d.label = name
                d.vertexFunction = vertex
                d.fragmentFunction = fragment
                d.colorAttachments[0].pixelFormat = Self.feedbackPixelFormat
                built[i] = try device.makeRenderPipelineState(descriptor: d)
            }
            guard let presentFn = library.makeFunction(name: VisualizerShaderSource.presentFunction) else { throw RendererError.missing("vis_present") }
            let pd = MTLRenderPipelineDescriptor()
            pd.label = "vis_present"
            pd.vertexFunction = vertex
            pd.fragmentFunction = presentFn
            pd.colorAttachments[0].pixelFormat = Self.drawablePixelFormat
            let present = try device.makeRenderPipelineState(descriptor: pd)
            locked {
                themePipelines = built
                presentPipeline = present
                compiling = false
                readyTime = CACurrentMediaTime()
            }
            return nil
        } catch {
            let text = "\(error)"
            locked {
                compiling = false
                failureText = text
            }
            NSLog("[Visualizer] Shader nicht übersetzt: %@", text)
            return text
        }
    }

    private enum RendererError: Error, CustomStringConvertible {
        case missing(String)
        var description: String {
            switch self { case .missing(let n): return "Shader-Funktion fehlt: \(n)" }
        }
    }

    // MARK: Zeichenfläche (Feedback)

    /// Feedback-Zustand einer Zeichenfläche: zwei Texturen im Wechsel. Beim Ändern der Größe wird höchstens alle
    /// 0,1 s neu angelegt (dazwischen gestreckt); das letzte Bild wird dabei übernommen – kein Aufblitzen.
    public final class Canvas {
        fileprivate var textures: [MTLTexture] = []
        fileprivate var index = 0
        fileprivate var needsClear = true
        /// Bisheriges Bild nach dem Neuanlegen (Quelle für genau ein Bild).
        fileprivate var carry: MTLTexture?
        private var lastAllocation: CFTimeInterval = 0
        public private(set) var width = 0
        public private(set) var height = 0

        public init() {}

        /// Alles vergessen (z. B. beim Einschalten).
        public func reset() { needsClear = true }

        fileprivate func ensure(device: MTLDevice, width w: Int, height h: Int) {
            let w = max(w, 1), h = max(h, 1)
            guard w != width || h != height || textures.count != 2 else { return }
            let now = CACurrentMediaTime()
            let big = textures.count != 2 || Double(w * h) > Double(width * height) * 1.6 || Double(w * h) < Double(width * height) * 0.4
            guard big || now - lastAllocation > 0.1 else { return }
            let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: VisualizerRenderer.feedbackPixelFormat, width: w, height: h, mipmapped: false)
            desc.usage = [.renderTarget, .shaderRead]
            desc.storageMode = .private
            let fresh = (0..<2).compactMap { _ in device.makeTexture(descriptor: desc) }
            guard fresh.count == 2 else { return }
            carry = textures.count == 2 && !needsClear ? textures[index] : nil
            textures = fresh
            width = w
            height = h
            index = 0
            lastAllocation = now
            if carry == nil { needsClear = true }
        }
    }

    /// Ein Bild in `target` (Bildschirm oder Textur im `drawablePixelFormat`) zeichnen.
    public func encode(theme: VisualizerTheme, uniforms: inout VisualizerUniforms, canvas: Canvas, target: MTLTexture, into commandBuffer: MTLCommandBuffer) {
        let pipes = locked { (themePipelines[theme.shaderIndex], presentPipeline) }
        guard let themePipe = pipes.0, let presentPipe = pipes.1 else { return }
        canvas.ensure(device: device, width: target.width, height: target.height)
        guard canvas.textures.count == 2 else { return }
        if canvas.needsClear {
            let clear = MTLRenderPassDescriptor()
            clear.colorAttachments[0].texture = canvas.textures[canvas.index]
            clear.colorAttachments[0].loadAction = .clear
            clear.colorAttachments[0].storeAction = .store
            let g = 0.955 * (1 - Double(uniforms.a.w))
            clear.colorAttachments[0].clearColor = MTLClearColor(red: g, green: g * 0.995, blue: min(1, g * 1.02), alpha: 1)
            commandBuffer.makeRenderCommandEncoder(descriptor: clear)?.endEncoding()
            canvas.needsClear = false
        }
        let src = canvas.carry ?? canvas.textures[canvas.index]
        let dst = canvas.textures[1 - canvas.index]
        canvas.carry = nil
        // 1. Theme mit Feedback (in der Größe der Feedback-Texturen)
        uniforms.a.x = Float(canvas.width)
        uniforms.a.y = Float(canvas.height)
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = dst
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        if let enc = commandBuffer.makeRenderCommandEncoder(descriptor: pass) {
            enc.setRenderPipelineState(themePipe)
            withUnsafeBytes(of: &uniforms) { raw in enc.setFragmentBytes(raw.baseAddress!, length: raw.count, index: 0) }
            enc.setFragmentTexture(src, index: 0)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            enc.endEncoding()
        }
        uniforms.a.x = Float(target.width)
        uniforms.a.y = Float(target.height)
        // 2. Auf das Ziel
        let present = MTLRenderPassDescriptor()
        present.colorAttachments[0].texture = target
        present.colorAttachments[0].loadAction = .dontCare
        present.colorAttachments[0].storeAction = .store
        if let enc = commandBuffer.makeRenderCommandEncoder(descriptor: present) {
            enc.setRenderPipelineState(presentPipe)
            withUnsafeBytes(of: &uniforms) { raw in enc.setFragmentBytes(raw.baseAddress!, length: raw.count, index: 0) }
            enc.setFragmentTexture(dst, index: 0)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            enc.endEncoding()
        }
        canvas.index = 1 - canvas.index
    }

    /// GPU-Zeit eines Bildes melden (aus dem Abschluss-Handler, beliebiger Thread).
    public func report(gpuSeconds: Double) {
        guard gpuSeconds > 0, gpuSeconds < 1 else { return }
        locked {
            gpuAverage = gpuAverage == 0 ? gpuSeconds * 1000 : gpuAverage * 0.85 + gpuSeconds * 1000 * 0.15
        }
    }

    // MARK: Außerhalb des Bildschirms (Vorschaubilder, Tests, Werkzeug)

    private func makeTarget(width: Int, height: Int) -> MTLTexture? {
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: Self.drawablePixelFormat, width: width, height: height, mipmapped: false)
        desc.usage = [.renderTarget, .shaderRead]
        desc.storageMode = .managed
        return device.makeTexture(descriptor: desc)
    }

    private func image(from texture: MTLTexture) -> CGImage? {
        let w = texture.width, h = texture.height
        let rowBytes = w * 4
        var data = Data(count: rowBytes * h)
        data.withUnsafeMutableBytes { raw in
            texture.getBytes(raw.baseAddress!, bytesPerRow: rowBytes, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
        }
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: rowBytes,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: info, provider: provider, decode: nil,
                       shouldInterpolate: true, intent: .defaultIntent)
    }

    /// Eine Bildfolge zeichnen; `frame(i)` liefert die Werte je Bild, `capture(i)` sagt, welche Bilder gebraucht
    /// werden. Das Feedback läuft über die ganze Folge (wie auf dem Bildschirm).
    public func renderSequence(theme: VisualizerTheme, width: Int, height: Int, count: Int,
                               frame: (Int) -> VisualizerUniforms, capture: (Int) -> Bool) -> [(Int, CGImage)] {
        guard prepareSynchronously() == nil, width > 0, height > 0, let target = makeTarget(width: width, height: height) else { return [] }
        let canvas = Canvas()
        var out: [(Int, CGImage)] = []
        for i in 0..<count {
            guard let cb = queue.makeCommandBuffer() else { break }
            var u = frame(i)
            u.a.x = Float(width)
            u.a.y = Float(height)
            encode(theme: theme, uniforms: &u, canvas: canvas, target: target, into: cb)
            let wanted = capture(i)
            if wanted, let blit = cb.makeBlitCommandEncoder() {
                blit.synchronize(resource: target)
                blit.endEncoding()
            }
            cb.commit()
            if wanted || i == count - 1 {
                cb.waitUntilCompleted()
                if wanted, let img = image(from: target) { out.append((i, img)) }
            }
        }
        return out
    }

    /// Ein Standbild (Vorschaubilder der App): `warmup` Bilder mit dem Beispielsignal, damit Spuren entstehen.
    public func renderImage(theme: VisualizerTheme, base: VisualizerUniforms, time: Double, width: Int, height: Int, warmup: Int = 75) -> CGImage? {
        let frames = renderSequence(theme: theme, width: width, height: height, count: warmup, frame: { i in
            var u = base
            VisualizerFeed.fillDemo(&u, time: time - Double(warmup - 1 - i) / 60)
            return u
        }, capture: { $0 == warmup - 1 })
        return frames.last?.1
    }

    /// Messung: mittlere GPU-Zeit je Bild (ms) in voller Pipeline (Theme mit Feedback + Bildschirm-Durchgang).
    public func measure(theme: VisualizerTheme, width: Int, height: Int, frames: Int) -> Double? {
        guard prepareSynchronously() == nil else { return nil }
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: Self.drawablePixelFormat, width: width, height: height, mipmapped: false)
        desc.usage = [.renderTarget]
        desc.storageMode = .private
        guard let target = device.makeTexture(descriptor: desc) else { return nil }
        let canvas = Canvas()
        var total = 0.0
        var counted = 0
        for f in 0..<frames {
            guard let cb = queue.makeCommandBuffer() else { return nil }
            var u = VisualizerUniforms()
            VisualizerFeed.fillDemo(&u, time: Double(f) / 60 + 5)
            u.a.x = Float(width)
            u.a.y = Float(height)
            encode(theme: theme, uniforms: &u, canvas: canvas, target: target, into: cb)
            cb.commit()
            cb.waitUntilCompleted()
            let t = cb.gpuEndTime - cb.gpuStartTime
            if f >= 3, t > 0 { total += t; counted += 1 }
        }
        return counted > 0 ? total / Double(counted) * 1000 : nil
    }
}
