import XCTest
@testable import MLCore

/// 2.8: Analyse für den Music Visualizer – Testtöne für Bass, Mitten und Höhen, Stille, Aussteuerung, Impulse.
final class VisualizerAnalysisTests: XCTestCase {
    private let rate = 44_100.0
    private let fftSize = 4096

    /// Lässt ein Signal `seconds` lang mit `fps` Bildern je Sekunde durch FFT und Analyse laufen.
    @discardableResult
    private func run(_ analyzer: VisualizerAnalyzer, seconds: Double, fps: Double = 60, from start: Double = 0,
                     signal: (Double) -> Float, each: ((Double, VisualizerAnalyzer) -> Void)? = nil) -> Double {
        let fft = SpectrumFFT(size: fftSize)
        var window = [Float](repeating: 0, count: fftSize)
        let frames = Int(seconds * fps)
        var t = start
        for k in 0..<frames {
            t = start + Double(k + 1) / fps
            for i in 0..<fftSize { window[i] = signal(t - Double(fftSize - 1 - i) / rate) }
            let mags = fft.magnitudes(window)
            analyzer.process(magnitudes: mags, binWidth: rate / Double(fftSize), dt: 1 / fps)
            each?(t, analyzer)
        }
        return t
    }

    private func sine(_ f: Double, _ a: Float = 0.5) -> (Double) -> Float {
        { t in t < 0 ? 0 : a * Float(sin(2 * Double.pi * f * t)) }
    }

    func testFFTAmplitudeNormalization() {
        let fft = SpectrumFFT(size: 1024)
        let f = 1024.0 / 1024 * 43 * (44_100 / 1024)        // genau auf Bin 43
        let x = (0..<1024).map { Float(0.5 * sin(2 * Double.pi * f * Double($0) / 44_100)) }
        let m = fft.magnitudes(x)
        XCTAssertEqual(m.count, 513)
        let peak = m.indices.max { m[$0] < m[$1] }!
        XCTAssertEqual(peak, 43)
        XCTAssertEqual(m[peak], 0.5, accuracy: 0.01)
        XCTAssertLessThan(m[100], 0.001)
    }

    func testBassMidHighRespondToTheirRange() {
        let cases: [(Double, KeyPath<VisualizerAnalyzer, Float>)] = [(60, \.bass), (1_000, \.mid), (8_000, \.high)]
        for (freq, key) in cases {
            let a = VisualizerAnalyzer()
            run(a, seconds: 1.2, signal: sine(freq))
            let values: [(String, Float)] = [("bass", a.bass), ("mid", a.mid), ("high", a.high)]
            let own = a[keyPath: key]
            XCTAssertGreaterThan(own, 0.08, "\(freq) Hz bewegt den eigenen Bereich")
            for (name, v) in values where v != own {
                XCTAssertLessThan(v, own * 0.5, "\(freq) Hz: \(name) bleibt deutlich darunter (\(v) vs. \(own))")
            }
            // Das Band mit dem Ton ist das stärkste
            let bands = a.bands
            let top = bands.indices.max { bands[$0] < bands[$1] }!
            XCTAssertEqual(VisualizerAnalyzer.centers[top], freq, accuracy: freq * 0.2)
            XCTAssertGreaterThan(bands[top], 0.7)
        }
    }

    func testSilenceDecaysToRest() {
        let a = VisualizerAnalyzer()
        let t = run(a, seconds: 1, signal: sine(100))
        XCTAssertFalse(a.isQuiet)
        run(a, seconds: 2, from: t) { _ in 0 }
        XCTAssertTrue(a.isQuiet, "Stille: alles klingt aus")
        XCTAssertEqual(a.bands.max() ?? 1, 0, accuracy: 0.01)
        // Ohne Wiedergabe (kein Spektrum) ebenso
        let b = VisualizerAnalyzer()
        run(b, seconds: 1, signal: sine(100))
        for _ in 0..<120 { b.process(magnitudes: nil as [Float]?, binWidth: 10, dt: 1.0 / 60) }
        XCTAssertTrue(b.isQuiet)
    }

    func testAutomaticGainMakesQuietAndLoudMusicSimilar() {
        // Zwei Töne (Bass + Mitte), einmal sehr leise, einmal laut
        func mix(_ amp: Float) -> (Double) -> Float {
            { t in amp * Float(0.7 * sin(2 * Double.pi * 80 * t) + 0.3 * sin(2 * Double.pi * 1500 * t)) }
        }
        let quiet = VisualizerAnalyzer(), loud = VisualizerAnalyzer()
        run(quiet, seconds: 3, signal: mix(0.03))
        run(loud, seconds: 3, signal: mix(0.9))
        XCTAssertEqual(quiet.bass, loud.bass, accuracy: 0.12)
        XCTAssertEqual(quiet.mid, loud.mid, accuracy: 0.12)
        XCTAssertGreaterThan(quiet.level, 0.02, "auch leise Musik ist zu sehen")
    }

