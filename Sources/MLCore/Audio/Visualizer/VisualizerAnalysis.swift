import Foundation

// MARK: - Themes und Darstellung (2.8)

/// Die fünf Themes des Music Visualizers.
public enum VisualizerTheme: String, CaseIterable, Codable, Hashable, Sendable {
    case spectrumGlass = "SPECTRUM_GLASS"
    case liquidWaves = "LIQUID_WAVES"
    case neonPulse = "NEON_PULSE"
    case orbitalSound = "ORBITAL_SOUND"
    case auroraFlow = "AURORA_FLOW"

    public var label: String {
        switch self {
        case .spectrumGlass: return "Spectrum Glass"
        case .liquidWaves: return "Liquid Waves"
        case .neonPulse: return "Neon Pulse"
        case .orbitalSound: return "Orbital Sound"
        case .auroraFlow: return "Aurora Flow"
        }
    }

    /// Kurze Beschreibung für die Auswahl.
    public var subtitle: String {
        switch self {
        case .spectrumGlass: return "Frequenzbalken aus Glas mit Spiegelung"
        case .liquidWaves: return "Übereinanderliegende, fließende Klangwellen"
        case .neonPulse: return "Leuchtende Linien, die im Bass pulsieren"
        case .orbitalSound: return "Ringe und Bahnen in räumlicher Tiefe"
        case .auroraFlow: return "Ruhige, fließende Lichtschleier"
        }
    }

    /// Nummer im Shader.
    public var shaderIndex: Int {
        switch self {
        case .spectrumGlass: return 0
        case .liquidWaves: return 1
        case .neonPulse: return 2
        case .orbitalSound: return 3
        case .auroraFlow: return 4
        }
    }

    /// Immer dunkel (unabhängig von Hell/Dunkel der App).
    public var alwaysDark: Bool { self == .neonPulse }
}

/// Wie viel Platz der Visualizer einnimmt.
public enum VisualizerMode: String, CaseIterable, Codable, Hashable, Sendable {
    /// Eigenes, schwebendes Fenster (verschiebbar, Größe änderbar).
    case window = "WINDOW"
    /// Große Fläche im Hauptfenster; Player bleibt bedienbar.
    case expanded = "EXPANDED"
    /// Ganzer Bildschirm.
    case fullscreen = "FULLSCREEN"

    public var label: String {
        switch self {
        case .window: return "Fenster"
        case .expanded: return "Erweitert"
        case .fullscreen: return "Vollbild"
        }
    }
}

// MARK: - FFT

/// Schnelle Fourier-Transformation (Radix 2) mit Hann-Fenster – liefert Amplituden je Frequenz-Bin so, dass ein
/// Sinus der Amplitude A im Spitzen-Bin ≈ A ergibt. Reines Swift (Tests, Linux); die App rechnet dasselbe mit vDSP.
public final class SpectrumFFT {
    public let size: Int
    private let log2n: Int
    private var cosTable: [Double]
    private var sinTable: [Double]
    private var bitReverse: [Int]
    public private(set) var window: [Float]
    private var windowSum: Double
    private var re: [Double]
    private var im: [Double]

    public init(size: Int) {
        precondition(size >= 8 && size & (size - 1) == 0, "Zweierpotenz verlangt")
        self.size = size
        var l = 0
        while (1 << l) < size { l += 1 }
        log2n = l
        cosTable = (0..<size / 2).map { cos(2 * Double.pi * Double($0) / Double(size)) }
        sinTable = (0..<size / 2).map { sin(2 * Double.pi * Double($0) / Double(size)) }
        bitReverse = (0..<size).map { i in
            var r = 0, x = i
            for _ in 0..<l { r = (r << 1) | (x & 1); x >>= 1 }
            return r
        }
        window = (0..<size).map { Float(0.5 - 0.5 * cos(2 * Double.pi * Double($0) / Double(size))) }
        windowSum = window.reduce(0) { $0 + Double($1) }
        re = [Double](repeating: 0, count: size)
        im = [Double](repeating: 0, count: size)
    }

    /// Anzahl der Bins (0 … size/2).
    public var binCount: Int { size / 2 + 1 }

