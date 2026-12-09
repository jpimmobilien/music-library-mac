import Foundation

/// Die Warteschlange des Players (neu gegenüber Android; dort übernahm Media3 diese Aufgabe).
///
/// Verhalten wie in der Android-App (Media3 + `StartFirstShuffleOrder`):
/// - **Listenreihenfolge** (`items`) = Reihenfolge der Quelle; **Abspielfolge** (`playOrder`) = bei Zufall
///   die gemischte Reihenfolge, sonst die Liste. Jeder Eintrag hat eine eigene, stabile Kennung – derselbe
///   Titel darf mehrfach vorkommen.
/// - **Zufall einschalten:** der laufende Titel bleibt der laufende und steht vorn, alle übrigen folgen
///   genau einmal gemischt. **Ausschalten:** Listenreihenfolge, der laufende Titel bleibt.
/// - **Nächster** (`skipToNext`): nächster Eintrag der Abspielfolge; mit „Quelle wiederholen“ nach dem
///   letzten wieder der erste. „Titel wiederholen“ gilt beim Blättern wie „aus“ (wie Media3).
/// - **Vorheriger** (`previous`): bis einschließlich 3 s Position zum vorherigen Eintrag (falls vorhanden),
///   sonst an den Anfang des Titels (`PreviousRule`).
/// - **Titelende** (`advanceAfterCompletion`): „Titel wiederholen“ → derselbe Titel noch einmal; sonst der
///   nächste; am Ende mit „Quelle wiederholen“ von vorn, sonst `endOfQueue` (der letzte Eintrag bleibt der
///   laufende; „Abspielen“ beginnt dann mit `rewindToStart()` am Anfang der Abspielfolge).
/// - **Als Nächstes spielen:** direkt hinter dem laufenden Eintrag (auch im Zufallsmodus); mehrfaches
///   „Als Nächstes“ stellt den zuletzt gewählten Titel nach vorn (wie Apple Musik und Media3).
/// - **Zur Warteschlange hinzufügen:** ans Ende der Abspielfolge (auch im Zufallsmodus).
/// - **Laufenden Eintrag entfernen:** der nächste verbleibende Eintrag der bisherigen Abspielfolge wird
///   der laufende (mit „Quelle wiederholen“ ringsum). Gibt es keinen, wird der erste Eintrag der
///   Abspielfolge der laufende und die Wiedergabe soll anhalten.
///
/// **Ausschluss von der Zufallswiedergabe (2.7):** `shuffleExcluded` enthält Titel, die bei Zufall nicht
/// ausgewählt werden. Sie bleiben Teil der Warteschlange (ohne Zufall spielen sie wie gewohnt), stehen in der
/// Zufallsreihenfolge aber hinter `shufflePlayableCount` – die Abspielfolge endet davor. Bereits gespielte
/// Einträge und der laufende bleiben unberührt (kein Abbruch). Von Hand gewählte Einträge (angeklickter
/// Starttitel, „Als Nächstes“, „Zur Warteschlange“, Klick in der Warteschlange) stehen in `pinnedItemIDs` und
/// spielen immer. Ändern sich die Ausschlüsse, ordnet `reapplyShuffleExclusions` nur die noch kommende Folge neu.
public struct PlayQueue: Hashable, Sendable {

    public struct Item: Hashable, Codable, Sendable, Identifiable {
        /// Kennung des Eintrags (eindeutig in dieser Warteschlange, bleibt bei Umsortieren erhalten).
        public let id: Int64
        public let trackUid: Int64

        public init(id: Int64, trackUid: Int64) {
            self.id = id
            self.trackUid = trackUid
        }
    }

    /// Ergebnis von „Vorheriger“.
    public enum PreviousResult: Hashable, Sendable {
        /// Warteschlange leer.
        case none
        /// An den Anfang des laufenden Titels springen.
        case restartCurrent
        /// Zum vorherigen Eintrag gewechselt (`current` ist jetzt der vorherige).
        case movedToPrevious
    }

    /// Ergebnis am Ende eines Titels.
    public enum AdvanceResult: Hashable, Sendable {
        case none
        /// „Titel wiederholen“: derselbe Eintrag noch einmal von vorn.
        case repeatCurrent
        /// Nächster Eintrag ist jetzt der laufende; `wrapped` = nach dem Ende wieder von vorn.
        case advanced(wrapped: Bool)
        /// Ende der Abspielfolge ohne Wiederholung: anhalten (laufender Eintrag bleibt der letzte).
        case endOfQueue
    }

    /// Auswirkung einer Änderung auf den laufenden Eintrag.
    public enum CurrentChange: Hashable, Sendable {
        case unchanged
        /// Der laufende Eintrag wurde entfernt; ein anderer ist jetzt der laufende.
        /// `continuePlayback == false`: Ende erreicht (anhalten).
        case changed(continuePlayback: Bool)
        /// Die Warteschlange ist jetzt leer.
        case emptied
    }

