import Foundation
import MLCore

/// Liefert das Spektrum der Wiedergabe (in der App der Pegelabgriff hinter dem Begrenzer).
public protocol VisualizerSpectrumSource: AnyObject {
    /// Abtastrate in Hz.
    var sampleRate: Double { get }
    /// Amplituden der jüngsten `VisualizerFeed.spectrumSize` Abtastwerte nach `out` (`spectrumBins` Plätze), gleiche
    /// Skala wie `SpectrumFFT`. `false`, wenn nichts Neues kam (Pause).
    func spectrum(into out: UnsafeMutablePointer<Float>) -> Bool
}

/// Bereitet das Audiosignal einmal je Bild für den Shader auf – gemeinsam für alle sichtbaren Visualizer-Flächen.
/// Keine Speicheranforderungen je Bild: Spektrum, Bänder und Spitzen liegen in festen Puffern. Nur im Hauptthread
/// verwenden (wie die Ansichten, die zeichnen).
public final class VisualizerFeed {
    public static let shared = VisualizerFeed()
    /// FFT-Länge (≈ 93 ms bei 44,1 kHz – feine Auflösung im Bass).
    public static let spectrumSize = 4096
    public static let spectrumBins = spectrumSize / 2 + 1

    private let analyzer = VisualizerAnalyzer()
    private let magnitudes = UnsafeMutablePointer<Float>.allocate(capacity: VisualizerFeed.spectrumBins)
    private let bandBuffer = UnsafeMutablePointer<Float>.allocate(capacity: VisualizerAnalyzer.bandCount)
    private let peakBuffer = UnsafeMutablePointer<Float>.allocate(capacity: VisualizerAnalyzer.bandCount)
    private let peakHold = UnsafeMutablePointer<Float>.allocate(capacity: VisualizerAnalyzer.bandCount)
    private var lastStep: TimeInterval = 0
    private var clock: Double = 0
    private var flow: Double = 0
    private var pulse: Float = 0
    private var frame: Int = 0
    /// Beispielsignal in Bewegung statt Wiedergabe (Messlauf, Vorschauen ohne Musik).
    public var demo = false
    /// Zuletzt gelieferte Werte.
    public private(set) var current = VisualizerUniforms()
    /// Wurde gerade Musik analysiert (oder klingt noch etwas aus)?
    public private(set) var isActive = false

    public init() {
        magnitudes.initialize(repeating: 0, count: Self.spectrumBins)
        bandBuffer.initialize(repeating: 0, count: VisualizerAnalyzer.bandCount)
        peakBuffer.initialize(repeating: 0, count: VisualizerAnalyzer.bandCount)
        peakHold.initialize(repeating: 0, count: VisualizerAnalyzer.bandCount)
    }

    deinit {
        magnitudes.deallocate()
        bandBuffer.deallocate()
        peakBuffer.deallocate()
        peakHold.deallocate()
    }

    /// Neuer Abschnitt (Einschalten): ruhig beginnen, Aussteuerung neu einmessen.
    public func reset() {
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

    /// Werte für ein Bild aus der Wiedergabe. Mehrere Aufrufe im selben Bild (≤ 4 ms) rechnen nur einmal.
    public func step(now: TimeInterval, source: VisualizerSpectrumSource?, playing: Bool) -> VisualizerUniforms {
        if lastStep > 0, now - lastStep < 0.004 { return current }
        let dt = lastStep > 0 ? min(max(now - lastStep, 0), 0.1) : 1.0 / 60
        lastStep = now
        if demo {
            clock += dt
            if clock > 3600 { clock -= 3600 }
            var u = current
            Self.fillDemo(&u, time: clock)
            current = u
            isActive = true
            return u
        }
        let fresh = playing && (source?.spectrum(into: magnitudes) ?? false)
        let binWidth = (source?.sampleRate ?? 44_100) / Double(Self.spectrumSize)
        return advance(magnitudes: fresh ? UnsafeBufferPointer(start: magnitudes, count: Self.spectrumBins) : nil,
                       binWidth: binWidth, dt: dt)
    }

    /// Ein Schritt mit fertigem Spektrum (Simulation, Tests, Vorschau-Werkzeug); nil = Stille/Pause.
    public func advance(magnitudes mags: UnsafeBufferPointer<Float>?, binWidth: Double, dt: Double) -> VisualizerUniforms {
        clock += dt
        if clock > 3600 { clock -= 3600 }
        frame = (frame + 1) & 4095
        var u = current
        analyzer.process(magnitudes: mags, binWidth: binWidth, dt: dt)
        analyzer.copyBands(into: bandBuffer)
        // Spitzen: halten kurz, fallen dann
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
        if flow > 10_000 { flow -= 10_000 }
        u.a.z = Float(clock)
        u.c.x = pulse
        u.c.y = Float(flow)
        u.c.z = analyzer.energy
        u.d = SIMD4(analyzer.bassFast, analyzer.midFast, analyzer.highFast, analyzer.scene)
        u.e = SIMD4(analyzer.energySlow, Float(min(analyzer.beatAge, 8)), Float(analyzer.beatCount & 4095), Float(frame))
        u.setBands(bandBuffer)
        u.setPeaks(peakBuffer)
        isActive = !analyzer.isQuiet || pulse > 0.01
        current = u
        return u
    }

    // MARK: Beispielsignal

    /// Beispielsignal direkt in die Werte schreiben (Vorschauen ohne Wiedergabe) – ohne Speicheranforderung.
    /// Ein Takt von 0,48 s mit Impulsen, wechselnden Bereichen und alle 16 s einer neuen Szene.
    public static func fillDemo(_ u: inout VisualizerUniforms, time: Double) {
        let bar = time.truncatingRemainder(dividingBy: 0.48)
        let kick = Float(exp(-bar * 9))
        let swell = Float(0.5 + 0.5 * sin(time * 0.35))
        u.writeBands({ demoBand($0, time: time) * (0.7 + 0.3 * swell) }, peaks: { min(1, demoBand($0, time: time) + 0.08) })
        u.b = SIMD4(0.45 + 0.35 * kick, 0.45 + 0.15 * Float(sin(time * 1.1)), 0.32 + 0.2 * Float(sin(time * 2.7)), 0.55 + 0.1 * swell)
        u.c.x = kick
        u.c.y = Float(time * 0.75)
        u.c.z = (u.b.x + u.b.y + u.b.z) / 3
        u.d = SIMD4(min(1, 0.3 + 0.7 * kick), 0.5 + 0.3 * Float(sin(time * 5.3)), 0.4 + 0.4 * Float(sin(time * 9.1)), Float(time / 16))
        u.e = SIMD4(0.5, Float(bar), Float(Int(time / 0.48) & 4095), Float(Int(time * 60) & 4095))
        u.a.z = Float(time.truncatingRemainder(dividingBy: 3600))
    }

    private static func demoBand(_ i: Int, time: Double) -> Float {
        let x = Double(i) / Double(VisualizerAnalyzer.bandCount - 1)
        let shape = 0.78 * exp(-pow((x - 0.12) / 0.16, 2)) + 0.55 * exp(-pow((x - 0.48) / 0.22, 2)) + 0.32 * exp(-pow((x - 0.82) / 0.12, 2))
        let ripple = 0.12 * sin(Double(i) * 1.7 + time * 2.1) + 0.06 * sin(Double(i) * 0.53 - time * 1.3)
        return Float(min(1, max(0.04, shape + ripple)))
    }
}
