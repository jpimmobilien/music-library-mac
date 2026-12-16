import XCTest
@testable import MLStudio
import MLCore

/// 2.8: Mehrfach-Schnitt – Schnittliste, Rückgängig/Wiederherstellen, Zeitumrechnung, Entwürfe.
final class CutListTests: XCTestCase {
    private func r(_ a: Double, _ b: Double) -> TrimRange { TrimRange(start: a, end: b) }

    private func assertRanges(_ got: [TrimRange], _ want: [(Double, Double)], file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(got.count, want.count, "Anzahl \(got)", file: file, line: line)
        for (g, w) in zip(got, want) {
            XCTAssertEqual(g.start, w.0, accuracy: 1e-9, file: file, line: line)
            XCTAssertEqual(g.end, w.1, accuracy: 1e-9, file: file, line: line)
        }
    }

    // MARK: Mehrere Schnitte (Beispiel aus dem Auftrag)

    func testThreeCutsInFiveMinuteSong() {
        var c = CutList(duration: 300)
        c.remove(r(45, 75))
        c.remove(r(130, 155))
        c.remove(r(220, 240))
        assertRanges(c.removed, [(45, 75), (130, 155), (220, 240)])
        assertRanges(c.keptSegments, [(0, 45), (75, 130), (155, 220), (240, 300)])
        XCTAssertEqual(c.resultDuration, 300 - 30 - 25 - 20, accuracy: 1e-9)
        XCTAssertEqual(c.removedDuration, 75, accuracy: 1e-9)
        XCTAssertTrue(c.hasRemovals)
        XCTAssertNil(c.outerTrim)
        XCTAssertFalse(c.isWholeFile)
    }

    func testRemoveAllAtOnceIsOrderIndependent() {
        var a = CutList(duration: 300)
        a.removeAll([r(220, 240), r(45, 75), r(130, 155)])
        var b = CutList(duration: 300)
        b.removeAll([r(130, 155), r(220, 240), r(45, 75)])
        XCTAssertEqual(a, b)
    }

    // MARK: Direkt aufeinanderfolgende und überlappende Schnitte

    func testAdjacentAndOverlappingCutsMerge() {
        var c = CutList(duration: 100)
        c.remove(r(10, 20))
        c.remove(r(20, 30))
        assertRanges(c.removed, [(10, 30)])
        c.remove(r(25, 40))
        assertRanges(c.removed, [(10, 40)])
        // Lücke unter 1 ms wird zusammengefasst
        c.remove(r(40.0004, 50))
        assertRanges(c.removed, [(10, 50)])
        // Umgekehrte Angabe (Ende vor Anfang) wird geordnet
        c.remove(r(80, 70))
        assertRanges(c.removed, [(10, 50), (70, 80)])
        XCTAssertEqual(c.resultDuration, 100 - 40 - 10, accuracy: 1e-9)
    }

    // MARK: Schnitte am Anfang und Ende

    func testCutsAtStartAndEnd() {
        var c = CutList(duration: 300)
        c.remove(r(0, 5))
        c.remove(r(295, 300))
        c.remove(r(-10, 2))          // außerhalb wird begrenzt
        c.remove(r(299, 400))
        assertRanges(c.removed, [(0, 5), (295, 300)])
        assertRanges(c.keptSegments, [(5, 295)])
        XCTAssertEqual(c.resultDuration, 290, accuracy: 1e-9)
        XCTAssertEqual(c.resultTime(forSource: 3), 0, accuracy: 1e-9)
        XCTAssertEqual(c.sourceTime(forResult: 0), 5, accuracy: 1e-9)
        XCTAssertEqual(c.sourceTime(forResult: 290), 295, accuracy: 1e-9)
    }