    public private(set) var items: [Item] = []
    /// Listenposition des laufenden Eintrags (`nil` = leer).
    public private(set) var currentIndex: Int?
    public private(set) var shuffleEnabled = false
    /// Zufallsreihenfolge (nur bei eingeschaltetem Zufall gepflegt, sonst leer).
    public private(set) var shuffleOrder = StartFirstShuffleOrder.empty
    /// v2.1: Album je Listenposition, wenn die Warteschlange aus Alben gebildet wurde („Zufall nach Alben“).
    /// Bei Änderungen der Warteschlange von Hand (Hinzufügen, Entfernen, Verschieben) entfällt die Zuordnung;
    /// die bestehende Reihenfolge bleibt dabei erhalten.
    public private(set) var albumGroups: [Int]?
    /// Zufall nach Alben aktiv.
    public var isAlbumShuffle: Bool { shuffleEnabled && albumGroups != nil }
    public var repeatMode: RepeatSetting = .off
    /// Woher die Warteschlange stammt (Anzeige).
    public var source: PlaybackSource?
    private var nextItemID: Int64 = 1

    /// 2.7: Titel (`uid`), die die Zufallswiedergabe nicht auswählt. Wird nicht gespeichert – der Player setzt
    /// die aktuellen Ausschlüsse nach dem Start und bei jeder Änderung (`reapplyShuffleExclusions`).
    public private(set) var shuffleExcluded: Set<Int64> = []
    /// 2.7: Bei Zufall die Anzahl der Einträge am Anfang von `shuffleOrder`, die die Abspielfolge bilden; dahinter
    /// liegen die ausgeschlossenen Einträge, die in diesem Durchgang nicht gespielt werden.
    public private(set) var shufflePlayableCount = 0
    /// 2.7: Von Hand gewählte Einträge – spielen auch bei Zufall, wenn ihr Titel ausgeschlossen ist.
    public private(set) var pinnedItemIDs: Set<Int64> = []

    public init() {}

    // MARK: - Abfragen

    public var isEmpty: Bool { items.isEmpty }
    public var count: Int { items.count }

    public var current: Item? { currentIndex.map { items[$0] } }
    public var currentTrackUid: Int64? { current?.trackUid }

    /// Listenpositionen in Abspielreihenfolge (bei Zufall ohne die ausgeschlossenen Einträge am Ende).
    public var playOrder: [Int] {
        guard shuffleEnabled else { return Array(items.indices) }
        let order = shuffleOrder.order
        let n = min(max(shufflePlayableCount, 0), order.count)
        return n == order.count ? order : Array(order[0..<n])
    }

    /// 2.7: Ist der Titel bei Zufall wählbar (nicht ausgeschlossen oder von Hand gewählt)?
    public func isShuffleEligible(listIndex i: Int) -> Bool {
        guard items.indices.contains(i) else { return false }
        return pinnedItemIDs.contains(items[i].id) || !shuffleExcluded.contains(items[i].trackUid)
    }

    /// 2.7: Einträge, die die Zufallswiedergabe in diesem Durchgang wegen eines Ausschlusses überspringt.
    public var shuffleSkippedCount: Int { shuffleEnabled ? max(0, items.count - playOrder.count) : 0 }

    /// Einträge in Abspielreihenfolge.
    public var itemsInPlayOrder: [Item] { playOrder.map { items[$0] } }

    /// Stelle des laufenden Eintrags in der Abspielfolge.
    public var currentPlayPosition: Int? { currentIndex.flatMap(playPosition(ofListIndex:)) }

    public func playPosition(ofListIndex index: Int) -> Int? {
        guard items.indices.contains(index) else { return nil }
        guard shuffleEnabled else { return index }
        guard let p = shuffleOrder.playPosition(of: index), p < min(shufflePlayableCount, shuffleOrder.length) else { return nil }
        return p
    }

    public func listIndex(ofItemID id: Int64) -> Int? { items.firstIndex { $0.id == id } }

    /// „Als Nächstes“: Einträge nach dem laufenden in Abspielreihenfolge (ohne Wiederholung ringsum).
    public var upNext: [Item] {
        guard let p = currentPlayPosition else { return [] }
        return playOrder[(p + 1)...].map { items[$0] }
    }

    /// Bereits gespielte Einträge vor dem laufenden in Abspielreihenfolge.
    public var history: [Item] {
        guard let p = currentPlayPosition else { return [] }
        return playOrder[..<p].map { items[$0] }
    }

