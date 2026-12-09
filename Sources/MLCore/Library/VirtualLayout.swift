import Foundation

/// Exakte Geometrie einer Liste oder eines Rasters mit festen Höhen (2.7).
///
/// Die Übersichten zeigen bis zu zehntausende Einträge. SwiftUI-`LazyVStack`/`LazyVGrid` schätzen die Höhe noch
/// nicht gezeichneter Einträge und korrigieren sie beim Scrollen – die Gesamthöhe ändert sich laufend, der
/// Scroll-Balken springt. Hier wird die Lage jedes Eintrags und jeder Abschnittsüberschrift **berechnet**: Die
/// Gesamthöhe steht vorher fest und hängt nicht davon ab, was schon gezeichnet wurde.
///
/// Senkrechter Aufbau: `topInset`, dann je Abschnitt (ohne Abschnitte: einer ohne Überschrift)
/// `sectionGap` (nicht vor dem ersten) · Überschrift · `headerGap` · Zeilen (`rowHeight`, dazwischen `rowSpacing`),
/// zum Schluss `bottomInset`. Eine Zeile enthält `columns` Einträge; der letzte Eintrag eines Abschnitts kann eine
/// Zeile unvollständig lassen – der nächste Abschnitt beginnt immer in einer neuen Zeile.
public struct VirtualLayout: Equatable, Sendable {

    public struct Metrics: Equatable, Sendable {
        public var columns: Int
        public var rowHeight: Double
        public var rowSpacing: Double
        /// Höhe einer Abschnittsüberschrift (ohne Abschnitte ohne Bedeutung).
        public var headerHeight: Double
        /// Höhe der ersten Überschrift (oft mit weniger Abstand nach oben).
        public var firstHeaderHeight: Double
        /// Abstand zwischen Überschrift und erster Zeile des Abschnitts.
        public var headerGap: Double
        /// Abstand zwischen letzter Zeile eines Abschnitts und der nächsten Überschrift.
        public var sectionGap: Double
        public var topInset: Double
        public var bottomInset: Double

        public init(columns: Int = 1, rowHeight: Double, rowSpacing: Double = 0, headerHeight: Double = 0,
                    firstHeaderHeight: Double? = nil, headerGap: Double = 0, sectionGap: Double = 0,
                    topInset: Double = 0, bottomInset: Double = 0) {
            self.columns = max(1, columns)
            self.rowHeight = max(0, rowHeight)
            self.rowSpacing = max(0, rowSpacing)
            self.headerHeight = headerHeight
            self.firstHeaderHeight = firstHeaderHeight ?? headerHeight
            self.headerGap = headerGap
            self.sectionGap = sectionGap
            self.topInset = topInset
            self.bottomInset = bottomInset
        }
    }

    /// Ein Eintrag der Geometrie: Abschnittsüberschrift oder Element (Position in der Liste).
    public enum Entry: Hashable, Sendable {
        case header(section: Int)
        case item(Int)
    }

    /// Ein platzierter Eintrag (`y` = Oberkante, `column` nur bei Elementen sinnvoll).
    public struct Placed: Hashable, Sendable {
        public let entry: Entry
        public let y: Double
        public let height: Double
        public let column: Int
    }

    private struct Block: Equatable, Sendable {
        let range: Range<Int>
        let headerTop: Double
        let headerHeight: Double
        let rowsTop: Double
        let rowCount: Int
        let bottom: Double
    }

    public let itemCount: Int
    public let metrics: Metrics
    /// Mit Überschriften?
    public let hasHeaders: Bool
    public let totalHeight: Double
    private let blocks: [Block]

    /// - Parameter sections: Bereiche der Liste je Abschnitt (aufsteigend, lückenlos); `nil` oder leer = ohne
    ///   Abschnitte. Bereiche werden auf `0..<itemCount` begrenzt.
    public init(itemCount: Int, metrics: Metrics, sections: [Range<Int>]? = nil) {
        let n = max(0, itemCount)
        self.itemCount = n
        self.metrics = metrics
        let ranges: [Range<Int>]
        let headers: Bool
        if let sections, !sections.isEmpty {
            var clean: [Range<Int>] = []
            var next = 0
            for r in sections.sorted(by: { $0.lowerBound < $1.lowerBound }) {
                let upper = min(r.upperBound, n)
                guard upper > next else { continue }
                clean.append(next..<upper)   // beginnt, wo der vorige endet (schließt Lücken)
                next = upper
            }
            if next < n {
                if let last = clean.popLast() { clean.append(last.lowerBound..<n) } else { clean.append(0..<n) }
            }
            ranges = clean
            headers = !clean.isEmpty
        } else {
            ranges = n > 0 ? [0..<n] : []
            headers = false
        }
        hasHeaders = headers
        let cols = metrics.columns
        let pitch = metrics.rowHeight + metrics.rowSpacing
        var y = metrics.topInset
        var built: [Block] = []
        built.reserveCapacity(ranges.count)
        for (s, r) in ranges.enumerated() {
            let headerTop = s == 0 ? y : y + (headers ? metrics.sectionGap : 0)
            let hh = headers ? (s == 0 ? metrics.firstHeaderHeight : metrics.headerHeight) : 0
            let rowsTop = headerTop + hh + (headers ? metrics.headerGap : 0)
            let rows = (r.count + cols - 1) / cols
            let bottom = rows > 0 ? rowsTop + Double(rows) * pitch - metrics.rowSpacing : rowsTop
            built.append(Block(range: r, headerTop: headerTop, headerHeight: hh, rowsTop: rowsTop, rowCount: rows, bottom: bottom))
            y = bottom
        }
        blocks = built
        totalHeight = max(0, y + metrics.bottomInset)
    }

