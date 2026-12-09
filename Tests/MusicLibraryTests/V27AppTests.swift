import XCTest
import AppKit
import MLCore
import MLStore
@testable import MusicLibrary

/// 2.7: Ausschluss von der Zufallswiedergabe im Zusammenspiel von App-Modell, Player und Warteschlange
/// (Demo-Modus: keine Dateien, keine Audioausgabe) sowie Geometrie der Übersichten.
@MainActor
final class V27AppTests: XCTestCase {

    private func makeModel(tracks: Int = 120) -> AppModel {
        let model = AppModel(store: try! LibraryStore.inMemory(), demo: true)
        let lib = Benchmark.makeLibrary(tracks: tracks)
        model.setDemoData(tracks: lib.tracks, favorites: [:], favoriteAlbums: [:], stats: [:], playlists: [], history: [])
        return model
    }

    private let source = PlaybackSource(kind: .list, label: "Test")

    // MARK: Zufallswiedergabe

    func testZufallUebergehtAusgeschlosseneTitel_ohneZufallSpielenAlle() {
        let model = makeModel()
        let uids = model.index.tracks.map(\.uid)
        let excluded = Array(uids.prefix(60))
        model.setShuffleExcluded(trackUids: excluded, true, announce: false)
        XCTAssertEqual(model.shuffleExcludedUids, Set(excluded))
        XCTAssertEqual(model.shuffleMenuState(forTracks: [excluded[0]]), .include)
        XCTAssertEqual(model.shuffleMenuState(forTracks: [uids[100]]), .exclude)
        XCTAssertEqual(model.shuffleMenuState(forTracks: [excluded[0], uids[100]]), .exclude)

        model.player.play(uids: uids, startIndex: nil, shuffle: .on, source: source)
        let order = model.player.queue.itemsInPlayOrder.map(\.trackUid)
        XCTAssertEqual(order.count, uids.count - 60)
        XCTAssertTrue(Set(order).isDisjoint(with: excluded), "zentral in der Warteschlange")
        XCTAssertTrue(model.index.tracks.count == uids.count, "Titel bleiben in der Bibliothek")

        model.player.play(uids: uids, startIndex: 0, shuffle: .off, source: source)
        XCTAssertEqual(model.player.queue.itemsInPlayOrder.count, uids.count, "normale Wiedergabe unverändert")

        // von Hand gewählter, ausgeschlossener Titel spielt – auch bei Zufall
        model.player.play(uids: uids, startIndex: 3, shuffle: .on, source: source)
        XCTAssertEqual(model.player.current?.uid, uids[3])
    }

    func testAlbumAusschliessen_alleTitelDesAlbums() throws {
        let model = makeModel()
        let album = try XCTUnwrap(model.index.albums.first { $0.trackUids.count >= 2 })
        model.setShuffleExcluded(albumKeys: [album.key], true, announce: false)
        XCTAssertTrue(model.isAlbumShuffleExcluded(album.key))
        XCTAssertTrue(Set(album.trackUids).isSubset(of: model.shuffleExcludedUids))
        XCTAssertEqual(model.shuffleMenuState(forTracks: album.trackUids), .includeAlbums([album.key]))
        XCTAssertTrue(LibraryItems.album(album, model: model, currentUid: nil).shuffleExcluded, "Kennzeichnung der Kachel")

        let uids = model.index.tracks.map(\.uid)
        model.player.play(uids: uids, startIndex: nil, shuffle: .on, source: source)
        XCTAssertTrue(Set(model.player.queue.itemsInPlayOrder.map(\.trackUid)).isDisjoint(with: album.trackUids))

        // Album wieder aufnehmen
        model.setShuffleExcluded(albumKeys: [album.key], false, announce: false)
        XCTAssertFalse(model.isAlbumShuffleExcluded(album.key))
        XCTAssertTrue(model.shuffleExcludedUids.isEmpty)
        XCTAssertEqual(model.player.queue.shuffleSkippedCount, 0, "wieder in die laufende Zufallsfolge gemischt")
    }

