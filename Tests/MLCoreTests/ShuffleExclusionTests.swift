import Foundation
import XCTest
@testable import MLCore

/// 2.7: Titel und Alben von der Zufallswiedergabe ausschließen – Logik der Warteschlange.
final class ShuffleExclusionTests: XCTestCase {

    private var rng = SeededRandom(seed: 7)
    private let source = PlaybackSource(kind: .list, label: "Alle Titel")
    private let all: [Int64] = Array(1...10)
    private let evens: Set<Int64> = [2, 4, 6, 8, 10]

    private func uids(_ items: [PlayQueue.Item]) -> [Int64] { items.map(\.trackUid) }
    private func playUids(_ q: PlayQueue) -> [Int64] { uids(q.itemsInPlayOrder) }

    /// Grundregeln: Zufallsreihenfolge bleibt eine Permutation, die Grenze liegt im Bereich, der laufende Eintrag
    /// ist Teil der Abspielfolge.
    private func assertConsistent(_ q: PlayQueue, file: StaticString = #filePath, line: UInt = #line) {
        if q.shuffleEnabled {
            XCTAssertEqual(q.shuffleOrder.order.sorted(), Array(q.items.indices), "Permutation", file: file, line: line)
            XCTAssertTrue((0...q.items.count).contains(q.shufflePlayableCount), file: file, line: line)
        }
        if let c = q.currentIndex {
            XCTAssertNotNil(q.playPosition(ofListIndex: c), "laufender Eintrag in der Abspielfolge", file: file, line: line)
        }
    }

    /// Spielt die Folge bis zum Ende durch (ohne Wiederholen) und liefert die gespielten Titel.
    private func playThrough(_ q: inout PlayQueue, limit: Int = 100) -> [Int64] {
        var played: [Int64] = []
        if let c = q.currentTrackUid { played.append(c) }
        var guardCount = 0
        while case .advanced = q.advanceAfterCompletion(), guardCount < limit {
            if let c = q.currentTrackUid { played.append(c) }
            guardCount += 1
        }
        return played
    }

    private func shuffled(_ list: [Int64], excluded: Set<Int64>, start: Int? = nil) -> PlayQueue {
        var q = PlayQueue()
        q.reapplyShuffleExclusions(excluded, using: &rng)
        q.replace(with: list, startIndex: start, shuffle: .on, source: source, using: &rng)
        return q
    }

    // MARK: - Ohne Ausschlüsse bleibt alles wie bisher

    func testOhneAusschluesse_gleicheReihenfolgeWieBisher() {
        var a = SeededRandom(seed: 99)
        var b = SeededRandom(seed: 99)
        var q1 = PlayQueue()
        q1.replace(with: all, startIndex: nil, shuffle: .on, source: source, using: &a)
        var q2 = PlayQueue()
        q2.reapplyShuffleExclusions([], using: &b)
        q2.replace(with: all, startIndex: nil, shuffle: .on, source: source, using: &b)
        XCTAssertEqual(q1.shuffleOrder, q2.shuffleOrder)
        XCTAssertEqual(q1.playOrder.count, 10)
        XCTAssertEqual(q1.shuffleSkippedCount, 0)
    }

    // MARK: - Auswahl der Zufallstitel

    func testZufall_waehltNurZulaessigeTitel() {
        var q = shuffled(all, excluded: evens)
        assertConsistent(q)
        XCTAssertEqual(Set(playUids(q)), [1, 3, 5, 7, 9])
        XCTAssertEqual(q.shuffleSkippedCount, 5)
        let played = playThrough(&q)
        XCTAssertEqual(Set(played), [1, 3, 5, 7, 9])
        XCTAssertEqual(played.count, 5, "jeder zulässige Titel genau einmal")
    }

