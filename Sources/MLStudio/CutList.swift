import Foundation

/// Schnitt eines Titels (2.8): Anfang und Ende wie bisher („Ausschnitt“) plus beliebig viele entfernte Bereiche
/// und Schnittpunkte. Alle Zeiten in Sekunden der Quelle. Das Ergebnis sind die behaltenen Abschnitte
/// (`keptSegments`) direkt hintereinander – ohne Lücke, an den Schnittstellen kurz überblendet (`JoinPlan`).
///
/// Jede Änderung hält die Liste in Normalform: Zeiten innerhalb der Dauer, entfernte Bereiche sortiert, ohne
/// Überlappung und nur innerhalb von Anfang…Ende, Schnittpunkte nur in behaltenen Abschnitten.
public struct CutList: Codable, Hashable, Sendable {
    /// Dauer der Quelle.
    public private(set) var duration: Double
    /// Anfang des behaltenen Bereichs.
    public private(set) var start: Double
    /// Ende des behaltenen Bereichs.
    public private(set) var end: Double
    /// Entfernte Bereiche innerhalb von Anfang…Ende (sortiert, ohne Überlappung, mindestens 1 ms lang).
    public private(set) var removed: [TrimRange]
    /// Schnittpunkte ohne Entfernen: teilen einen behaltenen Abschnitt (zum Auswählen per Doppelklick).
    public private(set) var markers: [Double]

    /// Kürzeste Länge eines entfernten oder behaltenen Stücks; Lücken darunter werden zusammengefasst.
    public static let minimumLength = 0.001

    public init(duration: Double, start: Double = 0, end: Double? = nil, removed: [TrimRange] = [], markers: [Double] = []) {
        self.duration = max(0, duration.isFinite ? duration : 0)
        self.start = start
        self.end = end ?? self.duration
        self.removed = removed
        self.markers = markers
        normalize()
    }

    private enum CodingKeys: String, CodingKey { case duration, start, end, removed, markers }