    func testEverythingRemovedLeavesNothing() {
        var c = CutList(duration: 10)
        c.remove(r(0, 10))
        XCTAssertTrue(c.keptSegments.isEmpty)
        XCTAssertEqual(c.resultDuration, 0)
        XCTAssertNil(c.nextKeptTime(from: 0))
        let plan = JoinPlan(cuts: c, sampleRate: 44_100, sourceFrames: 441_000)
        XCTAssertEqual(plan.totalFrames, 0)
        XCTAssertTrue(plan.zones.isEmpty)
    }

    // MARK: Sehr kurze verbleibende Abschnitte

    func testVeryShortRemainingPieces() {
        var c = CutList(duration: 60)
        c.remove(r(10, 20))
        c.remove(r(20.02, 30))       // 20 ms bleiben
        assertRanges(c.keptSegments, [(0, 10), (20, 20.02), (30, 60)])
        XCTAssertEqual(c.resultDuration, 10 + 0.02 + 30, accuracy: 1e-9)
        // Rest unter 1 ms verschwindet (Bereiche verschmelzen)
        var d = CutList(duration: 60)
        d.remove(r(10, 20))
        d.remove(r(20.0005, 30))
        assertRanges(d.keptSegments, [(0, 10), (30, 60)])
        // Winziger Rest am Anfang/Ende wird mit entfernt
        var e = CutList(duration: 60)
        e.remove(r(0.0004, 10))
        e.remove(r(50, 59.9996))
        assertRanges(e.removed, [(0, 10), (50, 60)])
    }

    func testShortPieceKeepsExactFramesAndSmallerCrossfade() {
        var c = CutList(duration: 2)
        c.remove(r(0.5, 1.0))
        c.remove(r(1.004, 1.5))        // 4 ms Abschnitt bleibt
        let sr = 48_000.0
        let plan = JoinPlan(cuts: c, sampleRate: sr, sourceFrames: 96_000)
        XCTAssertEqual(plan.segments.count, 3)
        XCTAssertEqual(plan.totalFrames, 24_000 + 192 + 24_000)
        // Überblendung höchstens halb so lang wie der kurze Abschnitt auf jeder Seite
        XCTAssertEqual(plan.halfFades, [96, 96])
        assertZonesCover(plan)
    }

    // MARK: Anfang/Ende zusammen mit Schnitten

    func testBoundsAndCutsTogether() {
        var c = CutList(duration: 200)
        c.setBounds(start: 10, end: 190)
        c.remove(r(5, 20))             // ragt über den Anfang: wird begrenzt
        c.remove(r(100, 110))
        c.remove(r(185, 195))
        assertRanges(c.removed, [(10, 20), (100, 110), (185, 190)])
        assertRanges(c.keptSegments, [(20, 100), (110, 185)])
        XCTAssertEqual(c.resultDuration, 155, accuracy: 1e-9)
        XCTAssertEqual(c.outerTrim, r(10, 190))
        // Nur Markierung behalten (bisheriges Verhalten)
        c.keepOnly(r(50, 150))
        assertRanges(c.removed, [(100, 110)])
        XCTAssertEqual(c.resultDuration, 90, accuracy: 1e-9)
        c.setWholeFile()
        XCTAssertEqual(c.start, 0)
        XCTAssertEqual(c.end, 200)
        assertRanges(c.removed, [(100, 110)])
    }

    // MARK: Wiederherstellen und Verschieben

    func testRestorePartOfRemovedRange() {
        var c = CutList(duration: 100)
        c.remove(r(10, 40))
        c.restore(r(20, 30))
        assertRanges(c.removed, [(10, 20), (30, 40)])
        c.restore(r(0, 15))
        assertRanges(c.removed, [(15, 20), (30, 40)])
        c.restoreAll()
        XCTAssertTrue(c.removed.isEmpty)
        XCTAssertTrue(c.isWholeFile)
    }

    func testMovingRemovedEdgesMergesWithNeighbour() {
        var c = CutList(duration: 100)
        c.removeAll([r(10, 20), r(30, 40)])
        c.setRemoved(at: 0, to: r(10, 25))
        assertRanges(c.removed, [(10, 25), (30, 40)])
        c.setRemoved(at: 0, to: r(10, 35))
        assertRanges(c.removed, [(10, 40)])
        c.setRemoved(at: 5, to: r(0, 1))       // ungültiger Index: keine Wirkung
        assertRanges(c.removed, [(10, 40)])
    }

