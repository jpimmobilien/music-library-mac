import SwiftUI
import AppKit
import MLCore

// Music Visualizer (2.8): Ein/Aus, Theme und Darstellung (Fenster, erweitert, Vollbild) sowie die Aufbereitung
// des Audiosignals für die Darstellung. Theme und Darstellung stehen in den Einstellungen (bleiben über den
// Neustart erhalten); ob der Visualizer läuft, nicht – die App startet immer ohne.

/// Werte eines Bildes für den Shader – feste Größe (448 Byte), wird an Ort und Stelle beschrieben.
/// Aufbau wie `VisUniforms` im Shader: nur `SIMD4<Float>`, damit Swift und Metal dieselbe Anordnung haben.
struct VisualizerUniforms {
    /// x: Breite, y: Höhe (Pixel), z: Zeit (s), w: dunkel (0/1)
    var a = SIMD4<Float>(1, 1, 0, 1)
    /// Bass, Mitten, Höhen, Gesamtpegel (0…1)
    var b = SIMD4<Float>(0, 0, 0, 0)
    /// x: Bass-Impuls, y: Fluss (musikabhängige Zeit), z: Energie, w: Bewegung (1 normal, kleiner bei „Bewegung reduzieren“)
    var c = SIMD4<Float>(0, 0, 0, 1)
    /// Akzentfarbe (rgb), w: Vorschau (1 = kleine Vorschau)
    var tint = SIMD4<Float>(0.96, 0.45, 0.62, 0)
    /// 48 Bänder (je vier in einem Vektor)
    var bands: (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>,
                SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>) =
        (.zero, .zero, .zero, .zero, .zero, .zero, .zero, .zero, .zero, .zero, .zero, .zero)
    /// Spitzenwerte der Bänder (fallen langsam)
    var peaks: (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>,
                SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>) =
        (.zero, .zero, .zero, .zero, .zero, .zero, .zero, .zero, .zero, .zero, .zero, .zero)

    static let bandCount = 48
}

/// Bereitet das Audiosignal einmal je Bild auf – gemeinsam für alle sichtbaren Visualizer-Flächen (Hauptansicht und
/// Vorschauen). Keine Speicheranforderungen je Bild: Spektrum, Bänder und Spitzen liegen in festen Puffern.
/// Nur im Hauptthread verwenden (wie die Ansichten, die zeichnen).
final class VisualizerFeed {
    static let shared = VisualizerFeed()

    private let analyzer = VisualizerAnalyzer()
    private let magnitudes = UnsafeMutablePointer<Float>.allocate(capacity: LevelMeter.spectrumBins)
    private let bandBuffer = UnsafeMutablePointer<Float>.allocate(capacity: VisualizerAnalyzer.bandCount)
    private let peakBuffer = UnsafeMutablePointer<Float>.allocate(capacity: VisualizerAnalyzer.bandCount)
    private let peakHold = UnsafeMutablePointer<Float>.allocate(capacity: VisualizerAnalyzer.bandCount)
    private var lastStep: TimeInterval = 0
    private var clock: Double = 0
    private var flow: Double = 0
    private var pulse: Float = 0
    /// Ersatzsignal für Vorschaubilder und Tests (ohne Wiedergabe): Bänder und Bass/Mitten/Höhen.
    var demo: DemoSignal?
    /// Zuletzt gelieferte Werte (für Vorschauen im selben Bild).
    private(set) var current = VisualizerUniforms()
    /// Wurde gerade Musik analysiert (oder klingt noch etwas aus)?
    private(set) var isActive = false

    struct DemoSignal {
        var bands: [Float]
        var bass: Float
        var mid: Float
        var high: Float
        var level: Float
        var beat: Float
        var time: Double
    }

    init() {
        magnitudes.initialize(repeating: 0, count: LevelMeter.spectrumBins)
        bandBuffer.initialize(repeating: 0, count: VisualizerAnalyzer.bandCount)
        peakBuffer.initialize(repeating: 0, count: VisualizerAnalyzer.bandCount)
        peakHold.initialize(repeating: 0, count: VisualizerAnalyzer.bandCount)
    }