    /// Wie `PlaybackController.upcoming` der Android-App: laufender Eintrag, dann die folgenden in
    /// Abspielreihenfolge; mit „Quelle wiederholen“ einmal ringsum (nicht endlos).
    public func upcoming(limit: Int = 500) -> [Item] {
        guard let p = currentPlayPosition else { return [] }
        let order = playOrder
        var result: [Item] = []
        let total = repeatMode == .all ? order.count : order.count - p
        var k = 0
        while k < total && result.count < limit {
            result.append(items[order[(p + k) % order.count]])
            k += 1
        }
        return result
    }

    /// Wiederholungsmodus fürs Blättern: „Titel wiederholen“ zählt wie „aus“ (wie Media3).
    private var navigationRepeat: RepeatSetting { repeatMode == .one ? .off : repeatMode }

    /// Länge der Abspielfolge (ohne eine Kopie von `playOrder` anzulegen – wird oft abgefragt).
    private var playCount: Int { shuffleEnabled ? min(max(shufflePlayableCount, 0), shuffleOrder.length) : items.count }

    /// Listenposition an Stelle `k` der Abspielfolge (`k < playCount`).
    private func listIndex(atPlayPosition k: Int) -> Int { shuffleEnabled ? shuffleOrder.order[k] : k }

    private func nextListIndex(after index: Int, repeat mode: RepeatSetting) -> Int? {
        guard let p = playPosition(ofListIndex: index) else { return nil }
        let n = playCount
        if p + 1 < n { return listIndex(atPlayPosition: p + 1) }
        return mode == .all && n > 0 ? listIndex(atPlayPosition: 0) : nil
    }

    private func previousListIndex(before index: Int, repeat mode: RepeatSetting) -> Int? {
        guard let p = playPosition(ofListIndex: index) else { return nil }
        let n = playCount
        if p - 1 >= 0 { return listIndex(atPlayPosition: p - 1) }
        return mode == .all && n > 0 ? listIndex(atPlayPosition: n - 1) : nil
    }

    public var hasNext: Bool { currentIndex.flatMap { nextListIndex(after: $0, repeat: navigationRepeat) } != nil }
    public var hasPrevious: Bool { currentIndex.flatMap { previousListIndex(before: $0, repeat: navigationRepeat) } != nil }

    // MARK: - Neue Warteschlange

    /// Ersetzt die Warteschlange. `startIndex` = Listenposition des ersten Titels; `nil` = Anfang der
    /// (ggf. gemischten) Abspielfolge. Bei Zufall steht der Starttitel vorn in der Zufallsreihenfolge.
    public mutating func replace<R: RandomNumberGenerator>(
        with trackUids: [Int64], startIndex: Int?, shuffle: ShuffleStart, source: PlaybackSource? = nil, using random: inout R
    ) {
        self.source = source
        albumGroups = nil
        switch shuffle {
        case .on: shuffleEnabled = true
        case .off: shuffleEnabled = false
        case .keep: break
        }
        items = makeItems(trackUids)
        pinnedItemIDs = []
        shufflePlayableCount = items.count
        guard !items.isEmpty else {
            currentIndex = nil
            shuffleOrder = .empty
            return
        }
        let start = startIndex.map { min(max($0, 0), items.count - 1) }
        if shuffleEnabled {
            shuffleOrder = StartFirstShuffleOrder(length: items.count, first: start, using: &random)
            if let start {
                // angeklickter Titel: spielt auch, wenn er von der Zufallswiedergabe ausgeschlossen ist
                pinnedItemIDs = [items[start].id]
                currentIndex = start
                partitionShuffle(firstUpcoming: 1, using: &random)
            } else {
                // zufälliger Anfang: nur zulässige Titel (gibt es keinen, bleibt `current` leer)
                partitionShuffle(firstUpcoming: 0, using: &random)
                currentIndex = playOrder.first
            }
        } else {
            shuffleOrder = .empty
            currentIndex = start ?? 0
        }
    }

    public mutating func replace(with trackUids: [Int64], startIndex: Int?, shuffle: ShuffleStart, source: PlaybackSource? = nil) {
        var rng = SystemRandomNumberGenerator()
        replace(with: trackUids, startIndex: startIndex, shuffle: shuffle, source: source, using: &rng)
    }

    /// Spielt einen `QueuePlan` ab (Liste, Startposition, Zufall, Quelle).
    public mutating func play<R: RandomNumberGenerator>(_ plan: QueuePlan, using random: inout R) {
        replace(with: plan.trackUids, startIndex: plan.startIndex, shuffle: plan.shuffle, source: plan.source, using: &random)
    }

    public mutating func play(_ plan: QueuePlan) {
        var rng = SystemRandomNumberGenerator()
        play(plan, using: &rng)
    }

    public mutating func clear() {
        items = []
        currentIndex = nil
        albumGroups = nil
        shuffleOrder = .empty
        shufflePlayableCount = 0
        pinnedItemIDs = []
        source = nil
    }