    func testGrosseBibliothek_10000Titel_100Titel_20Alben() {
        // 10.000 Titel, 100 einzeln ausgeschlossen, 20 Alben à 10 Titel ausgeschlossen
        let library = Array(Int64(1)...10_000)
        var exclusions = ShuffleExclusions(trackUids: Set((1...100).map { Int64($0 * 41) }))   // 41 … 4.100
        var albums: [String: [Int64]] = [:]
        for a in 0..<20 {
            let key = "album-\(a)"
            exclusions.albumKeys.insert(key)
            albums[key] = (0..<10).map { Int64(5_000 + a * 10 + $0) }
        }
        let excluded = exclusions.excludedTrackUids { albums[$0] }
        XCTAssertEqual(excluded.count, 300)
        var q = shuffled(library, excluded: excluded)
        assertConsistent(q)
        XCTAssertEqual(q.playOrder.count, 9_700)
        XCTAssertTrue(Set(playUids(q)).isDisjoint(with: excluded))
        let played = playThrough(&q, limit: 20_000)
        XCTAssertEqual(played.count, 9_700)
        XCTAssertTrue(Set(played).isDisjoint(with: excluded))
    }

    func testAngeklickterTitel_spieltAuchWennAusgeschlossen() {
        let q = shuffled(all, excluded: evens, start: 1) // uid 2
        assertConsistent(q)
        XCTAssertEqual(q.currentTrackUid, 2)
        XCTAssertEqual(Set(uids(q.upNext)), [1, 3, 5, 7, 9])
    }

    func testAlleAusgeschlossen_keinZufallsstart() {
        let q = shuffled(all, excluded: Set(all))
        XCTAssertNil(q.currentIndex, "nichts wird stillschweigend gespielt")
        XCTAssertFalse(PlayQueue.hasShuffleCandidates(all, excluded: Set(all)))
        XCTAssertTrue(PlayQueue.hasShuffleCandidates(all, excluded: evens))
        XCTAssertTrue(PlayQueue.hasShuffleCandidates(all, excluded: []))
        XCTAssertFalse(PlayQueue.hasShuffleCandidates([], excluded: []))
    }

    func testOhneZufall_ausschluesseOhneWirkung() {
        var q = PlayQueue()
        q.reapplyShuffleExclusions(evens, using: &rng)
        q.replace(with: all, startIndex: 0, shuffle: .off, source: source, using: &rng)
        XCTAssertEqual(playUids(q), all)
        XCTAssertEqual(playThrough(&q), all, "Album-/Listenwiedergabe spielt alle Titel")
    }

    // MARK: - Änderungen während der Wiedergabe

    func testAusschlussWaehrendZufall_laufenderSpieltWeiter() {
        var q = shuffled(all, excluded: [])
        _ = q.skipToNext()
        _ = q.skipToNext()
        let current = q.currentTrackUid!
        let history = uids(q.history)
        let next = uids(q.upNext).first!
        q.reapplyShuffleExclusions([current, next], using: &rng)
        assertConsistent(q)
        XCTAssertEqual(q.currentTrackUid, current, "kein Abbruch")
        XCTAssertEqual(uids(q.history), history, "gespielte bleiben")
        XCTAssertFalse(uids(q.upNext).contains(next))
        XCTAssertFalse(uids(q.upNext).contains(current))
        XCTAssertEqual(q.upNext.count, 10 - 3 - 1)
    }

    func testAusschlussAufheben_wirdInKommendeFolgeGemischt() {
        var q = shuffled(all, excluded: evens)
        _ = q.skipToNext()
        let history = uids(q.history)
        q.reapplyShuffleExclusions([], using: &rng)
        assertConsistent(q)
        XCTAssertEqual(uids(q.history), history)
        XCTAssertEqual(q.playOrder.count, 10)
        XCTAssertEqual(q.shuffleSkippedCount, 0)
        XCTAssertTrue(Set(uids(q.upNext)).isSuperset(of: evens))
    }

    func testZufallEinschalten_mitAusschluessen() {
        var q = PlayQueue()
        q.reapplyShuffleExclusions(evens, using: &rng)
        q.replace(with: all, startIndex: 3, shuffle: .off, source: source, using: &rng) // uid 4 läuft
        q.setShuffle(true, using: &rng)
        assertConsistent(q)
        XCTAssertEqual(q.currentTrackUid, 4, "laufender Titel spielt weiter")
        XCTAssertEqual(Set(uids(q.upNext)), [1, 3, 5, 7, 9])
        q.setShuffle(false, using: &rng)
        XCTAssertEqual(playUids(q), all, "Zufall aus: wieder die ganze Liste")
    }

    // MARK: - Von Hand eingereiht