    // MARK: Schnittpunkte

    func testMarkersSplitPiecesAndStayInKeptAudio() {
        var c = CutList(duration: 100)
        c.remove(r(40, 60))
        XCTAssertTrue(c.addMarker(at: 20))
        XCTAssertFalse(c.addMarker(at: 50))    // im entfernten Bereich
        XCTAssertFalse(c.addMarker(at: 40))    // auf einer Kante
        XCTAssertFalse(c.addMarker(at: 0))
        XCTAssertTrue(c.addMarker(at: 80))
        XCTAssertFalse(c.addMarker(at: 80.0002))   // doppelt
        XCTAssertEqual(c.markers, [20, 80])
        assertRanges(c.pieces, [(0, 20), (20, 40), (60, 80), (80, 100)])
        XCTAssertEqual(c.piece(containing: 25), r(20, 40))
        // Bereich über einen Schnittpunkt entfernen nimmt ihn mit
        c.remove(r(70, 90))
        XCTAssertEqual(c.markers, [20])
        c.moveMarker(from: 20, to: 30)
        XCTAssertEqual(c.markers, [30])
        XCTAssertTrue(c.removeMarker(near: 30.4, tolerance: 0.5))
        XCTAssertTrue(c.markers.isEmpty)
        XCTAssertFalse(c.removeMarker(near: 10, tolerance: 0.5))
    }

    func testBoundaryNavigation() {
        var c = CutList(duration: 100)
        c.remove(r(40, 60))
        c.addMarker(at: 20)
        XCTAssertEqual(c.boundaries, [0, 20, 40, 60, 100])
        XCTAssertEqual(c.nextBoundary(after: 20), 40)
        XCTAssertEqual(c.nextBoundary(after: 0), 20)
        XCTAssertEqual(c.previousBoundary(before: 40), 20)
        XCTAssertEqual(c.previousBoundary(before: 50), 40)
        XCTAssertNil(c.previousBoundary(before: 0))
        XCTAssertNil(c.nextBoundary(after: 100))
    }

    // MARK: Zeitumrechnung

    func testTimeMappingRoundTrip() {
        var c = CutList(duration: 300)
        c.removeAll([r(45, 75), r(130, 155), r(220, 240)])
        XCTAssertEqual(c.resultTime(forSource: 30), 30, accuracy: 1e-9)
        XCTAssertEqual(c.resultTime(forSource: 60), 45, accuracy: 1e-9)      // im entfernten Bereich → Schnittstelle
        XCTAssertEqual(c.resultTime(forSource: 75), 45, accuracy: 1e-9)
        XCTAssertEqual(c.resultTime(forSource: 100), 70, accuracy: 1e-9)
        XCTAssertEqual(c.resultTime(forSource: 300), 225, accuracy: 1e-9)
        XCTAssertEqual(c.sourceTime(forResult: 45), 75, accuracy: 1e-9)      // genau auf der Schnittstelle: danach
        XCTAssertEqual(c.sourceTime(forResult: 44.5), 44.5, accuracy: 1e-9)
        XCTAssertEqual(c.sourceTime(forResult: 1000), 300, accuracy: 1e-9)
        for t in stride(from: 0.0, through: 225, by: 0.37) {
            XCTAssertEqual(c.resultTime(forSource: c.sourceTime(forResult: t)), t, accuracy: 1e-9)
        }
        XCTAssertEqual(c.nextKeptTime(from: 50), 75)
        XCTAssertEqual(c.nextKeptTime(from: 10), 10)
        XCTAssertNil(c.nextKeptTime(from: 300))
    }

    // MARK: Rückgängig und Wiederherstellen

