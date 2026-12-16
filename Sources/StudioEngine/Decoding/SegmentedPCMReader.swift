import Foundation
import MLStudio

/// Liest die behaltenen Abschnitte eines Schnitts als einen durchgehenden Datenstrom (2.8).
///
/// Nach außen ein gewöhnlicher `PCMReader` mit der Länge des Ergebnisses: Export, Messdurchgang, Bearbeitungskette,
/// Blenden und Vorhören arbeiten unverändert damit. Innen folgt er dem `JoinPlan`: unveränderte Stücke werden direkt
/// aus der Quelle gelesen (Abtastwerte bitgenau), an jeder Schnittstelle wird über wenige Millisekunden überblendet
/// (Ende des vorigen Abschnitts aus, Anfang des nächsten ein) – ohne Knacken, ohne Lücke, ohne Längenänderung.
///
/// Nie die ganze Datei im Speicher: nur der Block des Aufrufers und ein kleiner Puffer für die Überblendung.
final class SegmentedPCMReader: PCMReader {
    let base: PCMReader
    let plan: JoinPlan
    /// Position im Ergebnis (Frames).
    private(set) var position: Int64 = 0
    private var zone = 0
    /// Leseposition der Quelle (nil = unbekannt, vor dem nächsten Lesen springen).
    private var basePosition: Int64?
    /// Zweite Seite einer Überblendung.
    private var joinBuffer: FloatBlock?
    /// Zwischenpuffer, wenn die Quelle weniger Frames liefert als verlangt.
    private var fillBuffer: FloatBlock?

    init(base: PCMReader, cuts: CutList, crossfade: Double = JoinPlan.defaultCrossfade) {
        self.base = base
        self.plan = JoinPlan(cuts: cuts, sampleRate: base.sampleRate, sourceFrames: base.lengthFrames, crossfade: crossfade)
        basePosition = nil
    }

    var sampleRate: Double { base.sampleRate }
    var channelCount: Int { base.channelCount }
    var sourceChannelCount: Int { base.sourceChannelCount }
    var lengthFrames: Int64? { plan.totalFrames }
    var format: SourceFormat { base.format }

    func seek(to frame: Int64) throws {
        position = min(max(0, frame), plan.totalFrames)
        zone = plan.zoneIndex(containing: position) ?? plan.zones.count
    }

    func read(into block: FloatBlock, maxFrames: Int) throws -> Int {
        block.frames = 0
        guard maxFrames > 0, position < plan.totalFrames, zone < plan.zones.count else { return 0 }
        let z = plan.zones[zone]
        let offset = position - z.resultStart
        let n = Int(min(Int64(min(maxFrames, block.capacity)), z.length - offset))
        guard n > 0 else {
            zone += 1
            return try read(into: block, maxFrames: maxFrames)
        }
        switch z.kind {
        case .body(let s):
            try fill(block, from: s + offset, frames: n)
        case .join(let a, let b):
            try fill(block, from: a + offset, frames: n)
            let other = buffer(&joinBuffer, frames: n)
            try fill(other, from: b + offset, frames: n)
            let channels = min(block.channelCount, other.channelCount)
            for i in 0..<n {
                let g = JoinPlan.fadeGains(offset + Int64(i), of: z.length)
                for c in 0..<channels {
                    block.channels[c][i] = block.channels[c][i] * g.out + other.channels[c][i] * g.in
                }
            }
        }
        block.frames = n
        position += Int64(n)
        if position >= z.resultEnd { zone += 1 }
        return n
    }

    func close() {
        base.close()
    }

    // MARK: Hilfen

    private func buffer(_ slot: inout FloatBlock?, frames: Int) -> FloatBlock {
        if let b = slot, b.capacity >= frames, b.channelCount == base.channelCount { return b }
        let b = FloatBlock(channels: base.channelCount, capacity: max(frames, 4096))
        slot = b
        return b
    }

    /// Genau `frames` Frames ab `sourceFrame` nach `target` (ab Index 0). Liefert die Quelle weniger (Dateiende),
    /// wird mit Stille aufgefüllt – die Länge des Ergebnisses bleibt exakt.
    private func fill(_ target: FloatBlock, from sourceFrame: Int64, frames: Int) throws {
        if basePosition != sourceFrame {
            try base.seek(to: sourceFrame)
            basePosition = sourceFrame
        }
        var got = try base.read(into: target, maxFrames: frames)
        if got < frames, got > 0 {
            let tmp = buffer(&fillBuffer, frames: frames)
            while got < frames {
                let k = try base.read(into: tmp, maxFrames: frames - got)
                if k == 0 { break }
                target.copy(from: tmp, sourceStart: 0, destStart: got, count: k)
                got += k
            }
        }
        if got < frames {
            target.zero(from: max(got, 0), count: frames - max(got, 0))
            basePosition = nil
        } else {
            basePosition = sourceFrame + Int64(frames)
        }
        target.frames = frames
    }
}