    /// Neuer Abschnitt (Einschalten): ruhig beginnen, Aussteuerung neu einmessen.
    func reset() {
        analyzer.reset()
        for i in 0..<VisualizerAnalyzer.bandCount {
            bandBuffer[i] = 0
            peakBuffer[i] = 0
            peakHold[i] = 0
        }
        pulse = 0
        lastStep = 0
        isActive = false
    }

    /// Werte für ein Bild. Mehrere Aufrufe im selben Bild (≤ 4 ms) rechnen nur einmal.
    func step(now: TimeInterval, meter: LevelMeter?, playing: Bool) -> VisualizerUniforms {
        if lastStep > 0, now - lastStep < 0.004 { return current }
        let dt = lastStep > 0 ? min(max(now - lastStep, 0), 0.1) : 1.0 / 60
        lastStep = now
        clock += dt
        if clock > 3600 { clock -= 3600 }
        var u = current
        if let demo {
            for i in 0..<VisualizerAnalyzer.bandCount { bandBuffer[i] = i < demo.bands.count ? demo.bands[i] : 0 }
            for i in 0..<VisualizerAnalyzer.bandCount { peakBuffer[i] = min(1, bandBuffer[i] + 0.06) }
            u.b = SIMD4(demo.bass, demo.mid, demo.high, demo.level)
            pulse = demo.beat
            flow = demo.time * 0.6
            u.a.z = Float(demo.time)
            isActive = true
        } else {
            let fresh = playing && (meter?.spectrum(into: magnitudes) ?? false)
            let binWidth = (meter?.sampleRate ?? 44_100) / Double(LevelMeter.spectrumSize)
            if fresh {
                analyzer.process(magnitudes: UnsafeBufferPointer(start: magnitudes, count: LevelMeter.spectrumBins), binWidth: binWidth, dt: dt)
            } else {
                analyzer.process(magnitudes: nil as UnsafeBufferPointer<Float>?, binWidth: binWidth, dt: dt)
            }
            analyzer.copyBands(into: bandBuffer)
            // Spitzen: halten kurz, fallen dann mit zunehmender Geschwindigkeit
            for i in 0..<VisualizerAnalyzer.bandCount {
                let v = bandBuffer[i]
                if v >= peakBuffer[i] {
                    peakBuffer[i] = v
                    peakHold[i] = 0.35
                } else if peakHold[i] > 0 {
                    peakHold[i] -= Float(dt)
                } else {
                    peakBuffer[i] = max(v, peakBuffer[i] - Float(dt) * 0.55)
                }
            }
            u.b = SIMD4(analyzer.bass, analyzer.mid, analyzer.high, analyzer.level)
            // Weicher Impuls: steigt mit dem Bass-Impuls, klingt in ≈ 0,4 s aus
            pulse = max(analyzer.beat, pulse * Float(exp(-dt / 0.4)))
            // Musikabhängige Zeit: in Ruhe langsam, mit Musik lebhafter (nie ruckartig)
            flow += dt * (0.22 + 0.9 * Double(analyzer.energy))
            u.a.z = Float(clock)
            isActive = !analyzer.isQuiet || pulse > 0.01
        }
        if flow > 10_000 { flow -= 10_000 }
        u.c.x = pulse
        u.c.y = Float(flow)
        u.c.z = (u.b.x + u.b.y + u.b.z) / 3
        Self.copy(bandBuffer, into: &u.bands)
        Self.copy(peakBuffer, into: &u.peaks)
        current = u
        return u
    }

    private static func copy(_ src: UnsafeMutablePointer<Float>, into dst: inout (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>,
                                                                                     SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>,
                                                                                     SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>)) {
        withUnsafeMutableBytes(of: &dst) { raw in
            raw.baseAddress!.copyMemory(from: src, byteCount: VisualizerAnalyzer.bandCount * MemoryLayout<Float>.size)
        }
    }

