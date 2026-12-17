import Foundation
import MLCore

/// Ein synthetischer Song (124 BPM) mit klaren Abschnitten – ruhige Fläche, Aufbau, Drop, Breakdown, zweiter Drop –
/// für das Vorschau-Werkzeug, Tests und Messungen. Er läuft denselben Weg wie die Wiedergabe:
/// Abtastwerte → FFT (4096) → Analyse → Aufbereitung je Bild.
public enum VisualizerMusicSim {
    public static let sampleRate = 44_100.0
    public static let tempo = 124.0
    public static var beat: Double { 60 / tempo }

    /// Abschnitt zu einer Zeit (für Beschriftungen).
    public static func section(at t: Double) -> String {
        switch t {
        case ..<10: return "ruhig"
        case ..<18: return "Aufbau"
        case ..<34: return "Drop"
        case ..<42: return "Breakdown"
        case ..<56: return "Drop 2"
        default: return "Ausklang"
        }
    }

    /// Abtastwerte (mono, −1…1).
    public static func render(seconds: Double) -> [Float] {
        let n = Int(seconds * sampleRate)
        var out = [Float](repeating: 0, count: n)
        var noiseState: UInt32 = 0x1234_5678
        var hatHP: Float = 0, hatPrev: Float = 0
        let chords: [[Double]] = [[220, 261.6, 329.6], [174.6, 220, 261.6], [196, 246.9, 293.7], [164.8, 207.7, 246.9]]
        let bassNotes: [Double] = [55, 43.65, 49, 41.2]
        let arp: [Double] = [880, 1046.5, 1318.5, 1760, 1318.5, 1046.5]
        let beatLen = beat
        for i in 0..<n {
            let t = Double(i) / sampleRate
            let sec = section(at: t)
            let barIndex = Int(t / (beatLen * 4)) % 4
            let posInBeat = t.truncatingRemainder(dividingBy: beatLen)
            let beatInBar = Int(t / beatLen) % 4
            let eighth = t.truncatingRemainder(dividingBy: beatLen / 2)
            let sixteenth = t.truncatingRemainder(dividingBy: beatLen / 4)
            noiseState = noiseState &* 1_664_525 &+ 1_013_904_223
            let noise = Float(Int32(bitPattern: noiseState)) / Float(Int32.max)
            var s: Float = 0
            // Fläche
            let padGain: Float = sec == "ruhig" ? 0.10 : (sec == "Breakdown" ? 0.12 : 0.06)
            for f in chords[barIndex] {
                s += padGain * Float(sin(2 * .pi * f * t) * (0.6 + 0.4 * sin(2 * .pi * 0.25 * t)))
            }
            let drums = sec == "Drop" || sec == "Drop 2"
            // Kick
            if drums || (sec == "Aufbau" && t > 14) {
                let f = 45 + 75 * exp(-posInBeat * 30)
                s += 0.9 * Float(exp(-posInBeat * 7) * sin(2 * .pi * f * posInBeat))
            }
            // Snare auf 2 und 4
            if drums && (beatInBar == 1 || beatInBar == 3) {
                let env = Float(exp(-posInBeat * 18))
                s += env * (0.35 * noise + 0.25 * Float(sin(2 * .pi * 185 * posInBeat)))
            }
            // Hi-Hats (Hochpass-Rauschen), im Aufbau immer dichter
            let hatGrid: Double
            switch sec {
            case "Aufbau": hatGrid = t < 14 ? beatLen / 2 : beatLen / 4
            case "Drop 2": hatGrid = beatLen / 4
            case "Drop", "Breakdown": hatGrid = beatLen / 2
            default: hatGrid = 0
            }
            if hatGrid > 0 {
                let p = t.truncatingRemainder(dividingBy: hatGrid)
                hatHP = 0.92 * (hatHP + noise - hatPrev)
                hatPrev = noise
                s += 0.22 * Float(exp(-p * 60)) * hatHP
            }
            // Bass in Achteln
            if drums || sec == "Aufbau" {
                let f = bassNotes[barIndex]
                let env = Float(exp(-eighth * 6))
                var saw: Float = 0
                for h in 1...5 { saw += Float(sin(2 * .pi * f * Double(h) * t) / Double(h)) }
                s += (sec == "Aufbau" ? 0.12 : 0.28) * env * saw
            }
            // Arpeggio im Breakdown und im zweiten Drop
            if sec == "Breakdown" || sec == "Drop 2" {
                let step = Int(t / (beatLen / 4)) % arp.count
                let env = Float(exp(-sixteenth * 14))
                s += 0.10 * env * Float(sin(2 * .pi * arp[step] * t))
            }
            // Ausklang
            if sec == "Ausklang" { s *= Float(max(0, 1 - (t - 56) / 4)) }
            out[i] = max(-1, min(1, s * 0.6))
        }
        return out
    }

    /// Werte je Bild über die ganze Länge (echter Weg: FFT → Analyse → Aufbereitung).
    public static func uniforms(seconds: Double, fps: Double = 60, pcm: [Float]? = nil) -> [VisualizerUniforms] {
        let samples = pcm ?? render(seconds: seconds)
        let fft = SpectrumFFT(size: VisualizerFeed.spectrumSize)
        let feed = VisualizerFeed()
        let hop = sampleRate / fps
        let frames = Int(seconds * fps)
        var window = [Float](repeating: 0, count: VisualizerFeed.spectrumSize)
        var mags = [Float](repeating: 0, count: fft.binCount)
        var result: [VisualizerUniforms] = []
        result.reserveCapacity(frames)
        for k in 0..<frames {
            let end = Int(Double(k + 1) * hop)
            let start = end - window.count
            for i in 0..<window.count {
                let j = start + i
                window[i] = j >= 0 && j < samples.count ? samples[j] : 0
            }
            window.withUnsafeBufferPointer { w in
                mags.withUnsafeMutableBufferPointer { m in fft.magnitudes(w, into: m) }
            }
            let u = mags.withUnsafeBufferPointer { feed.advance(magnitudes: $0, binWidth: sampleRate / Double(VisualizerFeed.spectrumSize), dt: 1 / fps) }
            result.append(u)
        }
        return result
    }
}