    /// Tolerant lesen (Entwürfe, Verlauf): fehlende Felder bekommen Standardwerte, danach Normalform.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = (try? c.decodeIfPresent(Double.self, forKey: .duration)) ?? nil
        self.init(duration: d ?? 0,
                  start: ((try? c.decodeIfPresent(Double.self, forKey: .start)) ?? nil) ?? 0,
                  end: (try? c.decodeIfPresent(Double.self, forKey: .end)) ?? nil,
                  removed: ((try? c.decodeIfPresent([TrimRange].self, forKey: .removed)) ?? nil) ?? [],
                  markers: ((try? c.decodeIfPresent([Double].self, forKey: .markers)) ?? nil) ?? [])
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(duration, forKey: .duration)
        try c.encode(start, forKey: .start)
        try c.encode(end, forKey: .end)
        try c.encode(removed, forKey: .removed)
        try c.encode(markers, forKey: .markers)
    }

    // MARK: - Abgeleitete Werte

    /// Behaltene Abschnitte in Reihenfolge (Anfang…Ende ohne die entfernten Bereiche).
    public var keptSegments: [TrimRange] {
        var out: [TrimRange] = []
        var cursor = start
        for r in removed {
            if r.start - cursor >= Self.minimumLength { out.append(TrimRange(start: cursor, end: r.start)) }
            cursor = max(cursor, r.end)
        }
        if end - cursor >= Self.minimumLength { out.append(TrimRange(start: cursor, end: end)) }
        return out
    }

    /// Länge des Ergebnisses.
    public var resultDuration: Double { keptSegments.reduce(0) { $0 + $1.length } }

    /// Gibt es entfernte Bereiche (nicht nur Anfang/Ende)?
    public var hasRemovals: Bool { !removed.isEmpty }

    /// Summe der entfernten Bereiche (ohne Anfang/Ende).
    public var removedDuration: Double { removed.reduce(0) { $0 + $1.length } }

    /// Ganze Datei ohne jeden Schnitt.
    public var isWholeFile: Bool { start <= 0.0005 && end >= duration - 0.0005 && removed.isEmpty }

    /// Anfang/Ende als Ausschnitt (nil = ganze Datei).
    public var outerTrim: TrimRange? {
        if start <= 0.0005 && end >= duration - 0.0005 { return nil }
        return TrimRange(start: start, end: end)
    }

    /// Weder Schnitt noch Schnittpunkte – nichts zu speichern.
    public var isPristine: Bool { isWholeFile && markers.isEmpty }

    /// Alle Kanten (Anfang, Ende, Ränder entfernter Bereiche, Schnittpunkte), sortiert und ohne Doppel.
    public var boundaries: [Double] {
        var all = [start, end] + markers
        for r in removed { all.append(r.start); all.append(r.end) }
        all.sort()
        var out: [Double] = []
        for t in all where out.last.map({ t - $0 >= Self.minimumLength }) ?? true { out.append(t) }
        return out
    }

    /// Behaltene Abschnitte, zusätzlich an den Schnittpunkten geteilt (Auswahl per Doppelklick).
    public var pieces: [TrimRange] {
        var out: [TrimRange] = []
        for seg in keptSegments {
            var cursor = seg.start
            for m in markers where m > seg.start && m < seg.end {
                out.append(TrimRange(start: cursor, end: m))
                cursor = m
            }
            out.append(TrimRange(start: cursor, end: seg.end))
        }
        return out
    }

    /// Index des entfernten Bereichs, der `t` enthält (Ränder eingeschlossen).
    public func removedIndex(containing t: Double) -> Int? {
        removed.firstIndex { t >= $0.start && t <= $0.end }
    }

    /// Liegt `t` in einem entfernten Bereich oder außerhalb von Anfang…Ende?
    public func isRemoved(_ t: Double) -> Bool {
        if t < start || t > end { return true }
        return removed.contains { t > $0.start && t < $0.end }
    }

    /// Abschnitt (behalten, an Schnittpunkten geteilt), der `t` enthält.
    public func piece(containing t: Double) -> TrimRange? {
        pieces.first { t >= $0.start && t <= $0.end }
    }

    /// Nächste Kante nach `t` (nil = keine).
    public func nextBoundary(after t: Double) -> Double? {
        boundaries.first { $0 > t + Self.minimumLength / 2 }
    }

    /// Vorige Kante vor `t` (nil = keine).
    public func previousBoundary(before t: Double) -> Double? {
        boundaries.last { $0 < t - Self.minimumLength / 2 }
    }

    // MARK: - Zeitumrechnung Quelle ↔ Ergebnis

    /// Position im Ergebnis für eine Zeit der Quelle. Zeiten in entfernten Bereichen landen an der Schnittstelle.
    public func resultTime(forSource t: Double) -> Double {
        var acc = 0.0
        for seg in keptSegments {
            if t < seg.start { return acc }
            if t <= seg.end { return acc + (t - seg.start) }
            acc += seg.length
        }
        return acc
    }

    /// Zeit der Quelle für eine Position im Ergebnis. Genau auf einer Schnittstelle: Anfang des folgenden Abschnitts.
    public func sourceTime(forResult r: Double) -> Double {
        let segs = keptSegments
        guard let last = segs.last else { return start }
        var acc = 0.0
        let target = max(0, r)
        for seg in segs {
            if target < acc + seg.length { return seg.start + (target - acc) }
            acc += seg.length
        }
        return last.end
    }

    /// Nächste behaltene Zeit ab `t` (für Wiedergabe ab dem Abspielkopf; nil = nichts mehr übrig).
    public func nextKeptTime(from t: Double) -> Double? {
        for seg in keptSegments {
            if t < seg.end - Self.minimumLength { return max(t, seg.start) }
        }
        return nil
    }

    // MARK: - Änderungen

    /// Anfang und Ende setzen (wie bisher: Ausschnitt).
    public mutating func setBounds(start s: Double, end e: Double) {
        start = min(s, e)
        end = max(s, e)
        normalize()
    }

    /// Ganze Datei als Anfang/Ende (entfernte Bereiche bleiben).
    public mutating func setWholeFile() {
        start = 0
        end = duration
        normalize()
    }

    /// Bereich entfernen (Teile außerhalb von Anfang…Ende haben keine Wirkung).
    public mutating func remove(_ r: TrimRange) {
        removeAll([r])
    }

    /// Mehrere Bereiche auf einmal entfernen.
    public mutating func removeAll(_ ranges: [TrimRange]) {
        for r in ranges { removed.append(TrimRange(start: min(r.start, r.end), end: max(r.start, r.end))) }
        normalize()
    }

    /// Entfernten Bereich (ganz oder teilweise) wiederherstellen.
    public mutating func restore(_ r: TrimRange) {
        let a = min(r.start, r.end), b = max(r.start, r.end)
        var out: [TrimRange] = []
        for x in removed {
            if x.end <= a || x.start >= b { out.append(x); continue }
            if x.start < a { out.append(TrimRange(start: x.start, end: a)) }
            if x.end > b { out.append(TrimRange(start: b, end: x.end)) }
        }
        removed = out
        normalize()
    }

    /// Alle entfernten Bereiche wiederherstellen (Anfang/Ende bleiben).
    public mutating func restoreAll() {
        removed = []
        normalize()
    }

    /// Nur diesen Bereich behalten: Anfang/Ende auf den Bereich setzen (bisheriges „Ausschnitt wählen“).
    public mutating func keepOnly(_ r: TrimRange) {
        setBounds(start: r.start, end: r.end)
    }

    /// Entfernten Bereich `index` auf neue Grenzen setzen (Ziehen eines Randes); verschmilzt ggf. mit Nachbarn.
    public mutating func setRemoved(at index: Int, to r: TrimRange) {
        guard removed.indices.contains(index) else { return }
        removed[index] = TrimRange(start: min(r.start, r.end), end: max(r.start, r.end))
        normalize()
    }

    /// Schnittpunkt setzen (nur in einem behaltenen Abschnitt, nicht direkt auf einer Kante).
    @discardableResult
    public mutating func addMarker(at t: Double) -> Bool {
        let before = markers
        markers.append(t)
        normalize()
        return markers != before
    }

    /// Schnittpunkt in der Nähe von `t` entfernen.
    @discardableResult
    public mutating func removeMarker(near t: Double, tolerance: Double) -> Bool {
        guard let i = markers.indices.min(by: { abs(markers[$0] - t) < abs(markers[$1] - t) }),
              abs(markers[i] - t) <= tolerance else { return false }
        markers.remove(at: i)
        return true
    }

    /// Schnittpunkt verschieben.
    public mutating func moveMarker(from old: Double, to new: Double) {
        guard let i = markers.indices.min(by: { abs(markers[$0] - old) < abs(markers[$1] - old) }) else { return }
        markers[i] = new
        normalize()
    }

    /// Alles zurücksetzen: ganze Datei, keine Schnitte, keine Schnittpunkte.
    public mutating func reset() {
        start = 0
        end = duration
        removed = []
        markers = []
    }

    /// Neue Dauer (z. B. genau gemessen, sobald die Wellenform fertig ist). Lag das Ende auf dem alten
    /// Dateiende, wandert es mit.
    public mutating func setDuration(_ d: Double) {
        let wasAtEnd = end >= duration - 0.0005
        duration = max(0, d.isFinite ? d : 0)
        if wasAtEnd { end = duration }
        normalize()
    }

    // MARK: - Normalform

    private mutating func normalize() {
        let d = duration
        func clamp(_ t: Double) -> Double { min(max(t.isFinite ? t : 0, 0), d) }
        start = clamp(start)
        end = clamp(end)
        if end < start { swap(&start, &end) }
        // Entfernte Bereiche: auf Anfang…Ende begrenzen, sortieren, zusammenfassen
        var rs = removed.compactMap { r -> TrimRange? in
            let a = max(clamp(min(r.start, r.end)), start)
            let b = min(clamp(max(r.start, r.end)), end)
            return b - a >= Self.minimumLength ? TrimRange(start: a, end: b) : nil
        }
        rs.sort { $0.start < $1.start }
        var merged: [TrimRange] = []
        for r in rs {
            if let last = merged.last, r.start - last.end < Self.minimumLength {
                merged[merged.count - 1].end = max(last.end, r.end)
            } else {
                merged.append(r)
            }
        }
        // Winzige behaltene Reste direkt an Anfang/Ende mit dem entfernten Bereich zusammenfassen
        if var first = merged.first, first.start - start < Self.minimumLength, first.start != start {
            first.start = start
            merged[0] = first
        }
        if var last = merged.last, end - last.end < Self.minimumLength, last.end != end {
            last.end = end
            merged[merged.count - 1] = last
        }
        removed = merged
        // Schnittpunkte: nur in behaltenen Abschnitten, nicht auf Kanten, ohne Doppel
        let edges = [start, end] + merged.flatMap { [$0.start, $0.end] }
        var ms = markers.map(clamp).filter { m in
            m > start && m < end &&
                !merged.contains { m >= $0.start - Self.minimumLength && m <= $0.end + Self.minimumLength } &&
                !edges.contains { abs($0 - m) < Self.minimumLength }
        }
        ms.sort()
        var unique: [Double] = []
        for m in ms where unique.last.map({ m - $0 >= Self.minimumLength }) ?? true { unique.append(m) }
        markers = unique
    }
}

