import Foundation
import AppKit
import MLCore
import MLStudio

// Audio Studio 2.8 – Mehrfach-Schnitt: beliebig viele Bereiche entfernen oder behalten, Schnittpunkte setzen und
// verschieben, Rückgängig/Wiederherstellen, Entwürfe (Abbruch und Wiederaufnahme), Vorhören des Ergebnisses.
// 2.8.1: Nach zwei neuen Schnittpunkten fragt das Studio, ob der Bereich dazwischen markiert werden soll; die
// Markierung folgt danach ihren Schnittpunkten, und Ränder von Markierungen lassen sich direkt ziehen.
// Gilt gleichermaßen für „Hinzufügen“ und das Studio (Schneiden und Bearbeiten), die dieselbe Karte nutzen.

/// Zustand des Schnitts für Rückgängig/Wiederherstellen.
struct StudioCutState: Hashable, Sendable {
    var selection: TrimRange
    var whole: Bool
    var removed: [TrimRange]
    var markers: [Double]
}

extension StudioModel {
    // MARK: - Abgeleitete Werte

    var cutState: StudioCutState {
        StudioCutState(selection: selection, whole: exportWholeFile, removed: removedRanges, markers: cutMarkers)
    }

    /// Schnitt wie exportiert: Anfang/Ende (bzw. ganze Datei) und die entfernten Bereiche darin.
    var cutList: CutList {
        let s = shownSelection
        return CutList(duration: duration, start: s.start, end: s.end, removed: removedRanges, markers: cutMarkers)
    }

    /// Gibt es entfernte Bereiche innerhalb von Anfang…Ende?
    var hasCutRemovals: Bool { cutList.hasRemovals }

    /// Länge des Ergebnisses (Anfang…Ende ohne entfernte Bereiche).
    var resultDuration: Double { cutList.resultDuration }

    /// Schnitt fürs Vorhören (nil = Original abspielen).
    var previewCuts: CutList? {
        guard previewResult else { return nil }
        let c = cutList
        return c.hasRemovals ? c : nil
    }

    var canUndoCut: Bool { cutHistory.canUndo }
    var canRedoCut: Bool { cutHistory.canRedo }

    /// Gibt es überhaupt etwas zurückzusetzen?
    var cutIsPristine: Bool { exportWholeFile && removedRanges.isEmpty && cutMarkers.isEmpty }

    /// Berührt eine Markierung einen entfernten Bereich (dann kann „Wiederherstellen“ etwas tun)?
    var marksTouchRemoved: Bool {
        marks.contains { m in removedRanges.contains { $0.end > m.start && $0.start < m.end } }
    }

    /// „Ergebnis 3:45.200 · 3 Bereiche entfernt“ (nil ohne entfernte Bereiche).
    var cutSummaryText: String? {
        let c = cutList
        guard c.hasRemovals else { return nil }
        let n = c.removed.count
        return "Ergebnis \(StudioTime.format(c.resultDuration)) · \(n == 1 ? "1 Bereich" : "\(n) Bereiche") entfernt"
    }

    // MARK: - Änderungen mit Rückgängig

    /// Änderung am Schnitt: vorher merken (Rückgängig), danach in Normalform bringen, Vorhören und Entwurf anpassen.
    func applyCutChange(_ change: () -> Void) {
        let before = cutState
        change()
        normalizeCutEdits()
        guard cutState != before else { return }
        cutHistory.record(before)
        cutsDidChange()
    }

    /// Entfernte Bereiche und Schnittpunkte geordnet halten (innerhalb von Anfang…Ende, ohne Überlappung) – so
    /// zeigen Wellenform, Schnittliste und Export immer dasselbe.
    func normalizeCutEdits() {
        let d = duration
        guard d > 0 else { return }
        let current = cutList
        if current.removed != removedRanges { removedRanges = current.removed }
        let kept = cutMarkers.filter { m in current.markers.contains { abs($0 - m) < 0.0005 } }
        if kept != cutMarkers { cutMarkers = kept }
        let cleaned = marks.compactMap { m -> TrimRange? in
            let a = min(max(0, m.start), d), b = min(max(0, m.end), d)
            return b - a >= 0.005 ? TrimRange(start: a, end: b) : nil
        }
        if cleaned != marks { marks = cleaned }
    }

    /// Nach jeder Änderung: Vorhören auf den neuen Schnitt, Entwurf speichern.
    func cutsDidChange() {
        syncPreviewCuts()
        scheduleCutDraftSave()
    }

    func syncPreviewCuts() {
        preview?.setCuts(previewCuts)
    }

