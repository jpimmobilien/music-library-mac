import AVFoundation
import Foundation
import MLCore
import MLStudio

/// Vorhören im Editor über einen eigenen AVAudioEngine + AVAudioPlayerNode – völlig getrennt vom
/// Hauptplayer (Hauptplayer, EQ und Tonhöhe bleiben unberührt).
///
/// Dateien, die AVAudioFile öffnet, werden mit `scheduleSegment` abgespielt; andere (Ogg, Video,
/// FFmpeg-Formate) werden im Hintergrund blockweise dekodiert und als Puffer eingeplant.
@MainActor
public final class StudioPreviewPlayer: StudioPreviewing {
    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private var file: AVAudioFile?
    private var streamURL: URL?
    private var format: AVAudioFormat?
    private var fileDuration: Double = 0
    /// Tempofaktor der laufenden Wiedergabe (bei bearbeitetem Vorhören ≠ 1).
    private var playbackSpeed: Double = 1
    /// Startversatz der laufenden bzw. letzten Wiedergabe (Sekunden).
    private var startOffset: Double = 0
    private var endTime: Double?
    /// Position beim Anhalten (nil = nicht angehalten).
    private var pausedAt: Double?
    /// Zählt Wiedergaben; Rückmeldungen älterer Wiedergaben werden ignoriert.
    private var generation = 0
    private var playing = false
    /// Hintergrund-Dekodierung (nur für Formate ohne AVAudioFile); auch im deinit abbrechbar.
    nonisolated(unsafe) private var streamTask: Task<Void, Never>?
    private var attached = false
    /// Geladene Datei (für das Vorhören mit Bearbeitung immer über den Datenstrom).
    private var loadedURL: URL?
    /// Klangbearbeitung beim Vorhören („Titel bearbeiten“).
    private var editSettings: TrackEdit?
    private var editGain: Double?
    /// 2.8: Schnitt (nur mit entfernten Bereichen gesetzt).
    private var cuts: CutList?
    /// Schnitt der laufenden bzw. letzten Wiedergabe – solange gesetzt, zählen `startOffset`, `endTime` und `pausedAt`
    /// in Zeit des Ergebnisses.
    private var playingCuts: CutList?
    /// Ende der laufenden Wiedergabe in Zeit der Quelle (für Neustarts an derselben Stelle).
    private var lastSourceEnd: Double?

    public var onFinish: (() -> Void)?

    private var editActive: Bool { editSettings.map { !$0.isNeutral } ?? false }
    /// Tempofaktor der Bearbeitung (Position im Original = abgespielte Zeit × Faktor).
    private var speedFactor: Double { editActive ? (editSettings?.normalized().speed ?? 1) : 1 }

    public func setEdit(_ edit: TrackEdit?, normalizationGainDb: Double?) {
        let wasActive = editActive
        let old = editSettings
        editSettings = edit.map { $0.normalized() }
        editGain = normalizationGainDb
        guard playing, (wasActive || editActive), old != editSettings || wasActive != editActive else { return }
        // An derselben Stelle mit den neuen Einstellungen weiterspielen
        let p = position
        let end = lastSourceEnd
        play(from: p, to: end)
    }

    public func setCuts(_ newCuts: CutList?) {
        let active = (newCuts?.hasRemovals ?? false) ? newCuts : nil
        guard active != cuts else { return }
        let p = position
        cuts = active
        // Läuft die Wiedergabe, an derselben Stelle der Quelle mit dem neuen Schnitt weiter
        if playing { play(from: p, to: lastSourceEnd) }
    }

    /// Zeit der Quelle zu einer Zeit des Datenstroms (Ergebnis bei Schnitt).
    private func sourceTime(_ streamTime: Double) -> Double {
        playingCuts.map { $0.sourceTime(forResult: streamTime) } ?? streamTime
    }