    func testAllesAusgeschlossen_meldungStattStillerWiedergabe() {
        let model = makeModel(tracks: 30)
        let uids = model.index.tracks.map(\.uid)
        model.setShuffleExcluded(trackUids: uids, true, announce: false)
        model.player.play(uids: uids, startIndex: nil, shuffle: .on, source: source)
        XCTAssertNil(model.player.current, "nichts wird stillschweigend gespielt")
        XCTAssertTrue(model.toasts.contains { $0.text.contains("ausgeschlossen") })
    }

    func testAusschlussDesLaufendenTitels_spieltZuEnde() throws {
        let model = makeModel()
        let uids = model.index.tracks.map(\.uid)
        model.player.play(uids: uids, startIndex: nil, shuffle: .on, source: source)
        let current = try XCTUnwrap(model.player.current?.uid)
        model.setShuffleExcluded(trackUids: [current], true, announce: true)
        XCTAssertEqual(model.player.current?.uid, current, "kein Abbruch")
        XCTAssertFalse(model.player.queue.upNext.map(\.trackUid).contains(current))
        XCTAssertTrue(model.toasts.contains { $0.text.contains("spielt zu Ende") })
    }

    // MARK: Listen und Geometrie

    func testTitelEintraegeWerdenImHintergrundGebildet() {
        let lib = Benchmark.makeLibrary(tracks: 500)
        let lists = AppModel.computeLists(index: LibraryIndex.build(lib.tracks), settings: AppSettings(), stats: [:], favorites: lib.favorites,
                                          favoriteAlbums: [:], playlists: [], queries: [:])
        XCTAssertEqual(lists.trackItems.map(\.id), lists.tracks.map(\.uid))
        XCTAssertEqual(lists.favoriteTrackItems.map(\.id), lists.favoriteTracks.map(\.uid))
    }

    func testKachelUndUeberschriftHabenFesteHoehen() {
        let full = TileStyle(compact: false, showSecondary: true, showDetails: true, artworkSize: .medium)
        let plain = TileStyle(compact: false, showSecondary: false, showDetails: false, artworkSize: .medium)
        XCTAssertGreaterThan(full.captionLinesHeight, plain.captionLinesHeight)
        XCTAssertEqual(plain.tileHeight(width: 180, captionsBelow: false), 180)
        XCTAssertEqual(full.tileHeight(width: 180, captionsBelow: true), 180 + 8 + full.captionLinesHeight)
        XCTAssertGreaterThan(SectionHeaderMetrics.lineHeight, 19)
        XCTAssertEqual(SectionHeaderMetrics.height(first: false, gridSpacing: nil), 26 + SectionHeaderMetrics.lineHeight + 10)
        XCTAssertEqual(SectionHeaderMetrics.height(first: true, gridSpacing: 30), 0 + SectionHeaderMetrics.lineHeight - 16)
    }

    func testAuswahlrahmenRechnetMitDerGeometrie() {
        let layout = VirtualLayout(itemCount: 100, metrics: .init(columns: 5, rowHeight: 200, rowSpacing: 20))
        let g = VirtualGeometry(layout: layout, columns: VirtualColumns(fixedWidth: 160, spacing: 18))
        XCTAssertEqual(g.frame(ofItem: 6, width: 900), CGRect(x: 178, y: 220, width: 160, height: 200))
        XCTAssertEqual(g.item(at: CGPoint(x: 10, y: 10), width: 900), 0)
        XCTAssertNil(g.item(at: CGPoint(x: 165, y: 10), width: 900), "Lücke zwischen den Kacheln")
        // Rahmen über zwei Zeilen und zwei Spalten – auch nicht gezeichnete Einträge werden erfasst
        let hits = Set(g.items(in: CGRect(x: 100, y: 100, width: 150, height: 300), width: 900))
        XCTAssertEqual(hits, [0, 1, 5, 6])
        // Liste: Spalten teilen sich die Breite
        let list = VirtualGeometry(layout: VirtualLayout(itemCount: 10, metrics: .init(columns: 2, rowHeight: 62)),
                                   columns: VirtualColumns(fixedWidth: nil, spacing: 18))
        XCTAssertEqual(list.frame(ofItem: 1, width: 718)?.minX, 368)
        XCTAssertEqual(list.frame(ofItem: 1, width: 718)?.width, 350)
    }
}