    /// Beispielsignal direkt in die Werte schreiben (Vorschauen ohne Wiedergabe) – ohne Speicheranforderung.
    static func fillDemo(_ u: inout VisualizerUniforms, time: Double) {
        withUnsafeMutableBytes(of: &u.bands) { raw in
            let p = raw.baseAddress!.assumingMemoryBound(to: Float.self)
            for i in 0..<VisualizerAnalyzer.bandCount { p[i] = demoBand(i, time: time) }
        }
        withUnsafeMutableBytes(of: &u.peaks) { raw in
            let p = raw.baseAddress!.assumingMemoryBound(to: Float.self)
            for i in 0..<VisualizerAnalyzer.bandCount { p[i] = min(1, demoBand(i, time: time) + 0.06) }
        }
        let beat = Float(pow(max(0, sin(time * 3.6)), 8))
        u.b = SIMD4(0.55 + 0.2 * Float(sin(time * 1.9)), 0.5 + 0.12 * Float(sin(time * 1.1)), 0.35 + 0.15 * Float(sin(time * 2.7)), 0.6)
        u.c.x = beat
        u.c.y = Float(time * 0.6)
        u.c.z = (u.b.x + u.b.y + u.b.z) / 3
        u.a.z = Float(time.truncatingRemainder(dividingBy: 3600))
    }

    private static func demoBand(_ i: Int, time: Double) -> Float {
        let x = Double(i) / Double(VisualizerAnalyzer.bandCount - 1)
        let shape = 0.78 * exp(-pow((x - 0.12) / 0.16, 2)) + 0.55 * exp(-pow((x - 0.48) / 0.22, 2)) + 0.32 * exp(-pow((x - 0.82) / 0.12, 2))
        let ripple = 0.12 * sin(Double(i) * 1.7 + time * 2.1) + 0.06 * sin(Double(i) * 0.53 - time * 1.3)
        return Float(min(1, max(0.04, shape + ripple)))
    }

    /// Ruhiges, musikähnliches Beispielsignal (Vorschaubilder, Auswahl ohne Wiedergabe).
    static func demoSignal(time: Double = 12.4, intensity: Float = 1) -> DemoSignal {
        var bands = [Float](repeating: 0, count: VisualizerAnalyzer.bandCount)
        for i in 0..<bands.count {
            let x = Double(i) / Double(bands.count - 1)
            let shape = 0.78 * exp(-pow((x - 0.12) / 0.16, 2)) + 0.55 * exp(-pow((x - 0.48) / 0.22, 2)) + 0.32 * exp(-pow((x - 0.82) / 0.12, 2))
            let ripple = 0.12 * sin(Double(i) * 1.7 + time * 2.1) + 0.06 * sin(Double(i) * 0.53 - time * 1.3)
            bands[i] = Float(min(1, max(0.04, shape + ripple))) * intensity
        }
        return DemoSignal(bands: bands, bass: 0.72 * intensity, mid: 0.55 * intensity, high: 0.38 * intensity,
                          level: 0.62 * intensity, beat: 0.45 * intensity, time: time)
    }
}

/// Zustand des Music Visualizers in der App: läuft er, in welcher Darstellung, welches Theme.
@MainActor
final class MusicVisualizer: ObservableObject {
    /// Läuft der Visualizer (Fenster, erweiterte Fläche oder Vollbild sichtbar)?
    @Published private(set) var isOn = false
    /// Darstellung, die gerade sichtbar ist (bei `isOn`).
    @Published private(set) var presentedMode: VisualizerMode = .window

    weak var model: AppModel?
    /// Darstellung vor dem Vollbild (dorthin geht es mit Esc zurück).
    private var modeBeforeFullscreen: VisualizerMode = .window
    private var retained = false
    /// Fenster-Steuerung (AppKit) – nur in der echten App; Tests und Vorschaubilder kommen ohne aus.
    var windows: VisualizerWindowHosting?

    init(model: AppModel?) {
        self.model = model
    }

    var theme: VisualizerTheme { model?.settings.visualizerTheme ?? .spectrumGlass }
    var mode: VisualizerMode { model?.settings.visualizerMode ?? .window }

    // MARK: Ein/Aus

    /// Umschalter in der Player-Leiste: an in der zuletzt verwendeten Darstellung bzw. aus.
    func toggle() {
        if isOn { turnOff() } else { turnOn() }
    }