    /// Länge des Datenstroms (Ergebnis bei Schnitt).
    private var streamDuration: Double { playingCuts?.resultDuration ?? fileDuration }

    public init() {}

    deinit {
        streamTask?.cancel()
    }

    public var isPlaying: Bool { playing }

    public var position: Double { sourceTime(streamPosition) }

    /// Position im Datenstrom (bei Schnitt: im Ergebnis).
    private var streamPosition: Double {
        if let pausedAt { return pausedAt }
        guard playing, let rate = format?.sampleRate, rate > 0,
              let nodeTime = node.lastRenderTime, nodeTime.isSampleTimeValid,
              let playerTime = node.playerTime(forNodeTime: nodeTime) else { return startOffset }
        let t = startOffset + max(0, Double(playerTime.sampleTime)) / rate * playbackSpeed
        return min(t, endTime ?? streamDuration)
    }

    public func load(_ url: URL) throws {
        stop()
        file = nil
        streamURL = nil
        loadedURL = url
        startOffset = 0
        pausedAt = nil
        playingCuts = nil
        let newFormat: AVAudioFormat
        if let f = try? AVAudioFile(forReading: url) {
            file = f
            newFormat = f.processingFormat
            fileDuration = f.processingFormat.sampleRate > 0 ? Double(f.length) / f.processingFormat.sampleRate : 0
        } else {
            // Format über die Leser prüfen (Ogg, Video, FFmpeg) – kurz und synchron nur für die Kopfdaten
            let probe = try Self.probeStream(url)
            guard let fmt = AVAudioFormat(standardFormatWithSampleRate: probe.rate, channels: AVAudioChannelCount(probe.channels)) else {
                throw StudioError.unsupportedFile(url.pathExtension.lowercased())
            }
            streamURL = url
            newFormat = fmt
            fileDuration = probe.duration
        }
        if !attached {
            engine.attach(node)
            attached = true
        }
        if format != newFormat {
            engine.disconnectNodeOutput(node)
            engine.connect(node, to: engine.mainMixerNode, format: newFormat)
        }
        format = newFormat
        engine.prepare()
    }

    /// Kopfdaten einer Datei, die AVAudioFile nicht öffnet.
    private static func probeStream(_ url: URL) throws -> (rate: Double, channels: Int, duration: Double) {
        let ext = url.pathExtension.lowercased()
        if SourceOpener.oggExtensions.contains(ext), let r = try? OggPCMReader(url: url, downmixToStereo: true) {
            return (r.sampleRate, r.channelCount, r.durationSeconds ?? 0)
        }
        // AVAsset-Angaben synchron abzufragen ist nicht vorgesehen; Abtastrate und Kanäle beim
        // Abspielen ermitteln – hier Standardwerte, die beim ersten Abspielen angepasst werden.
        let supported = SourceOpener.videoExtensions.contains(ext) || FFmpegTool.path != nil
        guard supported else { throw StudioError.unsupportedFile(ext) }
        return (44_100, 2, 0)
    }