    func testUndoRedo() {
        var c = CutList(duration: 300)
        var h = CutHistory()
        XCTAssertFalse(h.canUndo)
        let s0 = c
        h.record(c); c.remove(r(45, 75))
        let s1 = c
        h.record(c); c.remove(r(130, 155))
        let s2 = c
        h.record(c); c.setBounds(start: 5, end: 290)
        let s3 = c

        c = h.undo(from: c)!
        XCTAssertEqual(c, s2)
        c = h.undo(from: c)!
        XCTAssertEqual(c, s1)
        XCTAssertTrue(h.canRedo)
        c = h.redo(from: c)!
        XCTAssertEqual(c, s2)
        c = h.redo(from: c)!
        XCTAssertEqual(c, s3)
        XCTAssertNil(h.redo(from: c))
        // Neue Änderung verwirft „Wiederherstellen“
        c = h.undo(from: c)!
        h.record(c); c.remove(r(10, 12))
        XCTAssertFalse(h.canRedo)
        c = h.undo(from: c)!
        c = h.undo(from: c)!
        c = h.undo(from: c)!
        XCTAssertEqual(c, s0)
        XCTAssertNil(h.undo(from: c))
    }

    func testHistoryLimitAndDuplicateRecords() {
        var h = CutHistory(limit: 3)
        var c = CutList(duration: 100)
        for i in 0..<10 {
            h.record(c)
            c.remove(r(Double(i * 5), Double(i * 5 + 1)))
        }
        XCTAssertEqual(h.undoStack.count, 3)
        var count = 0
        while let p = h.undo(from: c) { c = p; count += 1 }
        XCTAssertEqual(count, 3)
        var g = CutHistory()
        let x = CutList(duration: 5)
        g.record(x)
        g.record(x)
        XCTAssertEqual(g.undoStack.count, 1)
    }

    // MARK: Dauer, Speichern, Lesen

    func testSetDurationFollowsEndAndClamps() {
        var c = CutList(duration: 100)
        c.remove(r(80, 90))
        c.setDuration(120)
        XCTAssertEqual(c.end, 120)
        c.setDuration(85)
        XCTAssertEqual(c.end, 85)
        assertRanges(c.removed, [(80, 85)])
        var d = CutList(duration: 100, start: 10, end: 50)
        d.setDuration(200)
        XCTAssertEqual(d.end, 50)
    }

    func testCodableRoundTripAndTolerantDecoding() throws {
        var c = CutList(duration: 300)
        c.removeAll([r(45, 75), r(130, 155)])
        c.addMarker(at: 200)
        let data = try JSONEncoder().encode(c)
        XCTAssertEqual(try JSONDecoder().decode(CutList.self, from: data), c)
        // Fehlende Felder und Unsinn werden repariert
        let raw = #"{"duration": 100, "removed": [{"start": 50, "end": 40}, {"start": 45, "end": 60}], "markers": [500]}"#
        let d = try JSONDecoder().decode(CutList.self, from: Data(raw.utf8))
        XCTAssertEqual(d.start, 0)
        XCTAssertEqual(d.end, 100)
        assertRanges(d.removed, [(40, 60)])
        XCTAssertTrue(d.markers.isEmpty)
    }

