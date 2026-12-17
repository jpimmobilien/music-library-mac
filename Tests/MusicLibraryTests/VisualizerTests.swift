import XCTest
import AppKit
import AudioToolbox
import MLCore
import MLStore
import MLVisualizer
@testable import MusicLibrary

/// Vollbild-Seite ohne AppKit: merkt sich, was der Visualizer anfordert.
@MainActor
final class FakeVisualizerWindows: VisualizerWindowHosting {
    var calls: [String] = []
    var lastRect: CGRect?
    func showFullscreen(from rect: CGRect?) { calls.append("vollbild"); lastRect = rect }
    func leaveFullscreen() { calls.append("vollbild verlassen") }
    func dismissAll() { calls.append("schließen") }
}

/// Music Visualizer (2.8.1): genau zwei Darstellungen (Fenster im Hauptfenster, Vollbild), Theme-Wechsel, Lage des
/// Fensters, Aufbereitung des Audiosignals (über den echten Pegelabgriff), Ausklingen bei Pause, Shader aller fünf
/// Themes (Übersetzen, Bild, Unterschiede, Reaktion) und Messung.
@MainActor
final class VisualizerTests: XCTestCase {

    private func makeModel() -> (AppModel, FakeVisualizerWindows) {
        let model = AppModel(store: try! LibraryStore.inMemory(), demo: true)
        let fake = FakeVisualizerWindows()
        model.visualizer.windows = fake
        model.settings.visualizerMode = .window
        model.settings.visualizerTheme = .spectrumGlass
        return (model, fake)
    }

    // MARK: Ein/Aus und Darstellungen

    func testToggleAndModesWithoutInterruptingPlayback() {
        let (model, fake) = makeModel()
        let vis = model.visualizer!
        let playingBefore = model.player.isPlaying
        XCTAssertFalse(vis.isOn)
        XCTAssertEqual(VisualizerMode.allCases, [.window, .fullscreen], "genau zwei Darstellungen")

        // Fenster im Hauptfenster: rein SwiftUI, kein eigenes macOS-Fenster
        vis.toggle()
        XCTAssertTrue(vis.isOn)
        XCTAssertEqual(vis.presentedMode, .window)
        XCTAssertTrue(fake.calls.isEmpty, "kein separates Fenster")

        // Vollbild öffnet sich dort, wo das Fenster liegt
        let rect = CGRect(x: 600, y: 300, width: 520, height: 320)
        vis.panelRectInWindow = rect
        vis.setMode(.fullscreen)
        XCTAssertEqual(vis.presentedMode, .fullscreen)
        XCTAssertEqual(fake.calls.last, "vollbild")
        XCTAssertEqual(fake.lastRect, rect)
        XCTAssertEqual(model.settings.visualizerMode, .fullscreen, "Darstellung wird gespeichert")
        // Esc / Schaltfläche: zurück ins Fenster
        vis.exitFullscreen()
        XCTAssertEqual(vis.presentedMode, .window)
        XCTAssertEqual(fake.calls.last, "vollbild verlassen")
        XCTAssertEqual(model.settings.visualizerMode, .window)

        // Vollbild über das grüne Ampellicht bzw. Mission Control verlassen
        vis.setMode(.fullscreen)
        vis.windowDidEnterFullscreen()
        XCTAssertEqual(vis.presentedMode, .fullscreen)
        vis.windowDidExitFullscreen()
        XCTAssertEqual(vis.presentedMode, .window)
        XCTAssertEqual(model.settings.visualizerMode, .window)
        XCTAssertTrue(vis.isOn)

        // Doppelklick: Vollbild ein und wieder aus
        vis.toggleFullscreen()
        XCTAssertEqual(vis.presentedMode, .fullscreen)
        vis.toggleFullscreen()
        XCTAssertEqual(vis.presentedMode, .window)

        // Vollbild-Fenster schließen (⌘W) = aus; der Umschalter startet in der zuletzt verwendeten Darstellung
        vis.setMode(.fullscreen)
        vis.windowDidClose()
        XCTAssertFalse(vis.isOn)
        vis.toggle()
        XCTAssertEqual(vis.presentedMode, .fullscreen)
        vis.toggle()
        XCTAssertFalse(vis.isOn)
        XCTAssertEqual(fake.calls.last, "schließen")
        XCTAssertEqual(model.player.isPlaying, playingBefore, "Wiedergabe unberührt")
    }