    func undoCut() {
        guard let previous = cutHistory.undo(from: cutState) else { return }
        restoreCutState(previous)
    }

    func redoCut() {
        guard let next = cutHistory.redo(from: cutState) else { return }
        restoreCutState(next)
    }

    private func restoreCutState(_ s: StudioCutState) {
        forgetCutPair()
        selection = s.selection
        exportWholeFile = s.whole
        removedRanges = s.removed
        cutMarkers = s.markers
        marks = []
        cutsDidChange()
    }

    // MARK: - Markieren

    /// Bereich markieren; `additive` (⌘) fügt eine weitere Markierung hinzu.
    func mark(_ r: TrimRange, additive: Bool) {
        let a = min(max(0, min(r.start, r.end)), duration), b = min(max(0, max(r.start, r.end)), duration)
        guard b - a >= 0.005 else { if !additive { marks = [] }; return }
        let m = TrimRange(start: a, end: b)
        if additive {
            // Überlappende Markierungen zusammenfassen
            var all = marks + [m]
            all.sort { $0.start < $1.start }
            var merged: [TrimRange] = []
            for x in all {
                if let last = merged.last, x.start <= last.end { merged[merged.count - 1].end = max(last.end, x.end) } else { merged.append(x) }
            }
            marks = merged
        } else {
            marks = [m]
        }
    }

    func clearMarks() {
        if !marks.isEmpty { marks = [] }
    }

    /// Doppelklick: den Abschnitt (zwischen Kanten bzw. Schnittpunkten) oder den entfernten Bereich an `t` markieren.
    func markPiece(at t: Double, additive: Bool) {
        if let r = removedRanges.first(where: { t >= $0.start && t <= $0.end }) {
            mark(r, additive: additive)
            return
        }
        let list = cutList
        if let p = list.piece(containing: t) {
            mark(p, additive: additive)
        } else {
            // Außerhalb von Anfang…Ende: der Bereich bis zur nächsten Kante
            let s = shownSelection
            mark(t < s.start ? TrimRange(start: 0, end: s.start) : TrimRange(start: s.end, end: duration), additive: additive)
        }
    }

    // MARK: - Schneiden

    /// Markierte Bereiche entfernen (⌫). Ohne Markierung: nichts.
    func removeMarked() {
        guard !marks.isEmpty else { return }
        let ms = marks
        let before = removedRanges
        applyCutChange {
            self.removedRanges = CutList(duration: self.duration, removed: self.removedRanges + ms).removed
            self.marks = []
        }
        if removedRanges != before { announceCut(count: ms.count) }
    }

    /// Nur die Markierungen behalten: Anfang/Ende auf die äußeren Grenzen, Lücken dazwischen entfernen
    /// (bei einer einzigen Markierung das bisherige „Ausschnitt wählen“).
    func keepMarked() {
        let ms = marks.sorted { $0.start < $1.start }
        guard let first = ms.first, let last = ms.last else { return }
        applyCutChange {
            self.selection = TrimRange(start: first.start, end: last.end)
            self.exportWholeFile = first.start <= 0.0005 && last.end >= self.duration - 0.0005
            var gaps: [TrimRange] = []
            for (a, b) in zip(ms, ms.dropFirst()) where b.start - a.end >= CutList.minimumLength {
                gaps.append(TrimRange(start: a.end, end: b.start))
            }
            self.removedRanges = CutList(duration: self.duration, removed: self.removedRanges + gaps).removed
            self.marks = []
        }
    }

    /// Entfernte Teile innerhalb der Markierungen wiederherstellen.
    func restoreMarked() {
        guard !marks.isEmpty else { return }
        let ms = marks
        applyCutChange {
            var c = CutList(duration: self.duration, removed: self.removedRanges)
            for m in ms { c.restore(m) }
            self.removedRanges = c.removed
            self.marks = []
        }
    }

    /// Einen entfernten Bereich (Schnittliste) wiederherstellen.
    func restoreRemoved(at index: Int) {
        guard removedRanges.indices.contains(index) else { return }
        applyCutChange { self.removedRanges.remove(at: index) }
    }

    /// Entfernten Bereich auf neue Grenzen setzen (Ziehen eines Randes, Zeitfelder der Schnittliste).
    func setRemovedRange(at index: Int, to r: TrimRange) {
        guard removedRanges.indices.contains(index) else { return }
        applyCutChange {
            var c = CutList(duration: self.duration, removed: self.removedRanges)
            c.setRemoved(at: index, to: r)
            self.removedRanges = c.removed
        }
    }