    /// Amplituden der letzten `size` Werte von `samples` nach `out` (mindestens `binCount` Plätze).
    public func magnitudes(_ samples: UnsafeBufferPointer<Float>, into out: UnsafeMutableBufferPointer<Float>) {
        let n = size
        let offset = max(0, samples.count - n)
        for i in 0..<n {
            let j = bitReverse[i]
            let k = offset + i
            re[j] = k < samples.count ? Double(samples[k] * window[i]) : 0
            im[j] = 0
        }
        var len = 2
        while len <= n {
            let half = len / 2
            let step = n / len
            var start = 0
            while start < n {
                for k in 0..<half {
                    let wr = cosTable[k * step], wi = -sinTable[k * step]
                    let a = start + k, b = a + half
                    let tr = re[b] * wr - im[b] * wi
                    let ti = re[b] * wi + im[b] * wr
                    re[b] = re[a] - tr
                    im[b] = im[a] - ti
                    re[a] += tr
                    im[a] += ti
                }
                start += len
            }
            len <<= 1
        }
        let scale = 2 / windowSum
        for k in 0..<min(binCount, out.count) {
            out[k] = Float((re[k] * re[k] + im[k] * im[k]).squareRoot() * scale)
        }
    }

    public func magnitudes(_ samples: [Float]) -> [Float] {
        var out = [Float](repeating: 0, count: binCount)
        samples.withUnsafeBufferPointer { s in
            out.withUnsafeMutableBufferPointer { o in magnitudes(s, into: o) }
        }
        return out
    }
}

// MARK: - Analyse für den Visualizer

/// Bereitet das Spektrum für die Darstellung auf (2.8): 48 logarithmische Bänder (30 Hz – 16 kHz), Bass, Mitten,
/// Höhen, Gesamtpegel und ein weicher Bass-Impuls – jeweils 0…1.
///
/// - **Automatische Aussteuerung:** Bezug ist der lauteste Bereich der letzten Sekunden (schnell nach oben, langsam
///   nach unten). Leise Klassik und laut gemasterte Elektronik füllen die Anzeige gleichermaßen.
/// - **Ausgleich der Klangfarbe:** +3 dB je Oktave um 1 kHz – Musik fällt zu den Höhen hin ab, so werden Höhen sichtbar.
/// - **Weich statt zappelig:** Anstieg ≈ 60 ms, Abfall ≈ 0,3 s (nach vergangener Zeit, nicht je Bild); ein einzelner
///   Knackser hebt ein Band nur wenig an. Der Bass-Impuls braucht einen deutlichen Anstieg gegenüber dem gleitenden
///   Mittel und höchstens einen Auslöser je 0,2 s.
/// - **Keine Speicheranforderungen je Schritt:** alle Felder werden einmal angelegt und an Ort und Stelle beschrieben.
public final class VisualizerAnalyzer {
    public static let bandCount = 48
    public static let minFrequency = 30.0
    public static let maxFrequency = 16_000.0
    /// Grenzen der Bassregion, der Mitten und der Höhen (Hz).
    public static let bassRange = 30.0...250.0
    public static let midRange = 250.0...4_000.0
    public static let highRange = 4_000.0...16_000.0
    /// Darstellungsumfang unterhalb des Bezugs (dB).
    static let range: Float = 42
    /// Unter diesem Pegel (dBFS, ohne Ausgleich) gilt das Signal als Stille.
    static let silenceDb: Float = -72

    /// Mittenfrequenz je Band (Hz).
    public static let centers: [Double] = (0..<bandCount).map { b in
        minFrequency * pow(maxFrequency / minFrequency, (Double(b) + 0.5) / Double(bandCount))
    }

    private var smoothed: [Float]
    private var target: [Float]
    private var rawDb: [Float]
    private var tilt: [Float]
    // Bin-Zuordnung (abhängig von Bin-Breite und Anzahl)
    private var binLow: [Int]
    private var binHigh: [Int]
    private var binCenter: [Double]
    private var mappedBinWidth = 0.0
    private var mappedBinCount = 0

    public private(set) var bass: Float = 0
    public private(set) var mid: Float = 0
    public private(set) var high: Float = 0
    public private(set) var level: Float = 0
    public private(set) var beat: Float = 0
    /// Bezugspegel der Aussteuerung (dB mit Ausgleich).
    public private(set) var referenceDb: Float = -30

    /// Bezug noch nicht gesetzt (nach dem Start oder längerer Stille wird er sofort übernommen).
    private var needsReference = true
    private var silentTime: Double = 0
    private var bassAverageDb: Float = -60
    private var fluxMean: Float = 2
    private var fluxVar: Float = 4
    private var sinceBeat: Double = 1
    private var beatTarget: Float = 0