    // MARK: - Blättern

    /// Nächster Eintrag (Taste „Nächster“). `false` = es gibt keinen (nichts geändert).
    @discardableResult
    public mutating func skipToNext() -> Bool {
        guard let i = currentIndex, let next = nextListIndex(after: i, repeat: navigationRepeat) else { return false }
        currentIndex = next
        return true
    }

    /// Taste „Vorheriger“ bei Wiedergabeposition `positionMs`.
    public mutating func previous(positionMs: Int64) -> PreviousResult {
        guard let i = currentIndex else { return .none }
        let prev = previousListIndex(before: i, repeat: navigationRepeat)
        if PreviousRule.restartsCurrent(positionMs: positionMs, hasPrevious: prev != nil) { return .restartCurrent }
        currentIndex = prev
        return .movedToPrevious
    }

    /// Der laufende Titel ist zu Ende gespielt.
    public mutating func advanceAfterCompletion() -> AdvanceResult {
        guard let i = currentIndex, let p = playPosition(ofListIndex: i) else { return .none }
        if repeatMode == .one { return .repeatCurrent }
        if p + 1 < playCount {
            currentIndex = listIndex(atPlayPosition: p + 1)
            return .advanced(wrapped: false)
        }
        if repeatMode == .all, playCount > 0 {
            if shuffleEnabled && items.count > 1 {
                // Neuer Durchgang neu gemischt, ohne den gerade gespielten Titel bzw. das Album direkt zu wiederholen
                var rng = SystemRandomNumberGenerator()
                let next: [Int]
                if let groups = albumGroups, groups.count == items.count {
                    next = AlbumShuffle.order(groups: groups, current: nil, avoidFirstGroup: groups[i], using: &rng)
                } else {
                    next = ShuffleLogic.nextCycle(length: items.count, lastPlayed: i, using: &rng)
                }
                if let o = StartFirstShuffleOrder(order: next) {
                    let previousOrder = shuffleOrder
                    let previousCount = shufflePlayableCount
                    shuffleOrder = o
                    shufflePlayableCount = items.count
                    // auch der neue Durchgang nur aus zulässigen Titeln
                    partitionShuffle(firstUpcoming: 0, using: &rng)
                    if shufflePlayableCount == 0 {
                        shuffleOrder = previousOrder
                        shufflePlayableCount = previousCount
                        return .endOfQueue
                    }
                }
            }
            guard let first = playOrder.first else { return .endOfQueue }
            currentIndex = first
            return .advanced(wrapped: true)
        }
        return .endOfQueue
    }

    /// Nach dem Ende der Abspielfolge erneut „Abspielen“: am Anfang der Abspielfolge beginnen
    /// (bei Zufall: erster Titel der gemischten Folge – wie in der Android-App).
    public mutating func rewindToStart() {
        currentIndex = playOrder.first
    }

    /// Zu einem Eintrag springen (Klick in der Warteschlange). `false` = unbekannte Kennung.
    @discardableResult
    public mutating func jump(toItemID id: Int64) -> Bool {
        guard let index = listIndex(ofItemID: id) else { return false }
        pinnedItemIDs.insert(id)
        if shuffleEnabled, playPosition(ofListIndex: index) == nil, let full = shuffleOrder.playPosition(of: index) {
            // von Hand gewählter, ausgeschlossener Eintrag: direkt hinter den laufenden holen (spielt immer)
            var order = shuffleOrder.order
            let at = currentPlayPosition.map { $0 + 1 } ?? 0
            order.remove(at: full)
            order.insert(index, at: min(at, order.count))
            if let o = StartFirstShuffleOrder(order: order) {
                shuffleOrder = o
                shufflePlayableCount = min(shufflePlayableCount + 1, items.count)
            }
        }
        currentIndex = index
        return true
    }

    // MARK: - Zufall und Wiederholen

    /// Zufall ein-/ausschalten. Der laufende Eintrag bleibt der laufende; beim Einschalten steht er vorn
    /// und alle übrigen folgen genau einmal gemischt.
    public mutating func setShuffle<R: RandomNumberGenerator>(_ enabled: Bool, using random: inout R) {
        guard enabled != shuffleEnabled else { return }
        shuffleEnabled = enabled
        shufflePlayableCount = items.count
        if enabled, let groups = albumGroups, groups.count == items.count,
           let o = StartFirstShuffleOrder(order: AlbumShuffle.order(groups: groups, current: currentIndex, using: &random)) {
            shuffleOrder = o
        } else {
            shuffleOrder = enabled ? StartFirstShuffleOrder(length: items.count, first: currentIndex, using: &random) : .empty
        }
        // Der laufende Titel spielt weiter; die kommende Folge enthält nur zulässige Titel.
        if enabled { partitionShuffle(firstUpcoming: firstUpcomingPosition, using: &random) }
    }

