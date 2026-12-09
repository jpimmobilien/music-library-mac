import Foundation
import MLCore
import XCTest
@testable import MLTags

/// 2.7: Cover über das Bearbeitungsfenster schreiben.
///
/// Das Bearbeitungsfenster übergibt Bilder nur über `.replaceAll(…)`; `edit.values.pictures` bleibt leer.
/// Bis 2.6 berechnete die Prüfung nach dem Schreiben die erwarteten Bilder aus `values.pictures` und meldete
/// „Bilder: erwartet 0, gelesen 1“ – jedes neue oder ersetzte Cover wurde verworfen.
final class CoverWriteRegressionTests: TagTestCase {
    private var backupRoot: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        backupRoot = tempDir.appendingPathComponent("Backups", isDirectory: true)
    }

    private func writer() -> SafeTagWriter { SafeTagWriter(backupRoot: backupRoot) }

    private var newCover: EmbeddedPicture { EmbeddedPicture(kind: .frontCover, mimeType: "image/png", data: Fixtures.png) }

    /// Wie `EditorSession.makeEdit()`: Textfelder in `values`, Bilder nur in `.replaceAll`.
    private func editorEdit(title: String? = nil, pictures: [EmbeddedPicture]) -> TagEdit {
        var values = TagValues()
        var fields: Set<TagField> = []
        if let title {
            values.title = title
            fields.insert(.title)
        }
        return TagEdit(values: values, fields: fields, pictures: .replaceAll(pictures))
    }

    func testExpectedValuesUseReplaceAllPictures() throws {
        let url = try copyFixture("id3v24.mp3")
        let (before, traits) = try TagFile.inspect(url: url)
        let expected = TagFile.expectedValues(before: before.values, edit: editorEdit(pictures: [newCover]), traits: traits)
        XCTAssertEqual(expected.pictures.count, 1)
        XCTAssertEqual(expected.pictures.first?.data, Fixtures.png)
    }

    func testEditorCoverReplacePassesVerification() throws {
        for name in ["id3v23.mp3", "id3v24.mp3", "flac.flac", "aac.m4a", "vorbis.ogg", "aiff.aiff"] {
            let url = try copyFixture(name, into: tempDir.appendingPathComponent(name + "-dir"))
            XCTAssertNoThrow(try writer().write(url: url, edit: editorEdit(pictures: [newCover])), name)
            let after = try TagFile.read(url: url)
            XCTAssertEqual(after.values.pictures.count, 1, name)
            XCTAssertEqual(after.values.pictures.first?.data, Fixtures.png, name)
            XCTAssertEqual(after.values.title, "Fixture Title", "\(name): übrige Felder unverändert")
        }
    }

    func testEditorCoverAndTitleTogether() throws {
        let url = try copyFixture("id3v23.mp3")
        let back = EmbeddedPicture(kind: .backCover, mimeType: "image/jpeg", data: Fixtures.jpg)
        XCTAssertNoThrow(try writer().write(url: url, edit: editorEdit(title: "Neuer Titel", pictures: [newCover, back])))
        let after = try TagFile.read(url: url)
        XCTAssertEqual(after.values.title, "Neuer Titel")
        XCTAssertEqual(after.values.pictures.map(\.kind), [.frontCover, .backCover])
    }

    /// „Für alle Titel des Albums übernehmen“: übrige Titel erhalten `TagEdit(pictures: …)` ohne Werte.
    func testApplyCoverToAlbumEditPassesVerification() throws {
        let url = try copyFixture("flac.flac")
        XCTAssertNoThrow(try writer().write(url: url, edit: TagEdit(pictures: .replaceAll([newCover]))))
        XCTAssertEqual(try TagFile.read(url: url).values.pictures.first?.data, Fixtures.png)
    }

    func testRemovingAllPicturesStillWorks() throws {
        let url = try copyFixture("id3v24.mp3")
        XCTAssertNoThrow(try writer().write(url: url, edit: editorEdit(pictures: [])))
        XCTAssertEqual(try TagFile.read(url: url).values.pictures.count, 0)
    }

    // MARK: - ID3v2.2 (Datei des Fehlerberichts: „MP3 · ID3v2.2“)

    func testID3v22FixtureIsReadable() throws {
        let result = try TagFile.read(url: Fixtures.url("id3v22.mp3"))
        XCTAssertEqual(result.values.title, "Fixture Title")
        XCTAssertEqual(result.values.artists, ["Fixture Artist"])
        XCTAssertEqual(result.values.album, "Fixture Album")
        XCTAssertEqual(result.values.pictures.count, 1, "PIC-Rahmen wird als Bild gelesen")
        XCTAssertEqual(result.values.pictures.first?.kind, .frontCover)
        XCTAssertTrue(result.tagFormat.contains("ID3v2.2"), result.tagFormat)
    }

    func testID3v22CoverReplaceWritesAndVerifies() throws {
        let url = try copyFixture("id3v22.mp3")
        let original = try bytes(url)
        let entry = try writer().write(url: url, edit: editorEdit(pictures: [newCover]))
        let after = try TagFile.read(url: url)
        XCTAssertEqual(after.values.pictures.count, 1)
        XCTAssertEqual(after.values.pictures.first?.data, Fixtures.png)
        XCTAssertEqual(after.values.title, "Fixture Title")
        XCTAssertEqual(after.values.album, "Fixture Album")
        // gesichert und rückgängig zu machen
        XCTAssertEqual(try bytes(URL(fileURLWithPath: entry.backupPath)), original)
        _ = try writer().undo(batch: entry.batchID)
        XCTAssertEqual(try bytes(url), original)
    }

    func testID3v22TitleEditWritesAndVerifies() throws {
        let url = try copyFixture("id3v22.mp3")
        XCTAssertNoThrow(try writer().write(url: url, edit: editorEdit(title: "Dein ist mein ganzes Herz", pictures: [newCover])))
        let after = try TagFile.read(url: url)
        XCTAssertEqual(after.values.title, "Dein ist mein ganzes Herz")
        XCTAssertEqual(after.values.pictures.count, 1)
    }
}