    /// Alle entfernten Bereiche wiederherstellen (Anfang/Ende bleiben).
    func restoreAllRemoved() {
        guard !removedRanges.isEmpty else { return }
        applyCutChange { self.removedRanges = [] }
    }

    /// Gesamten Schnitt zurücksetzen: ganze Datei, keine entfernten Bereiche, keine Schnittpunkte.
    func resetCuts() {
        forgetCutPair()
        applyCutChange {
            self.selection = TrimRange(start: 0, end: self.duration)
            self.exportWholeFile = true
            self.removedRanges = []
            self.cutMarkers = []
            self.marks = []
        }
    }

    // MARK: - Schnittpunkte

    /// Schnitt am Abspielkopf setzen (B). Steht der Kopf in einem entfernten Bereich, passiert nichts.
    func addCutMarkerAtPlayhead() {
        addCutMarker(at: playback.playhead)
    }

    /// Schnitt an `t` setzen (nur innerhalb von Anfang…Ende, nicht in entfernten Bereichen, nicht doppelt).
    /// 2.8.1: Sind zwei neue Schnittpunkte gesetzt, fragt das Studio, ob der Bereich dazwischen markiert werden soll.
    func addCutMarker(at t: Double) {
        var c = cutList
        guard c.addMarker(at: t) else {
            NSSound.beep()
            return
        }
        applyCutChange { self.cutMarkers.append(t) }
        noteFreshCutMarker(t)
    }

    func removeCutMarker(near t: Double, tolerance: Double) {
        guard let i = cutMarkers.indices.min(by: { abs(cutMarkers[$0] - t) < abs(cutMarkers[$1] - t) }),
              abs(cutMarkers[i] - t) <= tolerance else { return }
        let removed = cutMarkers[i]
        applyCutChange { self.cutMarkers.remove(at: i) }
        freshCutMarkers.removeAll { abs($0 - removed) < 0.0005 }
        if let p = cutPairPrompt, abs(p.start - removed) < 0.0005 || abs(p.end - removed) < 0.0005 { cutPairPrompt = nil }
    }

    /// Schnittpunkt verschieben. Markierungen, deren Rand auf dem Schnittpunkt liegt, gehen mit – so bleiben beide
    /// Schnittpunkte eigenständige, verschiebbare Grenzen der Auswahl.
    func moveCutMarker(from old: Double, to new: Double) {
        guard let i = cutMarkers.indices.min(by: { abs(cutMarkers[$0] - old) < abs(cutMarkers[$1] - old) }) else { return }
        let from = cutMarkers[i]
        let to = min(max(0, new), duration)
        applyCutChange { self.cutMarkers[i] = to }
        guard cutMarkers.contains(where: { abs($0 - to) < 0.0005 }) else {
            // Schnittpunkt ist weggefallen (auf eine Kante oder in einen entfernten Bereich gezogen)
            freshCutMarkers.removeAll { abs($0 - from) < 0.0005 }
            return
        }
        marks = Self.movingEdges(of: marks, from: from, to: to)
        normalizeCutEdits()
        freshCutMarkers = freshCutMarkers.map { abs($0 - from) < 0.0005 ? to : $0 }
        if let p = cutPairPrompt {
            cutPairPrompt = Self.movingEdges(of: [p], from: from, to: to).first
        }
    }

    /// Ränder, die auf `from` liegen, nach `to` verschieben (Bereiche bleiben geordnet).
    nonisolated static func movingEdges(of ranges: [TrimRange], from: Double, to: Double) -> [TrimRange] {
        ranges.map { r in
            let a = abs(r.start - from) < 0.0005 ? to : r.start
            let b = abs(r.end - from) < 0.0005 ? to : r.end
            return TrimRange(start: min(a, b), end: max(a, b))
        }
    }

    /// Liegen beide Ränder einer Markierung auf Schnittpunkten (Auswahl aus der Abfrage)?
    func isMarkBetweenCutMarkers(_ m: TrimRange) -> Bool {
        cutMarkers.contains { abs($0 - m.start) < 0.0005 } && cutMarkers.contains { abs($0 - m.end) < 0.0005 }
    }

    /// Markierung `index` auf neue Grenzen setzen (Ziehen eines Randes); zu kurz = Markierung aufheben.
    func setMark(at index: Int, to r: TrimRange) {
        guard marks.indices.contains(index) else { return }
        let a = min(max(0, min(r.start, r.end)), duration), b = min(max(0, max(r.start, r.end)), duration)
        var all = marks
        if b - a >= 0.005 { all[index] = TrimRange(start: a, end: b) } else { all.remove(at: index) }
        all.sort { $0.start < $1.start }
        var merged: [TrimRange] = []
        for x in all {
            if let last = merged.last, x.start <= last.end { merged[merged.count - 1].end = max(last.end, x.end) } else { merged.append(x) }
        }
        marks = merged
    }