    /// v2.1: Warteschlange aus Alben (in der Reihenfolge der Ansicht) bilden. Mit `shuffle` werden die Alben
    /// gemischt, jedes in seiner Titelreihenfolge; `currentTrackUid` (falls enthalten) wird der laufende Titel und
    /// sein Album kommt zuerst. Ohne laufenden Titel beginnt die Wiedergabe mit dem ersten Titel des ersten Albums
    /// der Abspielfolge.
    public mutating func replaceAlbums<R: RandomNumberGenerator>(
        _ albums: [[Int64]], currentTrackUid: Int64?, shuffle: Bool, source: PlaybackSource?, using random: inout R
    ) {
        let nonEmpty = albums.filter { !$0.isEmpty }
        let flat = nonEmpty.flatMap { $0 }
        var groups: [Int] = []
        groups.reserveCapacity(flat.count)
        for (g, a) in nonEmpty.enumerated() { groups.append(contentsOf: repeatElement(g, count: a.count)) }
        self.source = source
        items = makeItems(flat)
        albumGroups = items.isEmpty ? nil : groups
        shuffleEnabled = shuffle
        pinnedItemIDs = []
        shufflePlayableCount = items.count
        guard !items.isEmpty else {
            currentIndex = nil
            shuffleOrder = .empty
            return
        }
        let cur = currentTrackUid.flatMap { uid in flat.firstIndex(of: uid) }
        if shuffle {
            let order = AlbumShuffle.order(groups: groups, current: cur, using: &random)
            shuffleOrder = StartFirstShuffleOrder(order: order) ?? .empty
            if let cur {
                // laufender Titel spielt weiter, die kommenden Alben/Titel nur, soweit zulässig
                currentIndex = cur
                partitionShuffle(firstUpcoming: firstUpcomingPosition, using: &random)
            } else {
                partitionShuffle(firstUpcoming: 0, using: &random)
                currentIndex = playOrder.first
            }
        } else {
            shuffleOrder = .empty
            currentIndex = cur ?? 0
        }
    }

    public mutating func replaceAlbums(_ albums: [[Int64]], currentTrackUid: Int64?, shuffle: Bool, source: PlaybackSource?) {
        var rng = SystemRandomNumberGenerator()
        replaceAlbums(albums, currentTrackUid: currentTrackUid, shuffle: shuffle, source: source, using: &rng)
    }

    public mutating func setShuffle(_ enabled: Bool) {
        var rng = SystemRandomNumberGenerator()
        setShuffle(enabled, using: &rng)
    }

    /// Aus → Quelle wiederholen → Titel wiederholen → Aus.
    public mutating func cycleRepeat() { repeatMode = repeatMode.next }

    // MARK: - Hinzufügen

    /// „Als Nächstes spielen“: direkt hinter dem laufenden Eintrag (auch bei Zufall). Ist die Warteschlange
    /// leer, bilden die Titel die neue Warteschlange (der erste ist der laufende).
    @discardableResult
    public mutating func playNext(_ trackUids: [Int64]) -> [Item] {
        guard !trackUids.isEmpty else { return [] }
        let new = makeItems(trackUids)
        guard let current = currentIndex else { return startWith(new) }
        let at = current + 1
        albumGroups = nil
        items.insert(contentsOf: new, at: at)
        if shuffleEnabled {
            // landen direkt hinter dem laufenden Eintrag – also in der Abspielfolge
            shuffleOrder = shuffleOrder.inserting(at: at, count: new.count)
            shufflePlayableCount = min(shufflePlayableCount + new.count, items.count)
        } else {
            shufflePlayableCount = items.count
        }
        pinnedItemIDs.formUnion(new.map(\.id))
        return new
    }

    /// „Zur Warteschlange hinzufügen“: ans Ende der Abspielfolge (auch bei Zufall).
    @discardableResult
    public mutating func addToEnd(_ trackUids: [Int64]) -> [Item] {
        guard !trackUids.isEmpty else { return [] }
        let new = makeItems(trackUids)
        guard currentIndex != nil else { return startWith(new) }
        albumGroups = nil
        let first = items.count
        items.append(contentsOf: new)
        if shuffleEnabled {
            // ans Ende der Abspielfolge – vor die ausgeschlossenen Einträge
            var order = shuffleOrder.order
            let playable = min(max(shufflePlayableCount, 0), order.count)
            order.insert(contentsOf: first..<(first + new.count), at: playable)
            shuffleOrder = StartFirstShuffleOrder(order: order) ?? shuffleOrder.appending(count: new.count)
            shufflePlayableCount = playable + new.count
        } else {
            shufflePlayableCount = items.count
        }
        pinnedItemIDs.formUnion(new.map(\.id))
        return new
    }

