import Foundation
import XCTest
import MLCore
@testable import MLStore

/// 2.7: Ausschlüsse von der Zufallswiedergabe dauerhaft speichern.
final class ShuffleExclusionStoreTests: XCTestCase {
    private func scanned(_ name: String, folder: Int64, title: String, album: String = "Album") -> TrackRecord {
        var tags = TagValues()
        tags.title = title
        tags.album = album
        return TrackRecord(folderID: folder, path: "/Musik/\(name)", relativePath: "", fileName: name, fileID: 0, sizeBytes: 1,
                           dateModified: 1, tags: tags, audio: AudioProperties(durationMs: 1000, bitrate: 128, sampleRate: 44100, channels: 2, codec: "MP3"),
                           hasLyrics: false, metaVersion: 1)
    }

    private func tempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("mlstore-shuffle-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func testTitelUndAlbenAusschliessenUndAufheben() throws {
        let store = try LibraryStore.inMemory()
        let f = try store.addFolder(path: "/Musik", bookmark: nil, name: "Musik", volumeName: nil, isExternal: false)
        let a = try store.insertTrack(scanned("a.mp3", folder: f.id, title: "A"), dateAdded: 1)
        let b = try store.insertTrack(scanned("b.mp3", folder: f.id, title: "B"), dateAdded: 1)
        XCTAssertTrue(try store.shuffleExclusions().trackUids.isEmpty)

        try store.setShuffleExcluded(trackUids: [a, b], true)
        try store.setShuffleExcluded(trackUids: [a], true) // doppelt ist unschädlich
        XCTAssertEqual(try store.shuffleExclusions().trackUids, [a, b])
        try store.setShuffleExcluded(trackUids: [b], false)
        XCTAssertEqual(try store.shuffleExclusions().trackUids, [a])

        let album = ShuffleExcludedAlbum(albumKey: "a|album|x", title: "Album", artist: "X")
        try store.setShuffleExcluded(albums: [album], true)
        XCTAssertEqual(try store.shuffleExclusions().albums.map(\.albumKey), ["a|album|x"])
        XCTAssertEqual(try store.shuffleExclusions().albums.first?.title, "Album")
        try store.setShuffleExcluded(albums: [album], false)
        XCTAssertTrue(try store.shuffleExclusions().albums.isEmpty)
    }

    /// Ausschlüsse hängen an der dauerhaften `uid`: neu einlesen, Metadaten ändern und verschieben ändern nichts.
    func testAusschlussBleibtBeimNeuEinlesenUndBeiGeaendertenMetadaten() throws {
        let store = try LibraryStore.inMemory()
        let f = try store.addFolder(path: "/Musik", bookmark: nil, name: "Musik", volumeName: nil, isExternal: false)
        let a = try store.insertTrack(scanned("a.mp3", folder: f.id, title: "Alt"), dateAdded: 1)
        try store.setShuffleExcluded(trackUids: [a], true)
        var v = TagValues()
        v.title = "Neu"
        v.album = "Anderes Album"
        try store.updateTags(uid: a, values: v, sizeBytes: 2, dateModified: 2)
        try store.updateTrack(uid: a, scanned("a.mp3", folder: f.id, title: "Neu eingelesen"))
        _ = try store.applyScan(inserts: [], updates: [], missing: [a], dateAdded: 3) // Laufwerk fehlt
        try store.updateFileLocation(uid: a, folderID: f.id, path: "/Musik/Neu/a.mp3", relativePath: "Neu/", fileName: "a.mp3",
                                     fileID: 0, sizeBytes: 2, dateModified: 2)
        XCTAssertEqual(try store.shuffleExclusions().trackUids, [a])
    }

    func testTitelAusBibliothekEntfernt_ausschlussVerschwindetMit() throws {
        let store = try LibraryStore.inMemory()
        let f = try store.addFolder(path: "/Musik", bookmark: nil, name: "Musik", volumeName: nil, isExternal: false)
        let a = try store.insertTrack(scanned("a.mp3", folder: f.id, title: "A"), dateAdded: 1)
        try store.setShuffleExcluded(trackUids: [a], true)
        try store.deleteTracks(uids: [a])
        XCTAssertTrue(try store.shuffleExclusions().trackUids.isEmpty)
    }

    func testDauerhaftNachNeustart() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let path = dir.appendingPathComponent("library.sqlite").path
        let uid: Int64
        do {
            let store = try LibraryStore(path: path)
            let f = try store.addFolder(path: "/M", bookmark: nil, name: "M", volumeName: nil, isExternal: true)
            uid = try store.insertTrack(scanned("x.flac", folder: f.id, title: "X"), dateAdded: 1)
            try store.setShuffleExcluded(trackUids: [uid], true)
            try store.setShuffleExcluded(albums: [ShuffleExcludedAlbum(albumKey: "k", title: nil, artist: nil)], true)
        }
        let reopened = try LibraryStore(path: path)
        let e = try reopened.shuffleExclusions()
        XCTAssertEqual(e.trackUids, [uid])
        XCTAssertEqual(e.albums.map(\.albumKey), ["k"])
        XCTAssertEqual(reopened.integrityCheck(), "ok")
    }

    /// Bestehende Datenbank (Stand 2.6, ohne die neuen Tabellen): vorher gesichert, Daten unverändert.
    func testUpgradeVon26_sichertVorherUndBehaeltDaten() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let path = dir.appendingPathComponent("library.sqlite").path
        do {
            let store = try LibraryStore(path: path)
            let f = try store.addFolder(path: "/M", bookmark: nil, name: "M", volumeName: nil, isExternal: true)
            let uid = try store.insertTrack(scanned("x.flac", folder: f.id, title: "X"), dateAdded: 1)
            try store.setFavorite(trackUids: [uid], true)
        }
        // Stand 2.6 nachstellen: Tabellen der 2.7 entfernen, Sicherung löschen
        do {
            let db = try SQLiteConnection(path: path)
            try db.execute("DROP TABLE shuffle_excluded_tracks; DROP TABLE shuffle_excluded_albums;")
        }
        let backup = try XCTUnwrap(LibraryStore.upgradeBackupPath(for: path))
        try? FileManager.default.removeItem(atPath: backup)

        let upgraded = try LibraryStore(path: path)
        XCTAssertTrue(FileManager.default.fileExists(atPath: backup), "Sicherung vor der Änderung")
        XCTAssertEqual(try upgraded.allTracks().map(\.title), ["X"])
        XCTAssertEqual(try upgraded.favoriteTracks().count, 1)
        XCTAssertTrue(try upgraded.shuffleExclusions().trackUids.isEmpty)
        // die Sicherung ist eine vollständige, lesbare Datenbank des alten Stands
        let old = try LibraryStore(path: backup)
        XCTAssertEqual(try old.allTracks().map(\.title), ["X"])

        // zweiter Start: keine weitere Sicherung nötig
        try FileManager.default.removeItem(atPath: backup)
        _ = try LibraryStore(path: path)
        XCTAssertFalse(FileManager.default.fileExists(atPath: backup))
    }

    func testNeueDatenbank_ohneSicherung() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let path = dir.appendingPathComponent("library.sqlite").path
        _ = try LibraryStore(path: path)
        XCTAssertFalse(FileManager.default.fileExists(atPath: LibraryStore.upgradeBackupPath(for: path)!))
        XCTAssertNil(LibraryStore.upgradeBackupPath(for: ":memory:"))
    }
}