    func testAlsNaechstes_ausgeschlossenerTitelSpielt() {
        var q = shuffled(all, excluded: evens)
        q.playNext([10])
        assertConsistent(q)
        XCTAssertEqual(q.upNext.first?.trackUid, 10)
        _ = q.skipToNext()
        XCTAssertEqual(q.currentTrackUid, 10)
    }

    func testZurWarteschlange_kommtVorDieAusgeschlossenen() {
        var q = shuffled(all, excluded: evens)
        let before = q.playOrder.count
        q.addToEnd([4])
        assertConsistent(q)
        XCTAssertEqual(q.playOrder.count, before + 1)
        XCTAssertEqual(q.upNext.last?.trackUid, 4)
        // erneutes Anwenden der Ausschlüsse lässt von Hand Eingereihtes stehen
        q.reapplyShuffleExclusions(evens, using: &rng)
        XCTAssertEqual(q.upNext.last?.trackUid, 4)
    }

    func testKlickInWarteschlange_aufAusgeschlossenenEintrag() {
        var q = shuffled(all, excluded: evens)
        let excludedItem = q.items.first { $0.trackUid == 6 }!
        XCTAssertNil(q.playPosition(ofListIndex: q.listIndex(ofItemID: excludedItem.id)!))
        XCTAssertTrue(q.jump(toItemID: excludedItem.id))
        assertConsistent(q)
        XCTAssertEqual(q.currentTrackUid, 6)
        XCTAssertEqual(q.upNext.count, 4, "die übrige Folge bleibt erhalten")
        XCTAssertEqual(q.history.count, 1)
    }

    // MARK: - Wiederholen, Entfernen, Verschieben

    func testWiederholen_neuerDurchgangNurZulaessige() {
        var q = shuffled(all, excluded: evens)
        q.repeatMode = .all
        var played: [Int64] = []
        for _ in 0..<15 {
            guard case .advanced = q.advanceAfterCompletion() else { return XCTFail("läuft weiter") }
            played.append(q.currentTrackUid!)
            assertConsistent(q)
        }
        XCTAssertTrue(Set(played).isSubset(of: [1, 3, 5, 7, 9]))
    }

    func testWiederholen_nichtsMehrZulaessig_endetStattAusgeschlosseneZuSpielen() {
        var q = shuffled(all, excluded: evens)
        q.repeatMode = .all
        let current = q.currentTrackUid
        q.reapplyShuffleExclusions(Set(all), using: &rng) // während der Wiedergabe alles ausgeschlossen
        XCTAssertEqual(q.currentTrackUid, current, "laufender Titel spielt zu Ende")
        XCTAssertEqual(q.advanceAfterCompletion(), .endOfQueue)
        assertConsistent(q)
    }

    func testWiederholen_vonHandGewaehlterTitelBleibtZulaessig() {
        var q = shuffled(all, excluded: Set(all), start: 1) // angeklickt: uid 2
        q.repeatMode = .all
        guard case .advanced = q.advanceAfterCompletion() else { return XCTFail() }
        XCTAssertEqual(q.currentTrackUid, 2)
    }

    func testEntfernen_haeltGrenzeUndPermutation() {
        var q = shuffled(all, excluded: evens)
        let playable = q.playOrder.count
        _ = q.removeAll(trackUid: 4)       // ausgeschlossen
        assertConsistent(q)
        XCTAssertEqual(q.playOrder.count, playable)
        let next = q.upNext.first!.trackUid
        _ = q.removeAll(trackUid: next)    // zulässig
        assertConsistent(q)
        XCTAssertEqual(q.playOrder.count, playable - 1)
        XCTAssertEqual(q.items.count, 8)
    }

    func testVerschieben_nurInnerhalbDerAbspielfolge() {
        var q = shuffled(all, excluded: evens)
        let up = q.upNext.count
        XCTAssertTrue(q.moveUpNext(from: 0, to: up - 1))
        XCTAssertFalse(q.moveUpNext(from: 0, to: up), "nicht in den ausgeschlossenen Teil")
        assertConsistent(q)
    }

    // MARK: - Zufall nach Alben

    private func albumQueue(excluded: Set<Int64>) -> PlayQueue {
        var q = PlayQueue()
        q.reapplyShuffleExclusions(excluded, using: &rng)
        q.replaceAlbums([[1, 2, 3], [4, 5], [6, 7, 8], [9, 10]], currentTrackUid: nil, shuffle: true, source: source, using: &rng)
        return q
    }