    private mutating func startWith(_ new: [Item]) -> [Item] {
        albumGroups = nil
        items = new
        currentIndex = 0
        shuffleOrder = shuffleEnabled ? StartFirstShuffleOrder(order: Array(new.indices))! : .empty
        shufflePlayableCount = new.count
        pinnedItemIDs = Set(new.map(\.id))
        return new
    }

    // MARK: - Entfernen

    /// Einen Eintrag entfernen.
    @discardableResult
    public mutating func remove(itemID id: Int64) -> CurrentChange {
        removeAll { $0.id == id }
    }

    /// Alle Einträge eines Titels entfernen (z. B. Datei gelöscht).
    @discardableResult
    public mutating func removeAll(trackUid: Int64) -> CurrentChange {
        removeAll { $0.trackUid == trackUid }
    }

    /// Einträge entfernen, auf die `shouldRemove` zutrifft (siehe Typbeschreibung zum laufenden Eintrag).
    @discardableResult
    public mutating func removeAll(where shouldRemove: (Item) -> Bool) -> CurrentChange {
        let removed = items.map(shouldRemove)
        guard removed.contains(true) else { return .unchanged }
        if let groups = albumGroups, groups.count == items.count {
            // Albenzuordnung der verbleibenden Einträge behalten
            albumGroups = groups.enumerated().filter { !removed[$0.offset] }.map(\.element)
        }
        let oldOrder = playOrder
        let oldFull = shuffleEnabled ? shuffleOrder.order : []
        let oldPlayable = min(max(shufflePlayableCount, 0), oldFull.count)
        let oldCurrent = currentIndex

        // Neue Listenpositionen der verbleibenden Einträge
        var newIndex = Array(repeating: -1, count: items.count)
        var kept: [Item] = []
        for (i, item) in items.enumerated() where !removed[i] {
            newIndex[i] = kept.count
            kept.append(item)
        }
        items = kept
        if kept.isEmpty {
            currentIndex = nil
            albumGroups = nil
            shuffleOrder = .empty
            shufflePlayableCount = 0
            pinnedItemIDs = []
            return .emptied
        }
        if !pinnedItemIDs.isEmpty {
            let keptIDs = Set(kept.map(\.id))
            pinnedItemIDs = pinnedItemIDs.intersection(keptIDs)
        }
        if shuffleEnabled {
            // Abspielfolge und ausgeschlossener Teil getrennt kürzen (die Grenze wandert mit)
            let head = oldFull[0..<oldPlayable].filter { !removed[$0] }.map { newIndex[$0] }
            let tail = oldFull[oldPlayable...].filter { !removed[$0] }.map { newIndex[$0] }
            shuffleOrder = StartFirstShuffleOrder(order: head + tail)!
            shufflePlayableCount = head.count
        } else {
            shufflePlayableCount = kept.count
        }
        guard let oldCurrent else {
            currentIndex = playOrder.first
            return .changed(continuePlayback: false)
        }
        if !removed[oldCurrent] {
            currentIndex = newIndex[oldCurrent]
            return .unchanged
        }
        // Laufender Eintrag entfernt: nächster verbleibender der bisherigen Abspielfolge.
        guard let p = oldOrder.firstIndex(of: oldCurrent) else {
            currentIndex = playOrder.first
            return .changed(continuePlayback: false)
        }
        let n = oldOrder.count
        let steps = repeatMode == .all ? n - 1 : n - 1 - p
        if steps > 0 {
            for k in 1...steps {
                let candidate = oldOrder[(p + k) % n]
                if !removed[candidate] {
                    currentIndex = newIndex[candidate]
                    return .changed(continuePlayback: true)
                }
            }
        }
        currentIndex = playOrder.first
        return .changed(continuePlayback: false)
    }

    // MARK: - Umsortieren

    /// Verschiebt innerhalb von „Als Nächstes“ (`upNext`): `from`/`to` sind Positionen in dieser Liste.
    @discardableResult
    public mutating func moveUpNext(from: Int, to: Int) -> Bool {
        guard let p = currentPlayPosition else { return false }
        let upCount = playOrder.count - p - 1
        guard from >= 0, from < upCount, to >= 0, to < upCount else { return false }
        return movePlayPosition(from: p + 1 + from, to: p + 1 + to)
    }

