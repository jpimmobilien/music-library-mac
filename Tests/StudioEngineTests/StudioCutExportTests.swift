import AVFoundation
import XCTest
import MLCore
import MLStudio
import MLTags
@testable import StudioEngine

/// 2.8: Mehrfach-Schnitt im Export – zusammengesetzter Datenstrom, alle Formate, exakte Länge, verlustfreie Abschnitte,
/// keine Knackser an den Schnittstellen, Metadaten, Blenden, Bearbeitung, Abbruch.
final class StudioCutExportTests: XCTestCase {
    var dir: URL!

    override func setUpWithError() throws {
        dir = try TS.makeDir("cuts")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    private func r(_ a: Double, _ b: Double) -> TrimRange { TrimRange(start: a, end: b) }

    /// Drei Schnitte in einer 30-Sekunden-Datei: übrig 21,5 s.
    private var threeCuts: CutList {
        var c = CutList(duration: 30)
        c.removeAll([r(5, 8), r(12, 12.5), r(20, 25)])
        return c
    }

    /// Liest einen PCMReader vollständig in wechselnd großen Stücken.
    private func readAll(_ reader: PCMReader, chunks: [Int] = [1000, 4096, 333, 32_768, 7]) throws -> [[Float]] {
        var out = [[Float]](repeating: [], count: reader.channelCount)
        let block = FloatBlock(channels: reader.channelCount, capacity: 32_768)
        var i = 0
        while true {
            let n = try reader.read(into: block, maxFrames: chunks[i % chunks.count])
            i += 1
            if n == 0 { break }
            for c in 0..<reader.channelCount { out[c].append(contentsOf: UnsafeBufferPointer(start: block.channels[c], count: n)) }
        }
        return out
    }

    /// Größter Unterschied zweier Signale (gleiche Länge erwartet).
    private func maxDiff(_ a: [[Float]], _ b: [[Float]], skipping zones: [JoinPlan.Zone] = []) -> Float {
        var m: Float = 0
        for c in 0..<min(a.count, b.count) {
            let n = min(a[c].count, b[c].count)
            var i = 0
            while i < n {
                if let z = zones.first(where: { Int64(i) >= $0.resultStart && Int64(i) < $0.resultEnd }), case .join = z.kind {
                    i = Int(z.resultEnd)
                    continue
                }
                m = max(m, abs(a[c][i] - b[c][i]))
                i += 1
            }
        }
        return m
    }

    // MARK: Zusammengesetzter Datenstrom

    func testSegmentedReaderMatchesReferenceAndSeeks() async throws {
        let wav = try TS.writePCM(dir.appendingPathComponent("q.wav"), rate: 44_100, channels: 2, bits: 24, seconds: 30, signal: .sweep)
        let source = try TS.readAll(wav)
        let cuts = threeCuts
        let base = try await SourceOpener.open(wav, downmixToStereo: true)
        let reader = SegmentedPCMReader(base: base, cuts: cuts)
        defer { reader.close() }
        XCTAssertEqual(reader.lengthFrames, Int64(21.5 * 44_100))
        let expected = reader.plan.render(source: source.channels)
        let got = try readAll(reader)
        XCTAssertEqual(got[0].count, expected[0].count, "exakte Länge")
        XCTAssertEqual(maxDiff(got, expected), 0, accuracy: 1e-6, "Datenstrom = Bezugsrechnung")
        XCTAssertEqual(maxDiff(got, expected, skipping: reader.plan.zones), 0, "außerhalb der Überblendungen bitgenau")

        // Springen an beliebige Stellen (auch mitten in eine Überblendung)
        let block = FloatBlock(channels: 2, capacity: 2048)
        var probes: [Int64] = [0, 100, Int64(5 * 44_100) - 50, Int64(5 * 44_100) + 10, 600_000, Int64(21.5 * 44_100) - 300]
        for z in reader.plan.zones { probes.append(z.resultStart) }
        for p in probes {
            try reader.seek(to: p)
            let n = try reader.read(into: block, maxFrames: 2048)
            XCTAssertGreaterThan(n, 0)
            for i in 0..<n {
                XCTAssertEqual(block.channels[0][i], expected[0][Int(p) + i], accuracy: 1e-6, "Sprung nach \(p)")
            }
        }
        try reader.seek(to: reader.plan.totalFrames)
        XCTAssertEqual(try reader.read(into: block, maxFrames: 100), 0, "hinter dem Ende nichts mehr")
    }

    // MARK: Export in allen Formaten

    func testExportWithCutsAllFormatsExactLength() async throws {
        let wav = try TS.writePCM(dir.appendingPathComponent("q.wav"), rate: 44_100, channels: 2, bits: 16, seconds: 30, signal: .sweep)
        let cuts = threeCuts
        let source = try TS.readAll(wav)
        let plan = JoinPlan(cuts: cuts, sampleRate: 44_100, sourceFrames: Int64(source.frames))
        let reference = plan.render(source: source.channels)
        for format in [StudioFormat.wav, .flac, .aiff, .mp3, .m4a] {
            let out = dir.appendingPathComponent("ergebnis.\(format.fileExtension)")
            let (res, progress) = try await TS.export(ExportRequest(input: wav, trim: nil, options: .defaults(for: format),
                                                                    metadata: StudioMetadata(title: "Geschnitten"), output: out, cuts: cuts))
            XCTAssertFalse(res.passthrough)
            XCTAssertEqual(progress.last ?? 0, 1, accuracy: 0.001)
            let tolerance = format.isLossless ? 0.0001 : (format == .mp3 ? 0.0005 : 0.03)
            XCTAssertEqual(res.duration, 21.5, accuracy: tolerance, "\(format): Länge = Summe der Abschnitte")
            let decoded = try TS.readAll(out)
            if format.isLossless {
                XCTAssertEqual(decoded.frames, reference[0].count, "\(format): framegenau")
                XCTAssertLessThan(maxDiff(decoded.channels, reference), 1.0 / 16_000, "\(format): gleiche Werte")
            } else {
                let (lag, snr) = TS.alignedSNR(reference: reference, test: decoded.channels)
                TS.log(String(format: "Schnitt %@: Versatz %d, Störabstand %.1f dB, Länge %.4f s", format.label, lag, snr, res.duration))
                XCTAssertLessThanOrEqual(abs(lag), 2, "\(format): Abschnitte an der richtigen Stelle")
                XCTAssertGreaterThan(snr, 20, "\(format): Inhalt stimmt")
            }
            if format.supportsTags { XCTAssertEqual(try TagFile.read(url: out).values.title, "Geschnitten", "\(format): Tags") }
            try? FileManager.default.removeItem(at: out)
        }
    }

    func testLosslessSameFormatKeepsSamplesExceptJoins() async throws {
        let wav = try TS.writePCM(dir.appendingPathComponent("q.wav"), rate: 48_000, channels: 2, bits: 24, seconds: 30, signal: .sweep)
        let flac = dir.appendingPathComponent("q.flac")
        _ = try await TS.export(ExportRequest(input: wav, trim: nil, options: .defaults(for: .flac), metadata: StudioMetadata(), output: flac))
        let source = try TS.readAll(flac)
        let cuts = threeCuts
        let out = dir.appendingPathComponent("schnitt.flac")
        let (res, _) = try await TS.export(ExportRequest(input: flac, trim: nil, options: .defaults(for: .flac), metadata: StudioMetadata(),
                                                         output: out, preferPassthrough: true, copyTagsFrom: flac, cuts: cuts))
        XCTAssertEqual(res.bitDepth, 24, "Bittiefe der Quelle")
        XCTAssertEqual(res.sampleRate, 48_000)
        let plan = JoinPlan(cuts: cuts, sampleRate: 48_000, sourceFrames: Int64(source.frames))
        let reference = plan.render(source: source.channels)
        let decoded = try TS.readAll(out)
        XCTAssertEqual(decoded.frames, Int(plan.totalFrames))
        XCTAssertEqual(maxDiff(decoded.channels, reference, skipping: plan.zones), 0, "außerhalb der Schnittstellen bitgenau (kein Dither)")
        XCTAssertLessThan(maxDiff(decoded.channels, reference), 1.0 / 4_000_000, "Überblendung nur gerundet")
    }

    func testMP3WithCutsIsReencodedSampleAccurate() async throws {
        let wav = try TS.writePCM(dir.appendingPathComponent("q.wav"), rate: 44_100, channels: 2, bits: 16, seconds: 30, signal: .sweep)
        let mp3 = dir.appendingPathComponent("q.mp3")
        _ = try await TS.export(ExportRequest(input: wav, trim: nil, options: ExportOptions(format: .mp3, mp3Bitrate: 256),
                                              metadata: StudioMetadata(), output: mp3))
        let out = dir.appendingPathComponent("schnitt.mp3")
        let (res, _) = try await TS.export(ExportRequest(input: mp3, trim: nil, options: ExportOptions(format: .mp3, mp3Bitrate: 256),
                                                         metadata: StudioMetadata(), output: out, preferPassthrough: true,
                                                         copyTagsFrom: mp3, cuts: threeCuts))
        XCTAssertFalse(res.passthrough, "mehrere Schnitte: samplegenau neu kodiert")
        XCTAssertEqual(res.bitrateKbps, 256, "gleiche Bitrate")
        let info = try MP3Stream.scan(url: out)
        XCTAssertEqual(info.duration, 21.5, accuracy: 0.0001, "samplegenau laut LAME-Angaben")
        // Ohne entfernte Bereiche bleibt es beim Schneiden ohne Neukodierung
        var onlyBounds = CutList(duration: 30)
        onlyBounds.setBounds(start: 2, end: 9)
        let out2 = dir.appendingPathComponent("rand.mp3")
        let (res2, _) = try await TS.export(ExportRequest(input: mp3, trim: r(2, 9), options: ExportOptions(format: .mp3, mp3Bitrate: 256),
                                                          metadata: StudioMetadata(), output: out2, preferPassthrough: true,
                                                          copyTagsFrom: mp3, cuts: onlyBounds))
        XCTAssertTrue(res2.passthrough)
        XCTAssertEqual(res2.duration, 7, accuracy: 0.03)
    }

    func testM4AWithCutsKeepsBitrate() async throws {
        let wav = try TS.writePCM(dir.appendingPathComponent("q.wav"), rate: 44_100, channels: 2, bits: 16, seconds: 30, signal: .sweep)
        let m4a = dir.appendingPathComponent("q.m4a")
        _ = try await TS.export(ExportRequest(input: wav, trim: nil, options: ExportOptions(format: .m4a, aacBitrate: 192),
                                              metadata: StudioMetadata(), output: m4a))
        let out = dir.appendingPathComponent("schnitt.m4a")
        let (res, _) = try await TS.export(ExportRequest(input: m4a, trim: nil, options: ExportOptions(format: .m4a, aacBitrate: 192),
                                                         metadata: StudioMetadata(), output: out, preferPassthrough: true,
                                                         copyTagsFrom: m4a, cuts: threeCuts))
        XCTAssertFalse(res.passthrough)
        XCTAssertEqual(res.duration, 21.5, accuracy: 0.03)
        XCTAssertEqual(Double(res.bitrateKbps), 192, accuracy: 24)
    }

    // MARK: Übergänge

    func testNoClicksAtJoins() async throws {
        // Sinus, dessen Phase bei 10 s springt: ein harter Schnitt 9,5 → 10,5 s erzeugt einen Sprung
        let rate = 44_100.0
        let url = dir.appendingPathComponent("phase.wav")
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1,
                                       AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false,
                                       AVLinearPCMIsNonInterleaved: false]
        let total = Int(20 * rate)
        try autoreleasepool {
            let f = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
            let buf = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(total))!
            for i in 0..<total {
                let t = Double(i) / rate
                buf.floatChannelData![0][i] = Float(0.95 * sin(2 * Double.pi * 440 * t + (t >= 10 ? 2.2 : 0)))
            }
            buf.frameLength = AVAudioFrameCount(total)
            try f.write(from: buf)
        }
        var cuts = CutList(duration: 20)
        cuts.remove(r(9.5013, 10.5))
        let out = dir.appendingPathComponent("weich.wav")
        _ = try await TS.export(ExportRequest(input: url, trim: nil, options: ExportOptions(format: .wav, pcmDepth: .float32),
                                              metadata: StudioMetadata(), output: out, cuts: cuts))
        let a = try TS.readAll(out)
        var maxStep: Float = 0
        for c in 0..<a.channels.count {
            for i in 1..<a.frames { maxStep = max(maxStep, abs(a.channels[c][i] - a.channels[c][i - 1])) }
        }
        let natural = Float(0.95 * 2 * Double.pi * 440 / rate)
        TS.log(String(format: "Schnittstelle: größter Schritt %.4f (Sinus allein %.4f)", maxStep, natural))
        XCTAssertLessThan(maxStep, natural * 1.6, "kein Knacken an der Schnittstelle")
        XCTAssertLessThanOrEqual(TS.peaks(a).max() ?? 2, 0.951, "keine Übersteuerung")
    }

    // MARK: Metadaten, Blenden, Bearbeitung

    func testMetadataKeptWithCuts() async throws {
        let wav = try TS.writePCM(dir.appendingPathComponent("q.wav"), rate: 44_100, channels: 2, bits: 16, seconds: 30, signal: .sweep)
        let mp3 = dir.appendingPathComponent("q.mp3")
        _ = try await TS.export(ExportRequest(input: wav, trim: nil, options: .defaults(for: .mp3), metadata: StudioMetadata(), output: mp3))
        var v = TagValues()
        v.title = "Lied"
        v.artists = ["Band"]
        v.album = "Album"
        v.year = 2001
        v.genres = ["Pop"]
        v.lyrics = "Strophe\nRefrain"
        try TagFile.write(url: mp3, edit: TagEdit(values: v, fields: Set(TagField.allCases),
                                                  pictures: .replaceAll([EmbeddedPicture(kind: .frontCover, mimeType: "image/png", data: TS.png)])))
        let out = dir.appendingPathComponent("schnitt.mp3")
        _ = try await TS.export(ExportRequest(input: mp3, trim: nil, options: .defaults(for: .mp3), metadata: StudioMetadata(),
                                              output: out, preferPassthrough: true, copyTagsFrom: mp3, cuts: threeCuts))
        let tags = try TagFile.read(url: out).values
        XCTAssertEqual(tags.title, "Lied")
        XCTAssertEqual(tags.artists, ["Band"])
        XCTAssertEqual(tags.album, "Album")
        XCTAssertEqual(tags.year, 2001)
        XCTAssertEqual(tags.genres, ["Pop"])
        XCTAssertEqual(tags.lyrics, "Strophe\nRefrain")
        XCTAssertEqual(tags.frontCover?.data, TS.png)
    }

    func testFadesFollowTheResult() async throws {
        let wav = try TS.writePCM(dir.appendingPathComponent("q.wav"), rate: 44_100, channels: 1, bits: 32, seconds: 30, signal: .sine(1000, 0.5))
        let out = dir.appendingPathComponent("blende.wav")
        _ = try await TS.export(ExportRequest(input: wav, trim: nil, options: ExportOptions(format: .wav, pcmDepth: .float32, keepMono: true),
                                              metadata: StudioMetadata(), output: out, fadeIn: 1, fadeOut: 1, cuts: threeCuts))
        let a = try TS.readAll(out)
        XCTAssertEqual(a.duration, 21.5, accuracy: 0.0001)
        func peak(_ from: Double, _ to: Double) -> Float {
            a.channels[0][Int(from * 44_100)..<Int(to * 44_100)].map { abs($0) }.max() ?? 0
        }
        XCTAssertLessThan(peak(0, 0.05), 0.05, "Einblenden am Anfang des Ergebnisses")
        XCTAssertGreaterThan(peak(5, 6), 0.49, "Mitte unverändert")
        XCTAssertLessThan(peak(21.45, 21.5), 0.05, "Ausblenden am Ende des Ergebnisses")
    }

    func testEditedExportWithCutsHasExactLength() async throws {
        let wav = try TS.writePCM(dir.appendingPathComponent("q.wav"), rate: 44_100, channels: 2, bits: 16, seconds: 30, signal: .sweep)
        var edit = TrackEdit()
        edit.gainDb = 3
        let out = dir.appendingPathComponent("bearbeitet.wav")
        let (res, _) = try await TS.export(ExportRequest(input: wav, trim: nil, options: .defaults(for: .wav), metadata: StudioMetadata(),
                                                         output: out, edit: edit, cuts: threeCuts))
        XCTAssertEqual(res.duration, 21.5, accuracy: 0.002)
        var faster = TrackEdit()
        faster.speed = 2
        let out2 = dir.appendingPathComponent("schneller.wav")
        let (res2, _) = try await TS.export(ExportRequest(input: wav, trim: nil, options: .defaults(for: .wav), metadata: StudioMetadata(),
                                                          output: out2, edit: faster, cuts: threeCuts))
        XCTAssertEqual(res2.duration, 21.5 / 2, accuracy: 0.05, "Schnitt vor dem Tempo")
    }

    // MARK: Abbruch

    func testCancelledExportWithCutsLeavesNothing() async throws {
        let wav = dir.appendingPathComponent("lang.wav")
        try TS.writeLongWAV(wav, rate: 44_100, seconds: 600)
        var cuts = CutList(duration: 600)
        cuts.removeAll([r(10, 20), r(100, 300)])
        let out = dir.appendingPathComponent("abbruch.mp3")
        let task = Task { try await TS.export(ExportRequest(input: wav, trim: nil, options: .defaults(for: .mp3), metadata: StudioMetadata(),
                                                            output: out, cuts: cuts)) }
        try await Task.sleep(nanoseconds: 300_000_000)
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("hätte abgebrochen werden müssen")
        } catch {
            XCTAssertFalse(FileManager.default.fileExists(atPath: out.path), "keine halbe Datei")
        }
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0 != "lang.wav" }
        XCTAssertTrue(leftovers.isEmpty, "keine Zwischendateien: \(leftovers)")
    }
}