    public init() {
        smoothed = [Float](repeating: 0, count: Self.bandCount)
        target = [Float](repeating: 0, count: Self.bandCount)
        rawDb = [Float](repeating: -120, count: Self.bandCount)
        tilt = Self.centers.map { Float(3 * log2($0 / 1000)) }
        binLow = [Int](repeating: 0, count: Self.bandCount)
        binHigh = [Int](repeating: 0, count: Self.bandCount)
        binCenter = [Double](repeating: 0, count: Self.bandCount)
    }

    /// Geglättete Bänder 0…1 (Kopie; für die Darstellung `copyBands(into:)` verwenden).
    public var bands: [Float] { smoothed }

    /// Bänder ohne Speicheranforderung in einen fremden Puffer kopieren (mindestens `bandCount` Plätze).
    public func copyBands(into p: UnsafeMutablePointer<Float>) {
        smoothed.withUnsafeBufferPointer { b in
            guard let base = b.baseAddress else { return }
            p.update(from: base, count: Self.bandCount)
        }
    }

    /// Mittel aus Bass, Mitten und Höhen.
    public var energy: Float { (bass + mid + high) / 3 }

    /// Nichts mehr zu sehen – die Bildschleife darf ruhen.
    public var isQuiet: Bool { level < 0.01 && beat < 0.01 && bass < 0.01 && mid < 0.01 && high < 0.01 }

    public func reset() {
        for i in 0..<Self.bandCount {
            smoothed[i] = 0
            target[i] = 0
            rawDb[i] = -120
        }
        bass = 0; mid = 0; high = 0; level = 0; beat = 0
        referenceDb = -30
        needsReference = true
        silentTime = 0
        bassAverageDb = -60
        fluxMean = 2
        fluxVar = 4
        sinceBeat = 1
        beatTarget = 0
    }

    /// Ein Schritt. `magnitudes`: Amplituden je Bin (wie `SpectrumFFT`), `binWidth` in Hz; nil = keine Wiedergabe
    /// (alles klingt ruhig aus). `dt`: Sekunden seit dem letzten Schritt.
    public func process(magnitudes: UnsafeBufferPointer<Float>?, binWidth: Double, dt: Double) {
        let dt = min(max(dt, 0), 0.25)
        var silent = true
        var bassPowerSum: Float = 0
        var bassBins = 0
        if let mags = magnitudes, mags.count > 2, binWidth > 0 {
            mapBins(binWidth: binWidth, count: mags.count)
            var loudest: Float = -200
            var peakRaw: Float = -200
            for b in 0..<Self.bandCount {
                let lo = binLow[b], hi = binHigh[b]
                var power: Float = 0
                if hi > lo {
                    for i in lo...hi { power += mags[i] * mags[i] }
                    power /= Float(hi - lo + 1)
                } else {
                    // Band schmaler als ein Bin: zwischen den Nachbarn interpolieren
                    let x = binCenter[b]
                    let i0 = min(max(Int(x.rounded(.down)), 0), mags.count - 1)
                    let i1 = min(i0 + 1, mags.count - 1)
                    let f = Float(x - Double(i0))
                    let a = mags[i0] * (1 - f) + mags[i1] * f
                    power = a * a
                }
                let db = 10 * log10(max(power, 1e-14))
                peakRaw = max(peakRaw, db)
                let comp = db + tilt[b]
                rawDb[b] = comp
                loudest = max(loudest, comp)
                if Self.centers[b] <= Self.bassRange.upperBound {
                    bassPowerSum += power
                    bassBins += 1
                }
            }
            silent = peakRaw < Self.silenceDb
            if !silent {
                if needsReference {
                    referenceDb = loudest
                    needsReference = false
                } else {
                    // Bezug: schnell nach oben (0,25 s), langsam nach unten (3 s)
                    let tau: Double = loudest > referenceDb ? 0.25 : 3.0
                    referenceDb += (loudest - referenceDb) * Float(1 - exp(-dt / tau))
                }
                referenceDb = max(referenceDb, Self.silenceDb + Self.range * 0.5)
            }
        }
        // Nach längerer Stille (Pause, neuer Titel) den Bezug neu fassen
        if silent {
            silentTime += dt
            if silentTime > 1.5 { needsReference = true }
        } else {
            silentTime = 0
        }

        let floor = referenceDb - Self.range
        var bassSum: Float = 0, bassN: Float = 0, bassMax: Float = 0
        var midSum: Float = 0, midN: Float = 0, midMax: Float = 0
        var highSum: Float = 0, highN: Float = 0, highMax: Float = 0
        var all: Float = 0
        for b in 0..<Self.bandCount {
            var v: Float = 0
            if !silent {
                v = (rawDb[b] - floor) / (Self.range + 3)
                v = min(max(v, 0), 1)
                v = v * v * (1.6 - 0.6 * v)      // sanfte Kennlinie: leise Anteile ruhiger, oben weich
            }
            target[b] = v
            let c = Self.centers[b]
            if Self.bassRange.contains(c) { bassSum += v; bassN += 1; bassMax = max(bassMax, v) }
            else if Self.midRange.contains(c) { midSum += v; midN += 1; midMax = max(midMax, v) }
            else if Self.highRange.contains(c) { highSum += v; highN += 1; highMax = max(highMax, v) }
            all += v
        }
        let up = Self.coefficient(dt, 0.06), down = Self.coefficient(dt, 0.28)
        for b in 0..<Self.bandCount {
            let cur = smoothed[b], t = target[b]
            var next = cur + (t - cur) * (t > cur ? up : down)
            if next < 0.0005 { next = 0 }
            smoothed[b] = next
        }
        // Bereichswert: halb Mittel, halb stärkstes Band – breite Musik und einzelne Instrumente zählen beide
        bass = Self.follow(bass, bassN > 0 ? 0.5 * bassSum / bassN + 0.5 * bassMax : 0, dt, attack: 0.05, release: 0.30)
        mid = Self.follow(mid, midN > 0 ? 0.5 * midSum / midN + 0.5 * midMax : 0, dt, attack: 0.08, release: 0.35)
        high = Self.follow(high, highN > 0 ? 0.5 * highSum / highN + 0.5 * highMax : 0, dt, attack: 0.04, release: 0.22)
        level = Self.follow(level, all / Float(Self.bandCount), dt, attack: 0.10, release: 0.45)

        // Bass-Impuls: deutlicher Anstieg gegenüber dem gleitenden Mittel
        sinceBeat += dt
        if !silent && bassBins > 0 {
            let bassDb = 10 * log10(max(bassPowerSum / Float(bassBins), 1e-14))
            let flux = max(0, bassDb - bassAverageDb)
            bassAverageDb += (bassDb - bassAverageDb) * Self.coefficient(dt, 0.45)
            let threshold = max(3, fluxMean + 1.5 * fluxVar.squareRoot())
            if flux > threshold && sinceBeat > 0.2 {
                beatTarget = max(beatTarget, min(1, 0.6 + (flux - threshold) / 8))
                sinceBeat = 0
            }
            let a = Self.coefficient(dt, 2.0)
            fluxMean += (flux - fluxMean) * a
            fluxVar += ((flux - fluxMean) * (flux - fluxMean) - fluxVar) * a
        } else {
            bassAverageDb += (-90 - bassAverageDb) * Self.coefficient(dt, 0.45)
        }
        beatTarget *= Float(exp(-dt / 0.18))
        beat = Self.follow(beat, beatTarget, dt, attack: 0.025, release: 0.22)
        if beat < 0.0005 { beat = 0 }
    }

