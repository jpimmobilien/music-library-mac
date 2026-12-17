import Foundation

/// Lese- und Mischplan für einen Schnitt in Frames (2.8): die behaltenen Abschnitte direkt hintereinander, an jeder
/// Schnittstelle eine kurze Überblendung gegen Knacken.
///
/// Die Überblendung liegt mittig auf der Schnittstelle und nutzt die Abtastwerte unmittelbar neben den
/// Schnittpunkten (je eine halbe Überblendung). Dadurch ist das Ergebnis genau so lang wie die Summe der
/// behaltenen Abschnitte. Außerhalb der Überblendungen werden die Abtastwerte unverändert übernommen.
///
/// Die Ergebnis-Zeitachse besteht aus abwechselnden Zonen: `body` (ein Stück der Quelle, unverändert) und `join`
/// (Ende des vorigen Abschnitts ausgeblendet, Anfang des nächsten eingeblendet, beide gleich lang).
public struct JoinPlan: Hashable, Sendable {
    public struct Segment: Hashable, Sendable {
        /// Erster Frame der Quelle.
        public var sourceStart: Int64
        /// Frame nach dem letzten (exklusiv).
        public var sourceEnd: Int64
        /// Lage im Ergebnis.
        public var resultStart: Int64
        public var length: Int64 { sourceEnd - sourceStart }
    }

    public enum ZoneKind: Hashable, Sendable {
        /// Quelle ab `sourceStart` unverändert.
        case body(sourceStart: Int64)
        /// Überblendung: Quelle ab `aStart` ausblenden, Quelle ab `bStart` einblenden.
        case join(aStart: Int64, bStart: Int64)
    }

    public struct Zone: Hashable, Sendable {
        public var resultStart: Int64
        public var length: Int64
        public var kind: ZoneKind
        public var resultEnd: Int64 { resultStart + length }
    }

    /// Standardlänge der Überblendung an Schnittstellen (Sekunden).
    public static let defaultCrossfade = 0.010

    public let sampleRate: Double
    public let segments: [Segment]
    /// Halbe Überblendung je Schnittstelle (Frames; 0 = harter Schnitt).
    public let halfFades: [Int64]
    public let zones: [Zone]
    /// Frames des Ergebnisses.
    public let totalFrames: Int64

    /// - Parameters:
    ///   - sourceFrames: Länge der Quelle in Frames, falls bekannt (begrenzt Abschnitte und Überblendungen).
    ///   - crossfade: Länge der Überblendung je Schnittstelle in Sekunden (0 = harte Schnitte).
    public init(cuts: CutList, sampleRate: Double, sourceFrames: Int64?, crossfade: Double = JoinPlan.defaultCrossfade) {
        self.sampleRate = sampleRate
        let limit = sourceFrames ?? Int64.max
        var segs: [Segment] = []
        var pos: Int64 = 0
        for k in cuts.keptSegments {
            let a = min(max(0, Int64((k.start * sampleRate).rounded())), limit)
            let b = min(max(a, Int64((k.end * sampleRate).rounded())), limit)
            guard b > a else { continue }
            if let last = segs.last, a <= last.sourceEnd {
                // Durch Rundung aneinanderstoßende Abschnitte zusammenfassen
                segs[segs.count - 1].sourceEnd = max(last.sourceEnd, b)
                pos = segs[segs.count - 1].resultStart + segs[segs.count - 1].length
                continue
            }
            segs.append(Segment(sourceStart: a, sourceEnd: b, resultStart: pos))
            pos += b - a
        }
        self.segments = segs
        self.totalFrames = pos

        // Halbe Überblendung je Schnittstelle: höchstens die Hälfte des kürzeren Nachbarn, Material neben den
        // Schnittpunkten muss vorhanden sein.
        let wanted = max(0, Int64((max(0, crossfade) * sampleRate / 2).rounded()))
        var halves: [Int64] = []
        if segs.count > 1 {
            for i in 0..<(segs.count - 1) {
                let a = segs[i], b = segs[i + 1]
                var h = min(wanted, a.length / 2, b.length / 2)
                h = min(h, b.sourceStart)                           // Material vor dem Anfang des nächsten
                if let total = sourceFrames { h = min(h, total - a.sourceEnd) }   // Material nach dem Ende des vorigen
                halves.append(max(0, h))
            }
        }
        self.halfFades = halves

        var zs: [Zone] = []
        for (i, s) in segs.enumerated() {
            let hPrev = i > 0 ? halves[i - 1] : 0
            let hNext = i < halves.count ? halves[i] : 0
            let bodyStart = s.resultStart + hPrev
            let bodyLen = s.length - hPrev - hNext
            if bodyLen > 0 {
                zs.append(Zone(resultStart: bodyStart, length: bodyLen, kind: .body(sourceStart: s.sourceStart + hPrev)))
            }
            if hNext > 0 {
                let next = segs[i + 1]
                zs.append(Zone(resultStart: next.resultStart - hNext, length: 2 * hNext,
                               kind: .join(aStart: s.sourceEnd - hNext, bStart: next.sourceStart - hNext)))
            }
        }
        self.zones = zs
    }

    /// Längste Überblendung (Frames) – für Zwischenpuffer.
    public var maxJoinLength: Int64 { (halfFades.max() ?? 0) * 2 }

    /// Index der Zone, die den Ergebnis-Frame enthält (nil = hinter dem Ende).
    public func zoneIndex(containing frame: Int64) -> Int? {
        guard frame >= 0, frame < totalFrames, !zones.isEmpty else { return nil }
        var lo = 0, hi = zones.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if zones[mid].resultStart <= frame { lo = mid } else { hi = mid - 1 }
        }
        return lo
    }

    /// Verstärkungen an Stelle `k` einer Überblendung der Länge `n` (Kosinus, gleiche Summe: nie lauter als
    /// die lautere Seite, also auch bei voll ausgesteuerten Aufnahmen keine Übersteuerung).
    @inline(__always)
    public static func fadeGains(_ k: Int64, of n: Int64) -> (out: Float, in: Float) {
        guard n > 0 else { return (0, 1) }
        let x = (Double(k) + 0.5) / Double(n)
        let gIn = Float(0.5 - 0.5 * cos(Double.pi * x))
        return (1 - gIn, gIn)
    }

    /// Bezugsrechnung für Tests: das Ergebnis aus einer Quelle im Speicher (je Kanal ein Feld).
    public func render(source: [[Float]]) -> [[Float]] {
        let channels = source.count
        var out = [[Float]](repeating: [Float](repeating: 0, count: Int(totalFrames)), count: channels)
        func sample(_ c: Int, _ i: Int64) -> Float {
            let ch = source[c]
            return i >= 0 && i < Int64(ch.count) ? ch[Int(i)] : 0
        }
        for z in zones {
            for k in 0..<z.length {
                let r = Int(z.resultStart + k)
                switch z.kind {
                case .body(let s):
                    for c in 0..<channels { out[c][r] = sample(c, s + k) }
                case .join(let a, let b):
                    let g = Self.fadeGains(k, of: z.length)
                    for c in 0..<channels { out[c][r] = sample(c, a + k) * g.out + sample(c, b + k) * g.in }
                }
            }
        }
        return out
    }
}