/// Rückgängig/Wiederherstellen für den Schnitt (Zustände vor bzw. nach jeder Änderung).
public typealias CutHistory = EditHistory<CutList>

/// Rückgängig/Wiederherstellen über ganze Zustände (vor bzw. nach jeder Änderung), begrenzt auf `limit` Schritte.
public struct EditHistory<State: Hashable & Sendable>: Sendable {
    public private(set) var undoStack: [State] = []
    public private(set) var redoStack: [State] = []
    public let limit: Int

    public init(limit: Int = 200) {
        self.limit = max(1, limit)
    }

    public var canUndo: Bool { !undoStack.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }

    /// Vor einer Änderung aufrufen: merkt den bisherigen Zustand und verwirft „Wiederherstellen“.
    public mutating func record(_ previous: State) {
        if undoStack.last == previous { redoStack.removeAll(); return }
        undoStack.append(previous)
        if undoStack.count > limit { undoStack.removeFirst(undoStack.count - limit) }
        redoStack.removeAll()
    }

    /// Letzte Änderung zurücknehmen: liefert den vorigen Zustand (nil = nichts zurückzunehmen).
    public mutating func undo(from current: State) -> State? {
        guard let previous = undoStack.popLast() else { return nil }
        redoStack.append(current)
        return previous
    }

    /// Zurückgenommene Änderung wiederherstellen.
    public mutating func redo(from current: State) -> State? {
        guard let next = redoStack.popLast() else { return nil }
        undoStack.append(current)
        if undoStack.count > limit { undoStack.removeFirst(undoStack.count - limit) }
        return next
    }

    public mutating func clear() {
        undoStack.removeAll()
        redoStack.removeAll()
    }
}