    // MARK: - Auswahl zwischen zwei Schnittpunkten (2.8.1)

    /// Ein neuer Schnittpunkt: hat er einen Partner, erscheint die Abfrage (nur bei wirklich neu gesetzten Punkten,
    /// nie beim Verschieben).
    private func noteFreshCutMarker(_ t: Double) {
        guard cutMarkers.contains(where: { abs($0 - t) < 0.0005 }) else { return }
        // Offene Abfrage: ein weiterer Schnittpunkt beantwortet sie mit „Nein“ und beginnt ein neues Paar
        if cutPairPrompt != nil {
            cutPairPrompt = nil
            freshCutMarkers = []
        }
        freshCutMarkers = freshCutMarkers.filter { f in cutMarkers.contains { abs($0 - f) < 0.0005 } && abs(f - t) >= 0.0005 }
        freshCutMarkers.append(t)
        if freshCutMarkers.count >= 2 {
            let a = freshCutMarkers[freshCutMarkers.count - 2], b = freshCutMarkers[freshCutMarkers.count - 1]
            freshCutMarkers = []
            cutPairPrompt = TrimRange(start: min(a, b), end: max(a, b))
        }
    }

    /// Antwort auf die Abfrage. „Ja“ markiert genau den Bereich zwischen den beiden Schnittpunkten (weitere
    /// Auswahlen aus früheren Abfragen bleiben, damit sich mehrere Bereiche in einem Schritt entfernen lassen);
    /// „Nein“ lässt Schnittpunkte und Auswahl unverändert.
    func answerCutPairPrompt(select: Bool) {
        guard let r = cutPairPrompt else { return }
        cutPairPrompt = nil
        guard select else { return }
        let keep = marks.filter { isMarkBetweenCutMarkers($0) && ($0.end <= r.start || $0.start >= r.end) }
        marks = keep
        mark(r, additive: true)
    }

    /// Offene Abfrage und wartende Schnittpunkte vergessen (Rückgängig, Zurücksetzen, neue Quelle).
    func forgetCutPair() {
        freshCutMarkers = []
        if cutPairPrompt != nil { cutPairPrompt = nil }
    }

    // MARK: - Navigation

    /// Abspielkopf um `seconds` verschieben (←/→; ⇧ 10 s, ⌥ 10 ms).
    func nudgePlayhead(by seconds: Double) {
        seek(to: playback.playhead + seconds)
        revealPlayhead()
    }

    func jumpToNextBoundary() {
        if let t = cutList.nextBoundary(after: playback.playhead) { seek(to: t); revealPlayhead() }
    }

    func jumpToPreviousBoundary() {
        if let t = cutList.previousBoundary(before: playback.playhead) { seek(to: t); revealPlayhead() }
    }

    /// Beim Zoomen den Abspielkopf sichtbar halten.
    func revealPlayhead() {
        guard zoom > 1.0001 else { return }
        let t = playback.playhead, r = visibleRange, span = visibleSpan
        if t < r.lowerBound || t > r.upperBound { visibleStart = clampedStart(t - span * 0.3, span: span) }
    }

    /// Auf die nächste Kante, einen Schnittpunkt oder den Abspielkopf einrasten (innerhalb `tolerance` Sekunden).
    func snapCutTime(_ t: Double, tolerance: Double, excluding: Double? = nil) -> Double {
        var candidates = cutList.boundaries + [playback.playhead, 0, duration]
        candidates += removedRanges.flatMap { [$0.start, $0.end] }
        candidates += marks.flatMap { [$0.start, $0.end] }
        var best = t, dist = tolerance
        for c in candidates {
            if let ex = excluding, abs(c - ex) < 1e-9 { continue }
            let d = abs(c - t)
            if d < dist { dist = d; best = c }
        }
        return best
    }

    /// Kurze Bestätigung mit „Rückgängig“.
    private func announceCut(count: Int) {
        let text = count == 1 ? "Bereich entfernt" : "\(count) Bereiche entfernt"
        lib?.studioToast("\(text) – Ergebnis \(StudioTime.format(resultDuration, millis: false))", action: "Rückgängig", isError: false) { [weak self] in
            self?.undoCut()
        }
    }

    // MARK: - Neue Quelle