    func testStudioJobWithoutCutsStillDecodes() throws {
        let src = SourceInfo(id: "x", kind: .localFile, url: URL(fileURLWithPath: "/tmp/a.mp3"), title: "A")
        var job = StudioJob(source: src, options: .defaults(for: .mp3), trim: nil, metadata: StudioMetadata(title: "A"),
                            fileName: "A", destination: .folder(path: "/tmp"))
        var cuts = CutList(duration: 200)
        cuts.remove(r(10, 20))
        job.cuts = cuts
        let enc = JSONEncoder()
        let data = try enc.encode(job)
        XCTAssertEqual(try JSONDecoder().decode(StudioJob.self, from: data).cuts, cuts)
        // Ohne das neue Feld (Verlauf aus 2.7)
        var obj = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        obj.removeValue(forKey: "cuts")
        let old = try JSONSerialization.data(withJSONObject: obj)
        XCTAssertNil(try JSONDecoder().decode(StudioJob.self, from: old).cuts)
        XCTAssertTrue(ExportRequest(input: src.url, trim: nil, options: .defaults(for: .mp3), metadata: StudioMetadata(),
                                    output: URL(fileURLWithPath: "/tmp/b.mp3"), cuts: cuts).hasCuts)
        XCTAssertFalse(ExportRequest(input: src.url, trim: nil, options: .defaults(for: .mp3), metadata: StudioMetadata(),
                                     output: URL(fileURLWithPath: "/tmp/b.mp3"), cuts: CutList(duration: 200)).hasCuts)
    }

    // MARK: Entwürfe (Abbruch und Wiederaufnahme)

    func testDraftSaveLoadAndInvalidation() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cutdrafts-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = CutDraftStore(directory: dir)
        var cuts = CutList(duration: 300)
        cuts.removeAll([r(45, 75), r(130, 155)])
        try store.save(CutDraft(key: "/Musik/a.mp3", fileSize: 1000, modified: 50, cuts: cuts, fadeIn: 1))
        // Wiederaufnahme: gleicher Schlüssel, gleiche Datei
        let loaded = store.load(key: "/Musik/a.mp3", fileSize: 1000, modified: 50)
        XCTAssertEqual(loaded?.cuts, cuts)
        XCTAssertEqual(loaded?.fadeIn, 1)
        XCTAssertNil(store.load(key: "/Musik/b.mp3", fileSize: 1000, modified: 50))
        // Datei geändert → Entwurf verworfen (und gelöscht)
        XCTAssertNil(store.load(key: "/Musik/a.mp3", fileSize: 1001, modified: 50))
        XCTAssertNil(store.load(key: "/Musik/a.mp3", fileSize: 1000, modified: 50))
        // Ohne Schnitt wird nichts gespeichert bzw. ein alter Entwurf gelöscht
        try store.save(CutDraft(key: "k", fileSize: nil, modified: nil, cuts: cuts))
        XCTAssertNotNil(store.load(key: "k", fileSize: 5, modified: 5))
        try store.save(CutDraft(key: "k", fileSize: nil, modified: nil, cuts: CutList(duration: 300)))
        XCTAssertNil(store.load(key: "k", fileSize: nil, modified: nil))
        // Unlesbare Datei wird ignoriert
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("kaputt".utf8).write(to: dir.appendingPathComponent(CutDraftStore.fileName(for: "z")))
        XCTAssertNil(store.load(key: "z", fileSize: nil, modified: nil))
    }

    func testDraftPrune() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cutdrafts-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = CutDraftStore(directory: dir)
        var cuts = CutList(duration: 10)
        cuts.remove(r(1, 2))
        for i in 0..<6 { try store.save(CutDraft(key: "k\(i)", fileSize: nil, modified: nil, cuts: cuts)) }
        store.prune(keepAtMost: 4)
        let left = try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.hasSuffix(".json") }
        XCTAssertEqual(left.count, 4)
        store.prune(keepAtMost: 100, olderThan: 0, now: Date().addingTimeInterval(10))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path).count, 0)
        XCTAssertNotEqual(CutDraftStore.fileName(for: "a"), CutDraftStore.fileName(for: "b"))
        XCTAssertEqual(CutDraftStore.fileName(for: "a"), CutDraftStore.fileName(for: "a"))
    }

    // MARK: Hilfen

    func assertZonesCover(_ plan: JoinPlan, file: StaticString = #filePath, line: UInt = #line) {
        var pos: Int64 = 0
        for z in plan.zones {
            XCTAssertEqual(z.resultStart, pos, "Zonen lückenlos", file: file, line: line)
            XCTAssertGreaterThan(z.length, 0, file: file, line: line)
            pos = z.resultEnd
        }
        XCTAssertEqual(pos, plan.totalFrames, file: file, line: line)
    }
}