    /// Titel eines Albums stehen in der Abspielfolge zusammen und in Titelreihenfolge.
    private func assertAlbumsContiguous(_ order: [Int64], _ albums: [[Int64]], file: StaticString = #filePath, line: UInt = #line) {
        for album in albums {
            let positions = album.compactMap { order.firstIndex(of: $0) }
            guard !positions.isEmpty else { continue }
            XCTAssertEqual(positions, Array(positions[0]..<(positions[0] + positions.count)), "\(album)", file: file, line: line)
        }
    }

    func testAlbenZufall_ausgeschlossenesAlbumFehlt() {
        var q = albumQueue(excluded: [4, 5])
        assertConsistent(q)
        let order = playUids(q)
        XCTAssertFalse(order.contains(4))
        XCTAssertFalse(order.contains(5))
        assertAlbumsContiguous(order, [[1, 2, 3], [6, 7, 8], [9, 10]])
        XCTAssertEqual(Set(playThrough(&q)), [1, 2, 3, 6, 7, 8, 9, 10])
    }

    func testAlbenZufall_aufgehobenesAlbumKommtAlsGanzes() {
        var q = albumQueue(excluded: [4, 5])
        q.reapplyShuffleExclusions([], using: &rng)
        assertConsistent(q)
        let order = playUids(q)
        XCTAssertEqual(order.count, 10)
        assertAlbumsContiguous(order, [[1, 2, 3], [4, 5], [6, 7, 8], [9, 10]])
    }

    func testAlbenZufall_einzelnerTitelZurueckInSeinAlbum() {
        var q = albumQueue(excluded: [7])
        XCTAssertFalse(playUids(q).contains(7))
        q.reapplyShuffleExclusions([], using: &rng)
        let order = playUids(q)
        if let six = order.firstIndex(of: 6), let seven = order.firstIndex(of: 7), let eight = order.firstIndex(of: 8) {
            // 6 kann bereits laufen/gespielt sein – 7 steht jedenfalls vor 8
            XCTAssertLessThan(seven, eight)
            XCTAssertLessThan(six, seven)
        } else {
            XCTFail("Album vollständig")
        }
    }

    // MARK: - Speichern

    func testSpeichernUndLaden_behaeltAbspielgrenzeUndVonHandGewaehlte() throws {
        var q = shuffled(all, excluded: evens, start: 1)
        q.addToEnd([8])
        let data = try JSONEncoder().encode(q)
        var restored = try JSONDecoder().decode(PlayQueue.self, from: data)
        XCTAssertEqual(restored.playOrder, q.playOrder)
        XCTAssertEqual(restored.pinnedItemIDs, q.pinnedItemIDs)
        restored.reapplyShuffleExclusions(evens, using: &rng)
        XCTAssertEqual(Set(restored.playOrder), Set(q.playOrder), "von Hand Gewähltes bleibt nach dem Neustart")
        assertConsistent(restored)
    }

    func testAlterStand_ohneGrenze_wirdVollstaendigGelesen() throws {
        var q = PlayQueue()
        q.replace(with: all, startIndex: nil, shuffle: .on, source: source, using: &rng)
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(q)) as! [String: Any]
        json.removeValue(forKey: "shufflePlayable")
        json.removeValue(forKey: "pinned")
        let restored = try JSONDecoder().decode(PlayQueue.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(restored.playOrder.count, 10)
    }

    // MARK: - Ausschlüsse

    func testShuffleExclusions_titelUndAlben() {
        let e = ShuffleExclusions(trackUids: [5], albumKeys: ["a|x|y"])
        XCTAssertTrue(e.excludes(trackUid: 5, albumKey: nil))
        XCTAssertTrue(e.excludes(trackUid: 9, albumKey: "a|x|y"))
        XCTAssertFalse(e.excludes(trackUid: 9, albumKey: "a|z|y"))
        XCTAssertTrue(e.excludesTrackItself(5))
        XCTAssertFalse(e.excludesTrackItself(9))
        // neue Titel eines ausgeschlossenen Albums sind automatisch ausgeschlossen
        XCTAssertEqual(e.excludedTrackUids { $0 == "a|x|y" ? [7, 8, 11] : nil }, [5, 7, 8, 11])
        XCTAssertTrue(ShuffleExclusions.none.isEmpty)
    }
}