    public func play(from start: Double, to end: Double?) {
        guard let format, format.sampleRate > 0 else { return }
        haltNode()
        generation += 1
        let gen = generation
        lastSourceEnd = end
        pausedAt = nil
        if !engine.isRunning {
            do { try engine.start() } catch { return }
        }
        playbackSpeed = speedFactor
        // 2.8: Schnitt – immer über den Datenstrom, Zeiten im Ergebnis
        if let cuts, let url = loadedURL {
            playingCuts = cuts
            let total = cuts.resultDuration
            let begin = min(max(0, cuts.resultTime(forSource: start)), total)
            startOffset = begin
            endTime = end.map { max(begin, min(total, cuts.resultTime(forSource: $0))) }
            guard begin < (endTime ?? total) - 0.001 else { finish(gen, force: true); return }
            playing = true
            node.play()
            startStreaming(url: url, start: begin, end: endTime, generation: gen, edit: editActive ? editSettings : nil, gain: editGain,
                           cuts: cuts, sourceStart: start, sourceEnd: end)
            return
        }
        playingCuts = nil
        let begin = max(0, min(start, fileDuration > 0 ? fileDuration : start))
        startOffset = begin
        endTime = end.map { max(begin, $0) }
        if editActive, let url = loadedURL {
            // Bearbeitet vorhören: immer über den Datenstrom und die Bearbeitungskette
            playing = true
            node.play()
            startStreaming(url: url, start: begin, end: end, generation: gen, edit: editSettings, gain: editGain,
                           cuts: nil, sourceStart: begin, sourceEnd: end)
        } else if let file {
            let rate = format.sampleRate
            let first = AVAudioFramePosition((begin * rate).rounded())
            let last = end.map { AVAudioFramePosition(($0 * rate).rounded()) } ?? file.length
            let count = AVAudioFrameCount(max(0, min(last, file.length) - first))
            guard count > 0, first < file.length else { finish(gen); return }
            node.scheduleSegment(file, startingFrame: first, frameCount: count, at: nil,
                                 completionCallbackType: .dataPlayedBack) { [weak self] _ in
                Task { @MainActor [weak self] in self?.finish(gen) }
            }
            node.play()
            playing = true
        } else if let url = streamURL {
            playing = true
            node.play()
            startStreaming(url: url, start: begin, end: end, generation: gen, edit: nil, gain: nil,
                           cuts: nil, sourceStart: begin, sourceEnd: end)
        }
    }