    /// Verschiebt einen Eintrag innerhalb der Abspielfolge (Positionen wie in `itemsInPlayOrder`).
    /// Ohne Zufall wird die Liste umsortiert, mit Zufall nur die Zufallsreihenfolge. Der laufende Eintrag
    /// bleibt der laufende.
    @discardableResult
    public mutating func movePlayPosition(from: Int, to: Int) -> Bool {
        // nur innerhalb der Abspielfolge (ausgeschlossene Einträge dahinter bleiben, wo sie sind)
        let playable = playOrder.count
        guard items.indices.contains(from), items.indices.contains(to), from < playable, to < playable else { return false }
        if from == to { return true }
        albumGroups = nil
        if shuffleEnabled {
            shuffleOrder = shuffleOrder.movingPlayPosition(from: from, to: to)
        } else {
            let currentID = current?.id
            items = PlaylistOrdering.move(items, from: from, to: to)
            if let currentID { currentIndex = listIndex(ofItemID: currentID) }
        }
        return true
    }

    // MARK: - Ausschluss von der Zufallswiedergabe (2.7)

    /// Übernimmt die aktuellen Ausschlüsse (Titel-`uid`s). Bei Zufall wird nur die noch kommende Folge neu
    /// geordnet: neu ausgeschlossene Titel fallen heraus, wieder aufgenommene werden an zufälliger Stelle
    /// eingemischt (bei Zufall nach Alben zu ihrem Album). Gespielte Einträge und der laufende bleiben, wie sie
    /// sind – die Wiedergabe bricht nicht ab.
    public mutating func reapplyShuffleExclusions<R: RandomNumberGenerator>(_ excluded: Set<Int64>, using random: inout R) {
        shuffleExcluded = excluded
        guard shuffleEnabled, !items.isEmpty else { return }
        partitionShuffle(firstUpcoming: firstUpcomingPosition, using: &random)
    }

    public mutating func reapplyShuffleExclusions(_ excluded: Set<Int64>) {
        var rng = SystemRandomNumberGenerator()
        reapplyShuffleExclusions(excluded, using: &rng)
    }

    /// Kann eine Zufallswiedergabe dieser Titel ohne angeklickten Starttitel überhaupt beginnen?
    public static func hasShuffleCandidates(_ trackUids: [Int64], excluded: Set<Int64>) -> Bool {
        excluded.isEmpty ? !trackUids.isEmpty : trackUids.contains { !excluded.contains($0) }
    }

    /// Erste Stelle der Zufallsreihenfolge nach dem laufenden Eintrag (0 ohne laufenden Eintrag).
    private var firstUpcomingPosition: Int {
        guard let cur = currentIndex, let p = shuffleOrder.playPosition(of: cur) else { return 0 }
        return p + 1
    }

    private var validAlbumGroups: [Int]? {
        guard let groups = albumGroups, groups.count == items.count else { return nil }
        return groups
    }

    /// Teilt die Zufallsreihenfolge ab Stelle `firstUpcoming` (davor: gespielt bzw. laufend – bleibt unverändert)
    /// in zulässige Einträge (bisherige Reihenfolge) und ausgeschlossene (ans Ende, außerhalb der Abspielfolge).
    /// Zulässige Einträge aus dem bisher ausgeschlossenen Teil werden eingemischt. Ohne Ausschlüsse ändert sich
    /// nichts (und es wird keine Zufallszahl verbraucht).
    private mutating func partitionShuffle<R: RandomNumberGenerator>(firstUpcoming: Int, using random: inout R) {
        let order = shuffleOrder.order
        let n = order.count
        guard shuffleEnabled, n > 0, n == items.count else {
            shufflePlayableCount = items.count
            return
        }
        let start = min(max(firstUpcoming, 0), n)
        let headEnd = min(max(shufflePlayableCount, start), n)
        var keep: [Int] = []
        var tail: [Int] = []
        keep.reserveCapacity(headEnd - start)
        for k in start..<headEnd {
            let i = order[k]
            if isShuffleEligible(listIndex: i) { keep.append(i) } else { tail.append(i) }
        }
        var revived: [Int] = []
        for k in headEnd..<n {
            let i = order[k]
            if isShuffleEligible(listIndex: i) { revived.append(i) } else { tail.append(i) }
        }
        if let groups = validAlbumGroups, let c = currentIndex, !revived.isEmpty {
            // Zufall nach Alben: Titel des laufenden Albums vor dem laufenden Titel gelten als gespielt
            let early = revived.filter { groups[$0] == groups[c] && $0 < c }
            if !early.isEmpty {
                revived.removeAll { groups[$0] == groups[c] && $0 < c }
                tail.append(contentsOf: early)
            }
        }
        if !revived.isEmpty {
            let currentGroup = currentIndex.flatMap { c in validAlbumGroups.map { $0[c] } }
            keep = ShuffleLogic.mixIn(revived, into: keep, groups: validAlbumGroups, currentGroup: currentGroup, using: &random)
        }
        if let o = StartFirstShuffleOrder(order: Array(order[0..<start]) + keep + tail) {
            shuffleOrder = o
            shufflePlayableCount = start + keep.count
        }
    }