    /// Schnitt der vorigen Quelle verwerfen (beim Laden einer neuen Quelle).
    func resetCutEditing() {
        forgetCutPair()
        cutDraftTask?.cancel()
        cutDraftTask = nil
        removedRanges = []
        cutMarkers = []
        marks = []
        cutHistory.clear()
        preview?.setCuts(nil)
    }

    // MARK: - Entwürfe (Abbruch und Wiederaufnahme)

    var cutDraftStore: CutDraftStore {
        CutDraftStore(directory: supportDirectory.appendingPathComponent("Schnitte", isDirectory: true))
    }

    /// Schlüssel und Fingerabdruck der aktuellen Quelle (Größe und Änderungsdatum der lokalen Datei; Internet-Quellen
    /// nur über die Adresse – die zwischengespeicherte Tonspur kann neu geladen werden – und die Länge).
    private var draftIdentity: (key: String, size: Int64?, modified: Double?)? {
        guard let source else { return nil }
        let key = Self.historyKey(source)
        guard source.kind == .localFile, let file = source.localFile ?? source.url as URL?,
              let attrs = try? FileManager.default.attributesOfItem(atPath: file.path) else { return (key, nil, nil) }
        let size = (attrs[.size] as? NSNumber)?.int64Value
        let mod = (attrs[.modificationDate] as? Date)?.timeIntervalSince1970
        return (key, size, mod)
    }

    /// Entwurf nach kurzer Pause speichern (ohne Schnitt: vorhandenen Entwurf löschen).
    func scheduleCutDraftSave() {
        guard !demo, source != nil, duration > 0 else { return }
        cutDraftTask?.cancel()
        cutDraftTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 600_000_000)
            guard let self, !Task.isCancelled, let id = self.draftIdentity else { return }
            let draft = CutDraft(key: id.key, fileSize: id.size, modified: id.modified, cuts: self.cutList,
                                 fadeIn: self.fadeIn, fadeOut: self.fadeOut)
            let store = self.cutDraftStore
            Self.ioQueue.async { try? store.save(draft) }
        }
    }

    /// Beim Öffnen einer Quelle: gespeicherten Schnitt fortsetzen (mit „Verwerfen“ in der Meldung).
    func restoreCutDraftIfAvailable() {
        guard !demo, let id = draftIdentity else { return }
        let store = cutDraftStore
        guard let draft = store.load(key: id.key, fileSize: id.size, modified: id.modified) else { return }
        let cuts = draft.cuts
        guard !cuts.isPristine || draft.fadeIn > 0 || draft.fadeOut > 0 else { return }
        let d = duration > 0 ? duration : cuts.duration
        // Entwurf passt nicht zur Länge (andere Fassung derselben Adresse): nicht anwenden
        if d > 0, abs(cuts.duration - d) > max(1.0, d * 0.01) { return }
        let whole = cuts.outerTrim == nil
        selection = whole ? TrimRange(start: 0, end: d) : TrimRange(start: cuts.start, end: cuts.end)
        exportWholeFile = whole
        removedRanges = cuts.removed
        cutMarkers = cuts.markers
        fadeIn = draft.fadeIn
        fadeOut = draft.fadeOut
        marks = []
        forgetCutPair()
        cutHistory.clear()
        syncPreviewCuts()
        let detail = cuts.hasRemovals ? " (\(cuts.removed.count == 1 ? "1 Bereich" : "\(cuts.removed.count) Bereiche") entfernt)" : ""
        lib?.studioToast("Letzter Schnitt fortgesetzt\(detail)", action: "Verwerfen", isError: false) { [weak self] in
            self?.discardCutDraft()
        }
    }

    /// Entwurf verwerfen: Schnitt zurücksetzen und gespeicherten Entwurf löschen.
    func discardCutDraft() {
        forgetCutPair()
        cutDraftTask?.cancel()
        selection = TrimRange(start: 0, end: duration)
        exportWholeFile = true
        removedRanges = []
        cutMarkers = []
        marks = []
        fadeIn = 0
        fadeOut = 0
        cutHistory.clear()
        syncPreviewCuts()
        if let id = draftIdentity {
            let store = cutDraftStore
            Self.ioQueue.async { store.remove(key: id.key) }
        }
    }

    /// Nach erfolgreichem Export: Entwurf dieser Quelle ist erledigt.
    nonisolated static func finishCutDraft(for source: SourceInfo, supportDirectory: URL) {
        let store = CutDraftStore(directory: supportDirectory.appendingPathComponent("Schnitte", isDirectory: true))
        let key = historyKey(source)
        ioQueue.async {
            store.remove(key: key)
            store.prune()
        }
    }
}