    func testSingleClickBarelyMovesTheBands() {
        let a = VisualizerAnalyzer()
        // Leiser, gleichmäßiger Untergrund in den Mitten
        let base = sine(800, 0.2)
        var t = run(a, seconds: 2, signal: base)
        let before = a.high
        // Ein einziger, lauter Knackser (1 ms, breitbandig) mitten im Untergrund
        let clickAt = t + 0.5
        var maxHigh: Float = 0
        t = run(a, seconds: 1, from: t, signal: { x in base(x) + (abs(x - clickAt) < 0.0005 ? 0.9 : 0) }) { _, an in
            maxHigh = max(maxHigh, an.high)
        }
        XCTAssertLessThan(maxHigh - before, 0.35, "einzelner Impuls erzeugt keinen großen Ausschlag")
        _ = t
    }

    func testBassKicksTriggerBeatsAndSteadyBassDoesNot() {
        // Kick: 60 Hz, 120 ms, alle 0,5 s; dazwischen leiser Untergrund
        func kicks(_ t: Double) -> Float {
            let phase = t.truncatingRemainder(dividingBy: 0.5)
            let env: Float = phase < 0.12 ? Float(1 - phase / 0.12) : 0
            return env * 0.8 * Float(sin(2 * Double.pi * 60 * t)) + 0.02 * Float(sin(2 * Double.pi * 2_000 * t))
        }
        let a = VisualizerAnalyzer()
        var peaks = 0
        var wasHigh = false
        var minBetween: Float = 1
        run(a, seconds: 4, signal: kicks) { t, an in
            if an.beat > 0.45 && !wasHigh { peaks += 1; wasHigh = true }
            if an.beat < 0.25 { wasHigh = false }
            let phase = t.truncatingRemainder(dividingBy: 0.5)
            if t > 1, phase > 0.42 { minBetween = min(minBetween, an.beat) }
        }
        XCTAssertGreaterThanOrEqual(peaks, 6, "etwa zwei Impulse je Sekunde erkannt")
        XCTAssertLessThanOrEqual(peaks, 9)
        XCTAssertLessThan(minBetween, 0.3, "zwischen den Schlägen klingt der Impuls ab")

        let steady = VisualizerAnalyzer()
        var lateBeat: Float = 0
        run(steady, seconds: 3, signal: sine(60, 0.7)) { t, an in if t > 1.5 { lateBeat = max(lateBeat, an.beat) } }
        XCTAssertLessThan(lateBeat, 0.2, "gleichmäßiger Bass pulsiert nicht")
    }

    func testFrameRateIndependentSmoothing() {
        let a30 = VisualizerAnalyzer(), a60 = VisualizerAnalyzer()
        run(a30, seconds: 0.5, fps: 30, signal: sine(120))
        run(a60, seconds: 0.5, fps: 60, signal: sine(120))
        XCTAssertEqual(a30.bass, a60.bass, accuracy: 0.08)
        XCTAssertEqual(a30.level, a60.level, accuracy: 0.08)
    }

    func testCopyBandsAndReset() {
        let a = VisualizerAnalyzer()
        run(a, seconds: 0.5, signal: sine(300))
        var buf = [Float](repeating: -1, count: VisualizerAnalyzer.bandCount)
        buf.withUnsafeMutableBufferPointer { a.copyBands(into: $0.baseAddress!) }
        XCTAssertEqual(buf, a.bands)
        a.reset()
        XCTAssertTrue(a.isQuiet)
        XCTAssertEqual(a.bands, [Float](repeating: 0, count: VisualizerAnalyzer.bandCount))
        XCTAssertEqual(VisualizerAnalyzer.centers.count, 48)
        XCTAssertEqual(VisualizerAnalyzer.centers.first!, 30, accuracy: 3)
        XCTAssertEqual(VisualizerAnalyzer.centers.last!, 16_000, accuracy: 1_500)
    }

    // MARK: Einstellungen

    func testSettingsPersistThemeAndMode() throws {
        var s = AppSettings()
        XCTAssertEqual(s.visualizerTheme, .spectrumGlass)
        XCTAssertEqual(s.visualizerMode, .window)
        s.visualizerTheme = .auroraFlow
        s.visualizerMode = .fullscreen
        s.visualizerWindowFloats = false
        let back = try JSONDecoder().decode(AppSettings.self, from: s.encoded())
        XCTAssertEqual(back.visualizerTheme, .auroraFlow)
        XCTAssertEqual(back.visualizerMode, .fullscreen)
        XCTAssertFalse(back.visualizerWindowFloats)
        // Unbekannte oder fehlende Werte: Standard, der Rest bleibt erhalten
        var obj = try JSONSerialization.jsonObject(with: s.encoded()) as! [String: Any]
        obj["visualizerTheme"] = "HOLOGRAM"
        obj.removeValue(forKey: "visualizerMode")
        let odd = try JSONDecoder().decode(AppSettings.self, from: JSONSerialization.data(withJSONObject: obj))
        XCTAssertEqual(odd.visualizerTheme, .spectrumGlass)
        XCTAssertEqual(odd.visualizerMode, .window)
        XCTAssertFalse(odd.visualizerWindowFloats)
    }

    func testThemesAreDistinct() {
        XCTAssertEqual(VisualizerTheme.allCases.count, 5)
        XCTAssertEqual(Set(VisualizerTheme.allCases.map(\.shaderIndex)), [0, 1, 2, 3, 4])
        XCTAssertEqual(Set(VisualizerTheme.allCases.map(\.label)).count, 5)
        XCTAssertEqual(VisualizerMode.allCases.map(\.label), ["Fenster", "Erweitert", "Vollbild"])
    }
}