    func testPanelFrameIsStoredAndFitsTheWindow() {
        let (model, _) = makeModel()
        let vis = model.visualizer!
        XCTAssertEqual(model.settings.visualizerPanel, VisualizerPanelFrame())
        // Verschoben und vergrößert (wie am Ende einer Bewegung)
        let f = VisualizerPanelFrame.from(x: 100, y: 40, width: 700, height: 400, in: 1200, 700)
        vis.savePanel(f)
        XCTAssertEqual(model.settings.visualizerPanel, f)
        let r = f.rect(in: 1200, 700)
        XCTAssertEqual(r.x, 100, accuracy: 0.5)
        XCTAssertEqual(r.y, 40, accuracy: 0.5)
        XCTAssertEqual(r.width, 700, accuracy: 0.5)
        // Kleineres Hauptfenster: bleibt vollständig sichtbar
        let small = f.rect(in: 500, 300)
        XCTAssertLessThanOrEqual(small.x + small.width, 500.5)
        XCTAssertLessThanOrEqual(small.y + small.height, 300.5)
        // Über den Neustart
        let decoded = AppSettings.decode(from: model.settings.encoded())
        XCTAssertEqual(decoded.visualizerPanel, f)
    }

    func testThemeSelectionIsStoredAndCycles() {
        let (model, _) = makeModel()
        let vis = model.visualizer!
        vis.setTheme(.prismDimension)
        XCTAssertEqual(model.settings.visualizerTheme, .prismDimension)
        vis.cycleTheme(1)
        XCTAssertEqual(model.settings.visualizerTheme, .spectrumGlass, "nach dem letzten wieder das erste")
        vis.cycleTheme(-1)
        XCTAssertEqual(model.settings.visualizerTheme, .prismDimension)
        // Gespeichert über den Neustart: Einstellungen kodieren und wieder lesen
        model.settings.visualizerMode = .fullscreen
        let decoded = AppSettings.decode(from: model.settings.encoded())
        XCTAssertEqual(decoded.visualizerTheme, .prismDimension)
        XCTAssertEqual(decoded.visualizerMode, .fullscreen)
        XCTAssertEqual(VisualizerTheme.allCases.count, 5)
    }

    // MARK: Werte für den Shader

    func testUniformLayoutMatchesShader() {
        XCTAssertEqual(MemoryLayout<VisualizerUniforms>.size, 480)
        XCTAssertEqual(MemoryLayout<VisualizerUniforms>.offset(of: \VisualizerUniforms.tint), 48)
        XCTAssertEqual(MemoryLayout<VisualizerUniforms>.offset(of: \VisualizerUniforms.bands), 96)
        XCTAssertEqual(MemoryLayout<VisualizerUniforms>.offset(of: \VisualizerUniforms.peaks), 288)
        XCTAssertEqual(VisualizerShaderSource.functionNames.count, VisualizerTheme.allCases.count)
        for t in VisualizerTheme.allCases {
            XCTAssertTrue(VisualizerShaderSource.source.contains("fragment float4 \(VisualizerShaderSource.functionNames[t.shaderIndex])("))
        }
    }