    /// Dekodiert im Hintergrund und plant Puffer ein (höchstens ~2 Sekunden im Voraus).
    /// `start`/`end`: Zeiten im Datenstrom (bei Schnitt im Ergebnis); `sourceStart`/`sourceEnd`: dieselben Stellen in
    /// Zeit der Quelle (für einen Neustart nach Formatwechsel).
    private func startStreaming(url: URL, start: Double, end: Double?, generation gen: Int, edit: TrackEdit?, gain: Double?,
                                cuts: CutList?, sourceStart: Double, sourceEnd: Double?) {
        let node = self.node
        guard let format else { return }
        streamTask = Task.detached(priority: .userInitiated) { [weak self] in
            do {
                let opened = try await SourceOpener.open(url, downmixToStereo: true)
                let reader: PCMReader = cuts.map { SegmentedPCMReader(base: opened, cuts: $0) } ?? opened
                defer { reader.close() }
                guard Int(reader.sampleRate.rounded()) == Int(format.sampleRate.rounded()), reader.channelCount == Int(format.channelCount) else {
                    // Format weicht ab: Verbindung auf dem Hauptthread anpassen und neu starten
                    let rate = reader.sampleRate, ch = reader.channelCount, dur = opened.durationSeconds ?? 0
                    await MainActor.run { [weak self] in
                        self?.reconnect(rate: rate, channels: ch, duration: dur, restartFrom: sourceStart, to: sourceEnd, generation: gen)
                    }
                    return
                }
                let rate = reader.sampleRate
                let first = Int64((start * rate).rounded())
                if first > 0 { try reader.seek(to: first) }
                var remaining: Int64? = end.map { max(0, Int64(($0 * rate).rounded()) - first) }
                let pending = PendingCounter()
                let chunk = Int(rate / 4)
                let chain = edit.map { EditChain(sampleRate: rate, channels: reader.channelCount, parameters: $0.chainParameters(normalizationGainDb: gain)) }
                let channels = reader.channelCount
                // Ausgabe der Kette als Puffer einplanen
                func scheduleChain(_ p: [UnsafeMutablePointer<Float>], _ k: Int) {
                    guard k > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(k)),
                          let dst = buffer.floatChannelData else { return }
                    for c in 0..<channels { dst[c].update(from: p[c], count: k) }
                    buffer.frameLength = AVAudioFrameCount(k)
                    pending.increment()
                    Self.schedule(buffer, on: node) { pending.decrement() }
                }
                let block = FloatBlock(channels: reader.channelCount, capacity: chunk)
                while !Task.isCancelled {
                    if self == nil { return }
                    if let r = remaining, r <= 0 { break }
                    while pending.value >= 8 && !Task.isCancelled { try await Task.sleep(nanoseconds: 20_000_000) }
                    let want = remaining.map { Int(min(Int64(chunk), $0)) } ?? chunk
                    let n = try reader.read(into: block, maxFrames: want)
                    if n == 0 { break }
                    remaining = remaining.map { $0 - Int64(n) }
                    if let chain {
                        try chain.push(block.channels.map { UnsafePointer($0) }, frames: n) { p, k in scheduleChain(p, k) }
                        continue
                    }
                    guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(chunk)) else { break }
                    if let dst = buffer.floatChannelData {
                        for c in 0..<reader.channelCount { dst[c].update(from: block.channels[c], count: n) }
                    }
                    buffer.frameLength = AVAudioFrameCount(n)
                    pending.increment()
                    Self.schedule(buffer, on: node) { pending.decrement() }
                }
                if Task.isCancelled { return }
                if let chain { try chain.finish { p, k in scheduleChain(p, k) } }
                // Ende: nach dem letzten Puffer melden
                guard let silence = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1) else { return }
                silence.frameLength = 1
                node.scheduleBuffer(silence, at: nil, options: [], completionCallbackType: .dataPlayedBack) { [weak self] _ in
                    Task { @MainActor [weak self] in self?.finish(gen) }
                }
            } catch {
                await MainActor.run { [weak self] in self?.finish(gen) }
            }
        }
    }

    /// Puffer einplanen (synchron; die Rückmeldung kommt auf einem Audio-Thread).
    nonisolated private static func schedule(_ buffer: AVAudioPCMBuffer, on node: AVAudioPlayerNode, done: @escaping @Sendable () -> Void) {
        node.scheduleBuffer(buffer, completionHandler: done)
    }

    private func reconnect(rate: Double, channels: Int, duration: Double, restartFrom start: Double, to end: Double?, generation gen: Int) {
        guard gen == generation, let fmt = AVAudioFormat(standardFormatWithSampleRate: rate, channels: AVAudioChannelCount(channels)) else { return }
        haltNode()
        engine.disconnectNodeOutput(node)
        engine.connect(node, to: engine.mainMixerNode, format: fmt)
        format = fmt
        fileDuration = duration
        play(from: start, to: end)
    }

    private func finish(_ gen: Int, force: Bool = false) {
        guard gen == generation, playing || force else { return }
        playing = false
        pausedAt = nil
        startOffset = endTime ?? streamDuration
        node.stop()
        onFinish?()
    }

    /// Hält den Knoten an, ohne `onFinish` auszulösen.
    private func haltNode() {
        generation += 1
        streamTask?.cancel()
        streamTask = nil
        node.stop()
    }

    public func pause() {
        guard playing else { return }
        let p = streamPosition
        haltNode()
        playing = false
        pausedAt = p
        startOffset = p
    }

    public func stop() {
        haltNode()
        playing = false
        pausedAt = nil
        // Abspielkopf zurück an den Anfang der letzten Wiedergabe
        if engine.isRunning { engine.pause() }
    }

    /// Engine vollständig freigeben (z. B. beim Schließen des Studios).
    public func shutdown() {
        stop()
        engine.stop()
        if attached {
            engine.detach(node)
            attached = false
        }
        file = nil
        streamURL = nil
        format = nil
    }
}

/// Zähler für eingeplante Puffer (Rückmeldungen kommen auf einem Audio-Thread).
private final class PendingCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var value: Int { lock.lock(); defer { lock.unlock() }; return count }
    func increment() { lock.lock(); count += 1; lock.unlock() }
    func decrement() { lock.lock(); count -= 1; lock.unlock() }
}