/// 2.8: Zusammensetzen der Abschnitte mit Überblendung (Bezugsrechnung, die auch der Export nachbildet).
final class JoinPlanTests: XCTestCase {
    private func r(_ a: Double, _ b: Double) -> TrimRange { TrimRange(start: a, end: b) }

    /// Testsignal: je Sekunde eine eigene Frequenz, damit sich die Herkunft jedes Stücks erkennen lässt.
    private func tones(seconds: Int, rate: Double, amplitude: Float = 0.8) -> [Float] {
        var out: [Float] = []
        out.reserveCapacity(seconds * Int(rate))
        for s in 0..<seconds {
            let f = 200.0 + Double(s) * 50
            for i in 0..<Int(rate) {
                let t = Double(s) + Double(i) / rate
                out.append(amplitude * Float(sin(2 * Double.pi * f * t)))
            }
        }
        return out
    }

    /// Stärkste Frequenz (grob über Nulldurchgänge) eines Stücks.
    private func dominantFrequency(_ x: ArraySlice<Float>, rate: Double) -> Double {
        var crossings = 0
        var prev = x.first ?? 0
        for v in x.dropFirst() {
            if (prev < 0) != (v < 0) { crossings += 1 }
            prev = v
        }
        return Double(crossings) / 2 / (Double(x.count) / rate)
    }

    func testExactLengthAndContiguousZones() {
        let rate = 44_100.0
        var c = CutList(duration: 300)
        c.removeAll([r(45, 75), r(130, 155), r(220, 240)])
        let plan = JoinPlan(cuts: c, sampleRate: rate, sourceFrames: 300 * 44_100)
        XCTAssertEqual(plan.totalFrames, Int64(225 * rate))
        XCTAssertEqual(plan.segments.count, 4)
        XCTAssertEqual(plan.halfFades, [221, 221, 221])     // 10 ms je Schnittstelle, gerundet
        var pos: Int64 = 0
        for z in plan.zones {
            XCTAssertEqual(z.resultStart, pos)
            pos = z.resultEnd
        }
        XCTAssertEqual(pos, plan.totalFrames)
        XCTAssertEqual(plan.zoneIndex(containing: 0), 0)
        XCTAssertNil(plan.zoneIndex(containing: plan.totalFrames))
        for (i, z) in plan.zones.enumerated() {
            XCTAssertEqual(plan.zoneIndex(containing: z.resultStart), i)
            XCTAssertEqual(plan.zoneIndex(containing: z.resultEnd - 1), i)
        }
    }

    func testRemovedAudioIsGoneAndOrderKept() {
        let rate = 8_000.0
        let src = tones(seconds: 10, rate: rate)
        var c = CutList(duration: 10)
        c.removeAll([r(2, 4), r(6, 7)])          // übrig: 0–2, 4–6, 7–10 → 7 s
        let plan = JoinPlan(cuts: c, sampleRate: rate, sourceFrames: Int64(src.count))
        let out = plan.render(source: [src])[0]
        XCTAssertEqual(out.count, 7 * Int(rate))
        // Erwartete Sekundenfolge im Ergebnis: 0 1 4 5 7 8 9
        let expected = [0, 1, 4, 5, 7, 8, 9]
        for (i, s) in expected.enumerated() {
            let a = i * Int(rate) + 400, b = (i + 1) * Int(rate) - 400      // Rand mit Überblendung auslassen
            let f = dominantFrequency(out[a..<b], rate: rate)
            XCTAssertEqual(f, 200 + Double(s) * 50, accuracy: 3, "Sekunde \(i) stammt aus Sekunde \(s)")
        }
        // Außerhalb der Überblendungen exakt die Abtastwerte der Quelle
        XCTAssertEqual(out[100], src[100])
        XCTAssertEqual(out[Int(2.5 * rate)], src[Int(4.5 * rate)])
    }