    /// Echter Pegelabgriff: Sinus im Bass bzw. in den Höhen über `capture` (wie im Audio-Thread) → Spektrum → Analyse.
    func testRealSignalPathBassHighsAndPause() {
        let meter = LevelMeter()
        meter.sampleRate = 44_100
        meter.enabled = true
        let feed = VisualizerFeed()
        let frames = 512
        let abl = AudioBufferList.allocate(maximumBuffers: 2)
        let left = UnsafeMutablePointer<Float>.allocate(capacity: frames)
        let right = UnsafeMutablePointer<Float>.allocate(capacity: frames)
        defer { left.deallocate(); right.deallocate(); free(abl.unsafeMutablePointer) }
        abl[0] = AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(frames * 4), mData: left)
        abl[1] = AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(frames * 4), mData: right)
        var phase = 0.0
        var now = 1000.0
        func play(_ freq: Double, seconds: Double, amplitude: Float = 0.5) -> VisualizerUniforms {
            var u = VisualizerUniforms()
            let blocks = Int(seconds * 44_100 / Double(frames))
            for _ in 0..<blocks {
                for i in 0..<frames {
                    let v = amplitude * Float(sin(phase))
                    left[i] = v
                    right[i] = v
                    phase += 2 * .pi * freq / 44_100
                }
                meter.capture(abl.unsafeMutablePointer, frames: frames)
                now += Double(frames) / 44_100
                u = feed.step(now: now, source: meter, playing: true)
            }
            return u
        }
        let bassU = play(60, seconds: 2)
        print(String(format: "[Visualizer] 60 Hz: Bass %.2f Mitten %.2f Höhen %.2f", bassU.b.x, bassU.b.y, bassU.b.z))
        XCTAssertGreaterThan(bassU.b.x, 0.5)
        XCTAssertLessThan(bassU.b.z, 0.2)
        XCTAssertTrue(feed.isActive)
        let highU = play(8_000, seconds: 2)
        print(String(format: "[Visualizer] 8 kHz: Bass %.2f Mitten %.2f Höhen %.2f", highU.b.x, highU.b.y, highU.b.z))
        XCTAssertGreaterThan(highU.b.z, 0.35)
        XCTAssertLessThan(highU.b.x, 0.2)
        // Pause: keine neuen Abtastwerte → alles klingt ruhig aus, danach darf die Darstellung ruhen
        var u = highU
        for _ in 0..<150 {
            now += 1.0 / 60
            u = feed.step(now: now, source: meter, playing: false)
        }
        XCTAssertLessThan(u.b.z, 0.05)
        XCTAssertFalse(feed.isActive)
        // Fortsetzen: reagiert sofort wieder
        let again = play(60, seconds: 0.5)
        XCTAssertGreaterThan(again.b.x, 0.3)
    }

    func testFeedStepIsCheapAndStable() {
        let feed = VisualizerFeed()
        feed.demo = true
        var now = 50.0
        let start = CACurrentMediaTime()
        var u = VisualizerUniforms()
        for _ in 0..<20_000 {
            now += 1.0 / 60
            u = feed.step(now: now, source: nil, playing: true)
        }
        let perStep = (CACurrentMediaTime() - start) / 20_000 * 1_000_000
        print(String(format: "[Visualizer] Aufbereitung je Bild: %.2f µs", perStep))
        XCTAssertLessThan(perStep, 200)
        XCTAssertTrue(u.b.x.isFinite && u.c.y.isFinite)
    }

    // MARK: Shader (Metal)

    private func renderer() throws -> VisualizerRenderer {
        guard let r = VisualizerRenderer.shared else {
            print("[Visualizer] kein Metal-Gerät – Shader-Prüfung übersprungen")
            throw XCTSkip("kein Metal-Gerät")
        }
        return r
    }

    private func pixels(_ image: CGImage) -> [UInt8] {
        var data = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let ctx = CGContext(data: &data, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return data
    }

    private func stats(_ p: [UInt8]) -> (mean: Double, spread: Double) {
        var sum = 0.0, sq = 0.0
        var n = 0.0
        for i in stride(from: 0, to: p.count, by: 4) {
            let l = 0.2126 * Double(p[i]) + 0.7152 * Double(p[i + 1]) + 0.0722 * Double(p[i + 2])
            sum += l; sq += l * l; n += 1
        }
        let mean = sum / n
        return (mean, (sq / n - mean * mean).squareRoot())
    }

    private func difference(_ a: [UInt8], _ b: [UInt8]) -> Double {
        var d = 0.0
        for i in 0..<min(a.count, b.count) where i % 4 != 3 { d += abs(Double(a[i]) - Double(b[i])) }
        return d / Double(a.count / 4 * 3)
    }

    /// Bild nach einer kurzen Folge (das Feedback braucht ein paar Bilder) – Beispielsignal, wahlweise fester Pegel.
    private func image(_ r: VisualizerRenderer, _ theme: VisualizerTheme, dark: Bool, bass: Float? = nil, time: Double = 12.4) throws -> [UInt8] {
        let count = 40
        let shots = r.renderSequence(theme: theme, width: 320, height: 180, count: count, frame: { i in
            var u = VisualizerUniforms()
            VisualizerFeed.fillDemo(&u, time: time - Double(count - 1 - i) / 60)
            if let bass {
                u.b = SIMD4(bass, bass * 0.8, bass * 0.6, bass)
                u.d = SIMD4(bass, bass * 0.8, bass * 0.6, u.d.w)
                withUnsafeMutableBytes(of: &u.bands) { raw in
                    let p = raw.baseAddress!.assumingMemoryBound(to: Float.self)
                    for k in 0..<48 { p[k] = bass * (k < 12 ? 1 : 0.3) }
                }
                u.c.x = bass
            }
            u.a.w = dark ? 1 : 0
            u.tint = SIMD4(0.83, 0.34, 0.44, 1)
            return u
        }, capture: { $0 == count - 1 })
        let img = try XCTUnwrap(shots.last?.1, "Bild für \(theme.label)")
        return pixels(img)
    }

    func testAllFiveShadersCompileAndDrawDistinctImages() throws {
        let r = try renderer()
        print("[Visualizer] Gerät: \(r.device.name) · Apple-GPU \(r.isAppleGPU)")
        if let error = r.prepareSynchronously() { XCTFail("Shader: \(error)"); return }
        var images: [VisualizerTheme: [UInt8]] = [:]
        for t in VisualizerTheme.allCases {
            let dark = try image(r, t, dark: true)
            let s = stats(dark)
            print(String(format: "[Visualizer] %@ dunkel: Helligkeit %.1f, Streuung %.1f", t.label, s.mean, s.spread))
            XCTAssertGreaterThan(s.spread, 6, "\(t.label): sichtbare Gestaltung, keine leere Fläche")
            images[t] = dark
            if !t.alwaysDark {
                let light = try image(r, t, dark: false)
                let sl = stats(light)
                print(String(format: "[Visualizer] %@ hell: Helligkeit %.1f, Streuung %.1f", t.label, sl.mean, sl.spread))
                XCTAssertGreaterThan(sl.mean, s.mean + 40, "\(t.label): heller Hintergrund im hellen Modus")
                XCTAssertGreaterThan(sl.spread, 9, "\(t.label): auch hell deutlich zu sehen")
            } else {
                // Immer dunkel: der helle Modus ändert nichts
                let light = try image(r, t, dark: false)
                XCTAssertLessThan(abs(stats(light).mean - s.mean), 4, "\(t.label) bleibt dunkel")
            }
        }
        // Eigenständige Gestaltung: jedes Theme unterscheidet sich deutlich von jedem anderen
        let all = VisualizerTheme.allCases
        for i in 0..<all.count {
            for j in (i + 1)..<all.count {
                let d = difference(images[all[i]]!, images[all[j]]!)
                XCTAssertGreaterThan(d, 8, "\(all[i].label) und \(all[j].label) zu ähnlich (\(d))")
            }
        }
    }

    func testShadersReactToTheMusic() throws {
        let r = try renderer()
        for t in VisualizerTheme.allCases {
            let quiet = try image(r, t, dark: true, bass: 0.02)
            let loud = try image(r, t, dark: true, bass: 0.95)
            let d = difference(quiet, loud)
            print(String(format: "[Visualizer] %@: Unterschied leise/laut %.1f", t.label, d))
            XCTAssertGreaterThan(d, 1.5, "\(t.label) reagiert auf Bass und Bänder")
            // Bewegung: zwei Zeitpunkte unterscheiden sich
            let a = try image(r, t, dark: true, time: 10)
            let b = try image(r, t, dark: true, time: 11.5)
            XCTAssertGreaterThan(difference(a, b), 0.3, "\(t.label) bewegt sich")
        }
    }

    func testGPUCostPerFrame() throws {
        let r = try renderer()
        for t in VisualizerTheme.allCases {
            let hd = r.measure(theme: t, width: 1920, height: 1080, frames: 40) ?? -1
            let small = r.measure(theme: t, width: 1000, height: 600, frames: 40) ?? -1
            print(String(format: "[Visualizer] GPU %@: 1920×1080 %.2f ms, 1000×600 %.2f ms", t.label, hd, small))
        }
    }
}
