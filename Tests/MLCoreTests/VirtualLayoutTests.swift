import XCTest
@testable import MLCore

/// 2.7: exakte Geometrie der Übersichten (Grundlage für ruhigen Scroll-Balken und Scrollposition).
final class VirtualLayoutTests: XCTestCase {

    func testListeOhneAbschnitte() {
        let l = VirtualLayout(itemCount: 10, metrics: .init(rowHeight: 56, topInset: 4, bottomInset: 6))
        XCTAssertEqual(l.totalHeight, 4 + 560 + 6)
        XCTAssertEqual(l.position(ofItem: 0)?.y, 4)
        XCTAssertEqual(l.position(ofItem: 9)?.y, 4 + 9 * 56)
        XCTAssertNil(l.position(ofItem: 10))
        XCTAssertEqual(l.sectionCount, 0)
        XCTAssertNil(l.section(atY: 100))
    }

    func testRasterMitUnvollstaendigerLetzterZeile() {
        let l = VirtualLayout(itemCount: 10, metrics: .init(columns: 4, rowHeight: 100, rowSpacing: 10))
        XCTAssertEqual(l.totalHeight, 3 * 100 + 2 * 10)
        XCTAssertEqual(l.position(ofItem: 5)?.y, 110)
        XCTAssertEqual(l.position(ofItem: 5)?.column, 1)
        XCTAssertEqual(l.position(ofItem: 8)?.y, 220)
    }

    func testAbschnitteBeginnenInNeuerZeile() {
        let m = VirtualLayout.Metrics(columns: 4, rowHeight: 100, rowSpacing: 10, headerHeight: 40, firstHeaderHeight: 30,
                                      headerGap: 5, sectionGap: 8)
        let l = VirtualLayout(itemCount: 10, metrics: m, sections: [0..<3, 3..<10])
        XCTAssertEqual(l.sectionCount, 2)
        XCTAssertEqual(l.headerTop(ofSection: 0), 0)
        XCTAssertEqual(l.position(ofItem: 0)?.y, 35)
        XCTAssertEqual(l.position(ofItem: 2)?.column, 2)
        XCTAssertEqual(l.headerTop(ofSection: 1), 135 + 8)
        XCTAssertEqual(l.position(ofItem: 3)?.y, 143 + 40 + 5)
        XCTAssertEqual(l.position(ofItem: 3)?.column, 0, "neuer Abschnitt beginnt links")
        XCTAssertEqual(l.position(ofItem: 7)?.y, 188 + 110)
        XCTAssertEqual(l.totalHeight, 188 + 2 * 100 + 10)
        XCTAssertEqual(l.section(atY: 10), 0)
        XCTAssertEqual(l.section(atY: 143), 1)
        XCTAssertEqual(l.section(atY: 142), 0)
    }

    /// Jeder Eintrag erscheint beim Durchscrollen genau dort, wo `position(ofItem:)` ihn sieht – und die
    /// Gesamthöhe ändert sich dabei nie (sie ist vorab berechnet).
    func testDurchscrollenErreichtJedenEintragAnDerBerechnetenStelle() {
        var runs: [Range<Int>] = []
        var start = 0
        var size = 1
        while start < 10_000 {
            let end = min(10_000, start + size)
            runs.append(start..<end)
            start = end
            size = size % 37 + 3
        }
        let m = VirtualLayout.Metrics(columns: 6, rowHeight: 214, rowSpacing: 30, headerHeight: 42, firstHeaderHeight: 30,
                                      headerGap: 30, sectionGap: 30, topInset: 8, bottomInset: 0)
        let l = VirtualLayout(itemCount: 10_000, metrics: m, sections: runs)
        let total = l.totalHeight
        var seen = Set<Int>()
        var headers = Set<Int>()
        var y = 0.0
        while y < total {
            for p in l.placed(from: y, to: y + 900) {
                switch p.entry {
                case .item(let i):
                    seen.insert(i)
                    XCTAssertEqual(l.position(ofItem: i)?.y, p.y)
                    XCTAssertEqual(l.position(ofItem: i)?.column, p.column)
                case .header(let s):
                    headers.insert(s)
                    XCTAssertEqual(l.headerTop(ofSection: s), p.y)
                }
            }
            XCTAssertEqual(l.totalHeight, total)
            y += 360
        }
        XCTAssertEqual(seen.count, 10_000)
        XCTAssertEqual(headers.count, runs.count)
    }

    func testSichtbarerBereichLiefertNurSichtbares() {
        let l = VirtualLayout(itemCount: 10_000, metrics: .init(rowHeight: 56))
        let visible = l.placed(from: 56 * 100, to: 56 * 100 + 800)
        XCTAssertEqual(visible.count, 15)
        XCTAssertEqual(visible.first?.entry, .item(100))
    }

    func testErsterSichtbarerEintrag() {
        let l = VirtualLayout(itemCount: 100, metrics: .init(columns: 5, rowHeight: 100, rowSpacing: 20, topInset: 8))
        XCTAssertEqual(l.firstItem(below: 0), 0)
        XCTAssertEqual(l.firstItem(below: 8 + 50), 0)
        XCTAssertEqual(l.firstItem(below: 8 + 110), 5, "im Abstand nach Zeile 0 → Zeile 1")
        XCTAssertEqual(l.firstItem(below: 8 + 120 * 3 + 10), 15)
        XCTAssertNil(l.firstItem(below: 10_000))
    }

    func testLeereListe() {
        let l = VirtualLayout(itemCount: 0, metrics: .init(rowHeight: 56, topInset: 4), sections: [])
        XCTAssertEqual(l.totalHeight, 4)
        XCTAssertTrue(l.placed(from: 0, to: 1000).isEmpty)
        XCTAssertNil(l.firstItem(below: 0))
    }

    func testAbschnitteMitLueckenWerdenGeschlossen() {
        let l = VirtualLayout(itemCount: 10, metrics: .init(rowHeight: 10, headerHeight: 5), sections: [2..<4, 6..<8])
        var items = Set<Int>()
        for p in l.placed(from: 0, to: l.totalHeight) { if case .item(let i) = p.entry { items.insert(i) } }
        XCTAssertEqual(items, Set(0..<10))
    }
}