    // MARK: - Intern

    private mutating func makeItems(_ uids: [Int64]) -> [Item] {
        var result: [Item] = []
        result.reserveCapacity(uids.count)
        for uid in uids {
            result.append(Item(id: nextItemID, trackUid: uid))
            nextItemID += 1
        }
        return result
    }
}

// MARK: - Speichern (Wiederherstellen beim Start)

extension PlayQueue: Codable {
    private enum CodingKeys: String, CodingKey {
        case items, currentIndex, shuffleEnabled, shuffleOrder, repeatMode, source, nextItemID, albumGroups
        /// 2.7 (ältere Stände lesen sie nicht und kommen ohne sie aus)
        case shufflePlayable, pinned
    }

    /// Tolerantes Lesen: fehlerhafte Angaben werden korrigiert statt die ganze Warteschlange zu verwerfen.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        var items = (try? c.decodeIfPresent([Item].self, forKey: .items)) ?? []
        // Kennungen müssen eindeutig sein
        var seen = Set<Int64>()
        var maxID: Int64 = 0
        for item in items { maxID = max(maxID, item.id) }
        var next = max(maxID + 1, ((try? c.decodeIfPresent(Int64.self, forKey: .nextItemID)) ?? nil) ?? 1)
        for i in items.indices where !seen.insert(items[i].id).inserted {
            items[i] = Item(id: next, trackUid: items[i].trackUid)
            seen.insert(next)
            next += 1
        }
        self.items = items
        nextItemID = next
        repeatMode = ((try? c.decodeIfPresent(RepeatSetting.self, forKey: .repeatMode)) ?? nil) ?? .off
        source = (try? c.decodeIfPresent(PlaybackSource.self, forKey: .source)) ?? nil
        let storedCurrent = ((try? c.decodeIfPresent(Int.self, forKey: .currentIndex)) ?? nil)
        if items.isEmpty {
            currentIndex = nil
        } else if let storedCurrent, items.indices.contains(storedCurrent) {
            currentIndex = storedCurrent
        } else {
            currentIndex = 0
        }
        shuffleEnabled = ((try? c.decodeIfPresent(Bool.self, forKey: .shuffleEnabled)) ?? nil) ?? false
        if shuffleEnabled {
            let stored = (try? c.decodeIfPresent(StartFirstShuffleOrder.self, forKey: .shuffleOrder)) ?? nil
            if let stored, stored.length == items.count {
                shuffleOrder = stored
            } else {
                // Ersatz ohne Zufall: laufender Eintrag vorn, Rest in Listenreihenfolge.
                let cur = currentIndex ?? 0
                shuffleOrder = items.isEmpty ? .empty : StartFirstShuffleOrder(order: [cur] + items.indices.filter { $0 != cur })!
            }
        } else {
            shuffleOrder = .empty
        }
        let groups = (try? c.decodeIfPresent([Int].self, forKey: .albumGroups)) ?? nil
        albumGroups = (groups?.count == items.count && !items.isEmpty) ? groups : nil
        let pinned = ((try? c.decodeIfPresent([Int64].self, forKey: .pinned)) ?? nil) ?? []
        pinnedItemIDs = Set(pinned).intersection(Set(items.map(\.id)))
        let playable = ((try? c.decodeIfPresent(Int.self, forKey: .shufflePlayable)) ?? nil) ?? items.count
        shufflePlayableCount = shuffleEnabled ? min(max(playable, 0), items.count) : items.count
        // Der laufende Eintrag muss in der Abspielfolge liegen (sonst wäre er nicht erreichbar).
        if shuffleEnabled, let cur = currentIndex, let p = shuffleOrder.playPosition(of: cur), p >= shufflePlayableCount {
            var order = shuffleOrder.order
            order.remove(at: p)
            order.insert(cur, at: shufflePlayableCount)
            if let o = StartFirstShuffleOrder(order: order) {
                shuffleOrder = o
                shufflePlayableCount += 1
            }
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(items, forKey: .items)
        try c.encodeIfPresent(currentIndex, forKey: .currentIndex)
        try c.encode(shuffleEnabled, forKey: .shuffleEnabled)
        if shuffleEnabled { try c.encode(shuffleOrder, forKey: .shuffleOrder) }
        try c.encode(repeatMode, forKey: .repeatMode)
        try c.encodeIfPresent(source, forKey: .source)
        try c.encode(nextItemID, forKey: .nextItemID)
        try c.encodeIfPresent(albumGroups, forKey: .albumGroups)
        if shuffleEnabled && shufflePlayableCount != items.count { try c.encode(shufflePlayableCount, forKey: .shufflePlayable) }
        if !pinnedItemIDs.isEmpty { try c.encode(pinnedItemIDs.sorted(), forKey: .pinned) }
    }
}