    // MARK: - Abfragen

    public var sectionCount: Int { hasHeaders ? blocks.count : 0 }

    /// Abschnitt eines Elements (bzw. 0 ohne Abschnitte).
    public func section(ofItem i: Int) -> Int? {
        guard i >= 0, i < itemCount else { return nil }
        var lo = 0
        var hi = blocks.count - 1
        while lo <= hi {
            let mid = (lo + hi) / 2
            let r = blocks[mid].range
            if i < r.lowerBound { hi = mid - 1 } else if i >= r.upperBound { lo = mid + 1 } else { return mid }
        }
        return nil
    }

    /// Oberkante und Spalte eines Elements.
    public func position(ofItem i: Int) -> (y: Double, column: Int)? {
        guard let s = section(ofItem: i) else { return nil }
        let b = blocks[s]
        let k = i - b.range.lowerBound
        let row = k / metrics.columns
        return (b.rowsTop + Double(row) * (metrics.rowHeight + metrics.rowSpacing), k % metrics.columns)
    }

    /// Oberkante einer Abschnittsüberschrift.
    public func headerTop(ofSection s: Int) -> Double? {
        guard hasHeaders, s >= 0, s < blocks.count else { return nil }
        return blocks[s].headerTop
    }

    /// Alle Einträge, die den senkrechten Bereich `lower…upper` berühren (Überschriften vor ihren Elementen).
    public func placed(from lower: Double, to upper: Double) -> [Placed] {
        guard !blocks.isEmpty, upper > lower else { return [] }
        var out: [Placed] = []
        let pitch = metrics.rowHeight + metrics.rowSpacing
        let cols = metrics.columns
        // erster Abschnitt, der unterhalb von `lower` endet
        var lo = 0
        var hi = blocks.count - 1
        var first = blocks.count
        while lo <= hi {
            let mid = (lo + hi) / 2
            if blocks[mid].bottom >= lower { first = mid; hi = mid - 1 } else { lo = mid + 1 }
        }
        var s = first
        while s < blocks.count {
            let b = blocks[s]
            if b.headerTop > upper { break }
            if hasHeaders, b.headerHeight > 0, b.headerTop < upper, b.headerTop + b.headerHeight > lower {
                out.append(Placed(entry: .header(section: s), y: b.headerTop, height: b.headerHeight, column: 0))
            }
            if b.rowCount > 0, pitch > 0 {
                let r0 = max(0, Int(((lower - b.rowsTop) / pitch).rounded(.down)))
                let r1 = min(b.rowCount - 1, Int(((upper - b.rowsTop) / pitch).rounded(.down)))
                if r0 <= r1 {
                    for row in r0...r1 {
                        let y = b.rowsTop + Double(row) * pitch
                        if y + metrics.rowHeight <= lower || y >= upper { continue }
                        let start = b.range.lowerBound + row * cols
                        let end = min(start + cols, b.range.upperBound)
                        for i in start..<end {
                            out.append(Placed(entry: .item(i), y: y, height: metrics.rowHeight, column: i - start))
                        }
                    }
                }
            }
            s += 1
        }
        return out
    }

    /// Oberstes Element, dessen Zeile unterhalb von `y` endet (für die Scrollposition: „erster sichtbarer Eintrag“).
    public func firstItem(below y: Double) -> Int? {
        let pitch = metrics.rowHeight + metrics.rowSpacing
        for b in blocks where b.bottom > y && b.rowCount > 0 {
            let row = max(0, Int(((y - b.rowsTop) / max(pitch, 0.0001)).rounded(.down)))
            var r = min(row, b.rowCount - 1)
            // liegt `y` im Abstand nach der Zeile, ist die nächste Zeile die erste sichtbare
            if b.rowsTop + Double(r) * pitch + metrics.rowHeight <= y, r + 1 < b.rowCount { r += 1 }
            let i = b.range.lowerBound + r * metrics.columns
            if i < b.range.upperBound { return i }
        }
        return nil
    }

    /// Abschnitt, dessen Überschrift zuletzt oberhalb von `y` (oder genau dort) beginnt – `nil` über der ersten.
    public func section(atY y: Double) -> Int? {
        guard hasHeaders, !blocks.isEmpty else { return nil }
        var lo = 0
        var hi = blocks.count - 1
        var found: Int?
        while lo <= hi {
            let mid = (lo + hi) / 2
            if blocks[mid].headerTop <= y { found = mid; lo = mid + 1 } else { hi = mid - 1 }
        }
        return found
    }
}