    func testCrossfadeAvoidsClicksAndNeverClips() {
        let rate = 44_100.0
        // Zwei Signale mit Phasensprung an der Schnittstelle, voll ausgesteuert
        let n = Int(rate) * 2
        var src = [Float](repeating: 0, count: n)
        for i in 0..<n {
            let t = Double(i) / rate
            src[i] = i < n / 2 ? Float(sin(2 * Double.pi * 440 * t)) : Float(sin(2 * Double.pi * 440 * t + 1.9))
        }
        var c = CutList(duration: 2)
        c.remove(r(0.7, 1.3))
        let smooth = JoinPlan(cuts: c, sampleRate: rate, sourceFrames: Int64(n)).render(source: [src])[0]
        let hard = JoinPlan(cuts: c, sampleRate: rate, sourceFrames: Int64(n), crossfade: 0).render(source: [src])[0]
        func maxStep(_ x: [Float]) -> Float {
            var m: Float = 0
            for i in 1..<x.count { m = max(m, abs(x[i] - x[i - 1])) }
            return m
        }
        let natural = Float(2 * Double.pi * 440 / rate)        // größter Schritt eines Sinus der Amplitude 1
        XCTAssertGreaterThan(maxStep(hard), natural * 3, "harter Schnitt springt")
        XCTAssertLessThan(maxStep(smooth), natural * 1.6, "Überblendung ohne Sprung")
        XCTAssertLessThanOrEqual(smooth.map { abs($0) }.max() ?? 0, 1.0001, "nie lauter als die Quelle")
        XCTAssertEqual(smooth.count, hard.count)
    }

    func testFadeGainsSumToOneAndAreMonotonic() {
        var last: Float = 0
        for k in 0..<100 {
            let g = JoinPlan.fadeGains(Int64(k), of: 100)
            XCTAssertEqual(g.in + g.out, 1, accuracy: 1e-6)
            XCTAssertGreaterThanOrEqual(g.in, last)
            last = g.in
        }
        XCTAssertLessThan(JoinPlan.fadeGains(0, of: 100).in, 0.001)
        XCTAssertGreaterThan(JoinPlan.fadeGains(99, of: 100).in, 0.999)
    }

    func testCrossfadeLimitedByFileBoundaries() {
        // Schnittstelle direkt neben dem Dateiende des Materials: Überblendung wird kürzer, Länge bleibt exakt
        var c = CutList(duration: 1)
        c.remove(r(0.0005 + 0.01, 0.999))
        let plan = JoinPlan(cuts: c, sampleRate: 1000, sourceFrames: 1000)
        XCTAssertEqual(plan.totalFrames, plan.segments.reduce(0) { $0 + $1.length })
        for h in plan.halfFades { XCTAssertLessThanOrEqual(h, 5) }
    }

    func testOuterTrimOnlyIsOneSegment() {
        var c = CutList(duration: 10)
        c.setBounds(start: 2, end: 5)
        let plan = JoinPlan(cuts: c, sampleRate: 100, sourceFrames: 1000)
        XCTAssertEqual(plan.segments, [JoinPlan.Segment(sourceStart: 200, sourceEnd: 500, resultStart: 0)])
        XCTAssertEqual(plan.zones.count, 1)
        XCTAssertEqual(plan.totalFrames, 300)
    }

    func testUnknownSourceLengthAndStereo() {
        var c = CutList(duration: 4)
        c.remove(r(1, 2))
        let plan = JoinPlan(cuts: c, sampleRate: 1000, sourceFrames: nil)
        XCTAssertEqual(plan.totalFrames, 3000)
        let left = (0..<4000).map { Float($0 % 7) / 7 }
        let right = left.map { -$0 }
        let out = plan.render(source: [left, right])
        XCTAssertEqual(out.count, 2)
        for i in stride(from: 0, to: 3000, by: 97) { XCTAssertEqual(out[0][i], -out[1][i], accuracy: 1e-6) }
    }
}