    public func process(magnitudes: [Float]?, binWidth: Double, dt: Double) {
        if let m = magnitudes {
            m.withUnsafeBufferPointer { process(magnitudes: $0, binWidth: binWidth, dt: dt) }
        } else {
            process(magnitudes: nil as UnsafeBufferPointer<Float>?, binWidth: binWidth, dt: dt)
        }
    }

    // MARK: Hilfen

    private func mapBins(binWidth: Double, count: Int) {
        guard binWidth != mappedBinWidth || count != mappedBinCount else { return }
        mappedBinWidth = binWidth
        mappedBinCount = count
        let edges = (0...Self.bandCount).map { Self.minFrequency * pow(Self.maxFrequency / Self.minFrequency, Double($0) / Double(Self.bandCount)) }
        for b in 0..<Self.bandCount {
            let lo = max(1, Int((edges[b] / binWidth).rounded(.up)))
            let hi = min(count - 1, Int((edges[b + 1] / binWidth).rounded(.down)))
            binLow[b] = min(lo, count - 1)
            binHigh[b] = max(hi, binLow[b] - 1)
            binCenter[b] = min(Self.centers[b] / binWidth, Double(count - 1))
        }
    }

    @inline(__always)
    static func coefficient(_ dt: Double, _ tau: Double) -> Float {
        Float(1 - exp(-dt / tau))
    }

    @inline(__always)
    static func follow(_ cur: Float, _ target: Float, _ dt: Double, attack: Double, release: Double) -> Float {
        let k = coefficient(dt, target > cur ? attack : release)
        let next = cur + (target - cur) * k
        return next < 0.0005 ? 0 : next
    }
}