    func turnOn(_ requested: VisualizerMode? = nil) {
        let m = requested ?? mode
        if requested != nil, model?.settings.visualizerMode != m { model?.settings.visualizerMode = m }
        if !retained {
            retained = true
            VisualizerFeed.shared.reset()
            model?.player.retainMusicVisualizer()
        }
        present(m, from: isOn ? presentedMode : nil)
        isOn = true
        presentedMode = m
    }

    func turnOff() {
        guard isOn else { return }
        windows?.dismissAll()
        isOn = false
        if retained {
            retained = false
            model?.player.releaseMusicVisualizer()
        }
    }

    // MARK: Darstellung und Theme

    /// Darstellung wechseln (Wiedergabe läuft ungestört weiter). Vollbild merkt sich die vorige Darstellung.
    func setMode(_ m: VisualizerMode) {
        if m == .fullscreen, presentedMode != .fullscreen { modeBeforeFullscreen = isOn ? presentedMode : mode }
        if m != .fullscreen { model?.settings.visualizerMode = m } else if model?.settings.visualizerMode != .fullscreen {
            model?.settings.visualizerMode = .fullscreen
        }
        turnOn(m)
    }

    func setTheme(_ t: VisualizerTheme) {
        guard model?.settings.visualizerTheme != t else { return }
        model?.settings.visualizerTheme = t
    }

    /// Nächstes bzw. voriges Theme (Pfeiltasten in der Vollbildansicht).
    func cycleTheme(_ step: Int) {
        let all = VisualizerTheme.allCases
        let i = all.firstIndex(of: theme) ?? 0
        setTheme(all[(i + step + all.count) % all.count])
    }

    /// Vollbild verlassen (Esc, Schaltfläche): zurück zur Darstellung davor.
    func exitFullscreen() {
        guard isOn, presentedMode == .fullscreen else { return }
        let back = modeBeforeFullscreen == .fullscreen ? .window : modeBeforeFullscreen
        model?.settings.visualizerMode = back
        turnOn(back)
    }

    /// Vollbild ein/aus (Doppelklick, ⌃⌘F).
    func toggleFullscreen() {
        if presentedMode == .fullscreen && isOn { exitFullscreen() } else { setMode(.fullscreen) }
    }

    // MARK: Rückmeldungen der Fenster

    /// Das Fenster wurde vom Nutzer geschlossen (rotes Ampellicht, ⌘W).
    func windowDidClose() {
        guard isOn, presentedMode == .window || presentedMode == .fullscreen else { return }
        windows?.dismissAll()
        isOn = false
        if retained {
            retained = false
            model?.player.releaseMusicVisualizer()
        }
    }

    /// Vollbild über das grüne Ampellicht bzw. Mission Control verlassen.
    func windowDidExitFullscreen() {
        guard isOn, presentedMode == .fullscreen else { return }
        let back = modeBeforeFullscreen == .fullscreen ? .window : modeBeforeFullscreen
        model?.settings.visualizerMode = back
        if back == .window {
            presentedMode = .window
        } else {
            turnOn(back)
        }
    }

    /// Über das grüne Ampellicht ins Vollbild gegangen.
    func windowDidEnterFullscreen() {
        guard isOn, presentedMode != .fullscreen else { return }
        modeBeforeFullscreen = presentedMode
        presentedMode = .fullscreen
        model?.settings.visualizerMode = .fullscreen
    }

    private func present(_ m: VisualizerMode, from old: VisualizerMode?) {
        guard let windows else { return }
        switch m {
        case .window:
            windows.showWindow(fromFullscreen: old == .fullscreen)
        case .expanded:
            windows.hideWindow()
        case .fullscreen:
            windows.showFullscreen()
        }
    }
}

/// AppKit-Seite: schwebendes Fenster und Vollbild (siehe VisualizerWindows.swift).
@MainActor
protocol VisualizerWindowHosting: AnyObject {
    func showWindow(fromFullscreen: Bool)
    func hideWindow()
    func showFullscreen()
    func dismissAll()
}
