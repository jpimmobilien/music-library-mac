import Foundation
import Metal
import MetalKit
import CoreGraphics
import QuartzCore
import MLCore

/// Metal-Darstellung des Music Visualizers (2.8): ein Satz Pipelines für die fünf Themes, übersetzt einmal im
/// Hintergrund. Gezeichnet wird ein bildschirmfüllendes Dreieck; die Werte gehen per `setFragmentBytes` an den
/// Shader (448 Byte, keine Puffer je Bild).
final class VisualizerRenderer: @unchecked Sendable {
    /// Gemeinsame Instanz (nil ohne Metal-Gerät).
    static let shared: VisualizerRenderer? = VisualizerRenderer()

    let device: MTLDevice
    let queue: MTLCommandQueue
    let pixelFormat: MTLPixelFormat = .bgra8Unorm
    /// Apple Silicon (gemeinsamer Speicher) – mehr Bildpunkte, sonst sparsamer.
    let isAppleGPU: Bool

    private let lock = NSLock()
    private var pipelines: [Int: MTLRenderPipelineState] = [:]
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
    var isReady: Bool { locked { !pipelines.isEmpty } }
    /// Zeitpunkt, ab dem gezeichnet werden kann (für das weiche Einblenden).
    var readyAt: CFTimeInterval? { locked { readyTime } }
    /// Fehler beim Übersetzen (sollte nie vorkommen – Tests prüfen es).
    var failure: String? { locked { failureText } }
    /// Gleitender Mittelwert der GPU-Zeit je Bild (ms), für die Anpassung der Auflösung.
    var gpuMillis: Double { locked { gpuAverage } }

    /// Shader im Hintergrund übersetzen (einmal; weitere Aufrufe tun nichts).
    func prepare() {
        let start = locked { () -> Bool in
            guard pipelines.isEmpty, !compiling else { return false }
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
    func prepareSynchronously() -> String? {
        if isReady { return nil }
        return buildPipelines()
    }

    private func buildPipelines() -> String? {
        do {
            let options = MTLCompileOptions()
            options.fastMathEnabled = true
            let library = try device.makeLibrary(source: VisualizerShaderSource.source, options: options)
            guard let vertex = library.makeFunction(name: "vis_vertex") else { throw RendererError.missing("vis_vertex") }
            var built: [Int: MTLRenderPipelineState] = [:]
            for (i, name) in VisualizerShaderSource.functionNames.enumerated() {
                guard let fragment = library.makeFunction(name: name) else { throw RendererError.missing(name) }
                let d = MTLRenderPipelineDescriptor()
                d.label = name
                d.vertexFunction = vertex
                d.fragmentFunction = fragment
                d.colorAttachments[0].pixelFormat = pixelFormat
                built[i] = try device.makeRenderPipelineState(descriptor: d)
            }
            locked {
                pipelines = built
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

    /// Ein Bild in einen Render-Durchgang zeichnen.
    func encode(theme: VisualizerTheme, uniforms: inout VisualizerUniforms, pass: MTLRenderPassDescriptor, into commandBuffer: MTLCommandBuffer) {
        guard let pipeline = locked({ pipelines[theme.shaderIndex] }),
              let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        encoder.setRenderPipelineState(pipeline)
        withUnsafeBytes(of: &uniforms) { raw in
            encoder.setFragmentBytes(raw.baseAddress!, length: raw.count, index: 0)
        }
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
    }

    /// GPU-Zeit eines Bildes melden (aus dem Abschluss-Handler, beliebiger Thread).
    func report(gpuSeconds: Double) {
        guard gpuSeconds > 0, gpuSeconds < 1 else { return }
        locked {
            gpuAverage = gpuAverage == 0 ? gpuSeconds * 1000 : gpuAverage * 0.85 + gpuSeconds * 1000 * 0.15
        }
    }

    // MARK: Außerhalb des Bildschirms (Vorschaubilder, Tests, Messung)

    /// Ein Bild als CGImage (sRGB). Übersetzt die Shader bei Bedarf sofort.
    func renderImage(theme: VisualizerTheme, uniforms: VisualizerUniforms, width: Int, height: Int) -> CGImage? {
        guard prepareSynchronously() == nil, width > 0, height > 0 else { return nil }
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: pixelFormat, width: width, height: height, mipmapped: false)
        desc.usage = [.renderTarget, .shaderRead]
        desc.storageMode = .managed
        guard let texture = device.makeTexture(descriptor: desc), let cb = queue.makeCommandBuffer() else { return nil }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        var u = uniforms
        u.a.x = Float(width)
        u.a.y = Float(height)
        encode(theme: theme, uniforms: &u, pass: pass, into: cb)
        if let blit = cb.makeBlitCommandEncoder() {
            blit.synchronize(resource: texture)
            blit.endEncoding()
        }
        cb.commit()
        cb.waitUntilCompleted()
        let rowBytes = width * 4
        var data = Data(count: rowBytes * height)
        data.withUnsafeMutableBytes { raw in
            texture.getBytes(raw.baseAddress!, bytesPerRow: rowBytes, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        }
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: rowBytes,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: info, provider: provider, decode: nil,
                       shouldInterpolate: true, intent: .defaultIntent)
    }

    /// Messung: `frames` Bilder in eine Textur zeichnen und die mittlere GPU-Zeit je Bild (ms) liefern.
    func measure(theme: VisualizerTheme, width: Int, height: Int, frames: Int) -> Double? {
        guard prepareSynchronously() == nil else { return nil }
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: pixelFormat, width: width, height: height, mipmapped: false)
        desc.usage = [.renderTarget]
        desc.storageMode = .private
        guard let texture = device.makeTexture(descriptor: desc) else { return nil }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        var u = VisualizerUniforms()
        u.tint.w = 1
        var total = 0.0
        var counted = 0
        let demo = VisualizerFeed.demoSignal()
        for f in 0..<frames {
            guard let cb = queue.makeCommandBuffer() else { return nil }
            u.a = SIMD4(Float(width), Float(height), Float(f) / 60, 1)
            u.b = SIMD4(demo.bass, demo.mid, demo.high, demo.level)
            u.c = SIMD4(Float(f % 30) / 30, Float(f) / 60, 0.5, 1)
            encode(theme: theme, uniforms: &u, pass: pass, into: cb)
            cb.commit()
            cb.waitUntilCompleted()
            let t = cb.gpuEndTime - cb.gpuStartTime
            if f >= 3, t > 0 { total += t; counted += 1 }
        }
        return counted > 0 ? total / Double(counted) * 1000 : nil
    }
}
