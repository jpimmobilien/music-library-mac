import SwiftUI
import AppKit
import MLCore

// 2.7: Virtualisierte Listen und Raster mit exakter Geometrie.
//
// Bis 2.6 lagen die Einträge in `LazyVStack`/`LazyVGrid`. Diese schätzen die Höhe noch nicht gezeichneter Einträge
// und korrigieren sie beim Scrollen – mit Abschnittsüberschriften („Hinzugefügt“, Erscheinungsjahr) und
// unterschiedlich hohen Kacheln änderte sich die Gesamthöhe laufend, der Scroll-Balken sprang. Außerdem wurde bei
// jeder Aktualisierung (Wiedergabe, Favorit, Auswahl …) über alle Einträge gegangen.
//
// Hier steht die Lage jedes Eintrags vorab fest (`VirtualLayout`): Die Gesamthöhe ist konstant, gezeichnet wird nur,
// was sichtbar ist (plus Puffer), und jede Aktualisierung kostet nur so viel, wie sichtbar ist.

/// Spalten einer virtualisierten Ansicht in der Breite.
struct VirtualColumns: Equatable {
    /// Feste Spaltenbreite (Raster) – `nil`: Spalten teilen sich die volle Breite (Listen, Zeilen).
    var fixedWidth: CGFloat?
    var spacing: CGFloat = 0

    func columnWidth(columns: Int, width: CGFloat) -> CGFloat {
        if let fixedWidth { return fixedWidth }
        let n = CGFloat(max(columns, 1))
        return max(1, (width - (n - 1) * spacing) / n)
    }

    /// Breite des Inhalts bei festen Spalten (sonst `nil` = ganze Breite).
    func contentWidth(columns: Int) -> CGFloat? {
        guard let fixedWidth else { return nil }
        let n = CGFloat(max(columns, 1))
        return n * fixedWidth + (n - 1) * spacing
    }
}

/// Geometrie in Punkten (für Zeichnen, Auswahlrahmen und Scrollposition).
struct VirtualGeometry {
    let layout: VirtualLayout
    let columns: VirtualColumns

    func frame(ofItem i: Int, width: CGFloat) -> CGRect? {
        guard let p = layout.position(ofItem: i) else { return nil }
        let w = columns.columnWidth(columns: layout.metrics.columns, width: width)
        return CGRect(x: CGFloat(p.column) * (w + columns.spacing), y: CGFloat(p.y), width: w, height: CGFloat(layout.metrics.rowHeight))
    }

    /// Elemente, deren Rahmen `rect` schneidet.
    func items(in rect: CGRect, width: CGFloat) -> [Int] {
        let w = columns.columnWidth(columns: layout.metrics.columns, width: width)
        var out: [Int] = []
        for p in layout.placed(from: Double(rect.minY), to: Double(max(rect.maxY, rect.minY + 0.5))) {
            guard case .item(let i) = p.entry else { continue }
            let f = CGRect(x: CGFloat(p.column) * (w + columns.spacing), y: CGFloat(p.y), width: w, height: CGFloat(p.height))
            if f.intersects(rect) { out.append(i) }
        }
        return out
    }

    func item(at point: CGPoint, width: CGFloat) -> Int? {
        items(in: CGRect(x: point.x, y: point.y, width: 0.5, height: 0.5), width: width).first
    }
}

/// Sichtbarer Bereich eines virtualisierten Containers (in dessen Koordinaten). Veröffentlicht wird nur der zu
/// zeichnende Bereich – und nur, wenn er sich spürbar ändert (Puffer + Hysterese): Beim Scrollen wird der Container
/// etwa alle halbe Bildschirmhöhe neu ausgewertet, nicht bei jedem Bild.
@MainActor
final class VirtualViewport: ObservableObject {
    /// Zu zeichnender senkrechter Bereich (Container-Koordinaten). Anfangs eine Fensterhöhe samt Puffer: Die erste
    /// Meldung der Scrollfläche ändert ihn dann nicht mehr – beim Bereichswechsel wird nur einmal aufgebaut.
    @Published private(set) var renderRange: ClosedRange<CGFloat>
    /// Zuletzt sichtbarer Bereich (Container-Koordinaten, kann über den Container hinausragen).
    private(set) var visible: CGRect = .zero
    /// Ansicht im Container (für Umrechnungen in die Scrollfläche).
    weak var probe: NSView?
    /// Wird bei jeder Änderung des sichtbaren Bereichs aufgerufen (Abschnittsanzeige).
    var onVisibleChange: ((CGRect) -> Void)?

    init() {
        let h = Self.initialHeight()
        renderRange = 0...(h + Self.overscan(forHeight: h))
    }

    /// Puffer ober- und unterhalb des sichtbaren Bereichs (gut eine Drittel-Fensterhöhe).
    private static func overscan(forHeight h: CGFloat) -> CGFloat { max(160, h * 0.35) }

    func update(visible rect: CGRect) {
        guard rect.height > 0 else { return }
        visible = rect
        onVisibleChange?(rect)
        // Neu ausgewertet wird, sobald der sichtbare Bereich die Hälfte des Puffers aufgebraucht hat. Dank
        // `VirtualEntry` werden dabei nur neu hinzukommende Einträge aufgebaut. Oberhalb des Containers (negative
        // Werte, z. B. unter Titel und Werkzeugleiste) gibt es nichts zu zeichnen.
        let overscan = Self.overscan(forHeight: rect.height)
        let margin = overscan * 0.5
        let current = renderRange
        if max(0, rect.minY - margin) >= max(0, current.lowerBound) && rect.maxY + margin <= current.upperBound { return }
        let wanted = (rect.minY - overscan)...(rect.maxY + overscan)
        if wanted != current { renderRange = wanted }
    }

    /// Höhe des aktiven Fensters (Rückfall 1000 pt, wenn noch keines sichtbar ist).
    private static func initialHeight() -> CGFloat {
        let window = NSApp?.keyWindow ?? NSApp?.mainWindow ?? NSApp?.windows.first(where: { $0.isVisible })
        guard let h = window?.contentView?.bounds.height, h > 0 else { return 1000 }
        return max(600, h)
    }

    /// Container-Punkt → Koordinaten der Dokumentansicht der Scrollfläche.
    func documentPoint(_ p: CGPoint) -> CGPoint? {
        guard let probe, let document = probe.enclosingScrollView?.documentView else { return nil }
        return probe.convert(p, to: document)
    }

    /// Dokument-Punkt → Container-Koordinaten.
    func containerPoint(fromDocument p: CGPoint) -> CGPoint? {
        guard let probe, let document = probe.enclosingScrollView?.documentView else { return nil }
        return probe.convert(p, from: document)
    }
}

/// Besitzer des `VirtualViewport` in der übergeordneten Ansicht. Selbst ohne veröffentlichte Werte: Die übergeordnete
/// Ansicht (Titel-/Albenliste) wird beim Scrollen nicht neu ausgewertet – nur `VirtualCollection`, die den Viewport
/// beobachtet. Sonst zählte jede Bereichsänderung die Auswertung (`VirtualRevision`) hoch und alle sichtbaren
/// Einträge würden neu aufgebaut.
@MainActor
final class VirtualViewportHolder: ObservableObject {
    let viewport = VirtualViewport()
}

/// Unsichtbare AppKit-Ansicht im Container: beobachtet die Scrollfläche und meldet den sichtbaren Bereich.
struct VirtualViewportProbe: NSViewRepresentable {
    let viewport: VirtualViewport

    func makeNSView(context: Context) -> ProbeView {
        let view = ProbeView()
        view.viewport = viewport
        viewport.probe = view
        return view
    }

    func updateNSView(_ nsView: ProbeView, context: Context) {
        if nsView.viewport !== viewport {
            nsView.viewport = viewport
            viewport.probe = nsView
        }
        nsView.scheduleReport()
    }

    static func dismantleNSView(_ nsView: ProbeView, coordinator: ()) {
        nsView.detach()
    }

    final class ProbeView: NSView {
        weak var viewport: VirtualViewport?
        private weak var clip: NSClipView?
        private var reportPending = false

        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil { attach() } else { detach() }
        }

        override func setFrameSize(_ newSize: NSSize) {
            super.setFrameSize(newSize)
            scheduleReport()
        }

        override func setFrameOrigin(_ newOrigin: NSPoint) {
            super.setFrameOrigin(newOrigin)
            scheduleReport()
        }

        func attach() {
            detach()
            guard let scroll = enclosingScrollView else { return }
            let clip = scroll.contentView
            clip.postsBoundsChangedNotifications = true
            clip.postsFrameChangedNotifications = true
            NotificationCenter.default.addObserver(self, selector: #selector(clipChanged(_:)), name: NSView.boundsDidChangeNotification, object: clip)
            NotificationCenter.default.addObserver(self, selector: #selector(clipChanged(_:)), name: NSView.frameDidChangeNotification, object: clip)
            self.clip = clip
            scheduleReport()
        }

        func detach() {
            NotificationCenter.default.removeObserver(self)
            clip = nil
        }

        @objc private func clipChanged(_ note: Notification) {
            // Scrollen: sofort (außerhalb eines SwiftUI-Durchgangs)
            report()
        }

        /// Aus Layout-Durchgängen heraus nicht sofort veröffentlichen, sondern gleich danach.
        func scheduleReport() {
            guard !reportPending else { return }
            reportPending = true
            DispatchQueue.main.async { [weak self] in
                self?.reportPending = false
                self?.report()
            }
        }

        private func report() {
            guard let clip = clip ?? enclosingScrollView?.contentView, window != nil else { return }
            let rect = convert(clip.bounds, from: clip)
            viewport?.update(visible: rect)
        }

        deinit { NotificationCenter.default.removeObserver(self) }
    }
}

/// Kennung eines gezeichneten Eintrags (stabil über Aktualisierungen der Liste hinweg).
enum VirtualEntryKey<ID: Hashable>: Hashable {
    case header(Int)
    case item(ID)
}

struct VirtualPlaced<ID: Hashable>: Identifiable {
    let id: VirtualEntryKey<ID>
    let placed: VirtualLayout.Placed
}

/// Zähler je Auswertung der übergeordneten Ansicht (Daten, Auswahl, Wiedergabe …). Ändert er sich nicht – beim
/// Scrollen –, baut `VirtualEntry` bereits sichtbare Einträge nicht neu auf.
final class VirtualRevision {
    private(set) var value = 0

    func next() -> Int {
        value &+= 1
        return value
    }
}

/// Ein Eintrag als vergleichbarer Wert: Gleiche Position und gleiche Auswertung der übergeordneten Ansicht → SwiftUI
/// überspringt den Aufbau (wie ein Lazy-Container, der nur neu sichtbare Zeilen baut).
struct VirtualEntry<Content: View>: View, Equatable {
    let index: Int
    let revision: Int
    let content: (Int) -> Content

    static func == (a: VirtualEntry, b: VirtualEntry) -> Bool { a.index == b.index && a.revision == b.revision }

    var body: some View { content(index) }
}

/// Container: Gesamthöhe aus der Geometrie, gezeichnet werden nur die sichtbaren Einträge (absolut platziert).
struct VirtualCollection<ID: Hashable, ItemView: View, HeaderView: View>: View {
    let geometry: VirtualGeometry
    let id: (Int) -> ID
    @ViewBuilder let item: (Int) -> ItemView
    @ViewBuilder let header: (Int) -> HeaderView
    @ObservedObject var viewport: VirtualViewport
    /// Auswertung der übergeordneten Ansicht (`VirtualRevision.next()`).
    var revision: Int = 0

    var body: some View {
        let layout = geometry.layout
        let total = CGFloat(layout.totalHeight)
        let range = viewport.renderRange
        let placed = layout.placed(from: Double(range.lowerBound), to: Double(range.upperBound)).map { p -> VirtualPlaced<ID> in
            switch p.entry {
            case .header(let s): return VirtualPlaced(id: .header(s), placed: p)
            case .item(let i): return VirtualPlaced(id: .item(id(i)), placed: p)
            }
        }
        let fixed = geometry.columns.contentWidth(columns: layout.metrics.columns)
        return GeometryReader { geo in
            let width = fixed ?? geo.size.width
            let column = geometry.columns.columnWidth(columns: layout.metrics.columns, width: width)
            let pitch = column + geometry.columns.spacing
            ZStack(alignment: .topLeading) {
                ForEach(placed) { entry in
                    let p = entry.placed
                    let h = CGFloat(p.height)
                    // `.position` statt `.offset`: Lage im Layout (Hover, Tooltips, Bedienungshilfen, Rahmen stimmen)
                    switch p.entry {
                    case .header(let s):
                        VirtualEntry(index: s, revision: revision, content: header)
                            .equatable()
                            .frame(width: width, height: h, alignment: .top)
                            .position(x: width / 2, y: CGFloat(p.y) + h / 2)
                    case .item(let i):
                        VirtualEntry(index: i, revision: revision, content: item)
                            .equatable()
                            .frame(width: column, height: h)
                            .position(x: CGFloat(p.column) * pitch + column / 2, y: CGFloat(p.y) + h / 2)
                    }
                }
            }
            .frame(width: width, height: total, alignment: .topLeading)
        }
        .frame(width: fixed, height: total)
        // Raster mit fester Spaltenbreite linksbündig wie bisher `LazyVGrid` (Restbreite rechts, nicht zentriert)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(VirtualViewportProbe(viewport: viewport))
    }
}

// MARK: - Zusammenspiel mit Auswahlrahmen, Abschnittsanzeige und Scrollposition

extension MarqueeController {
    /// Rahmen aus der berechneten Geometrie statt aus gemeldeten Rahmen (virtualisierte Container): Auch Einträge,
    /// die (noch) nicht gezeichnet sind, werden beim Aufziehen erfasst.
    func useGeometry(_ geometry: VirtualGeometry, id: @escaping (Int) -> ID) {
        geometryQuery = MarqueeGeometryQuery(
            hit: { point, width in geometry.item(at: point, width: width) != nil },
            ids: { rect, width in Set(geometry.items(in: rect, width: width).map(id)) }
        )
    }
}

extension LibrarySectionTracker {
    /// Abschnitt aus der berechneten Geometrie bestimmen (statt aus gemeldeten Überschriften). Die Kapsel wird gleich
    /// nach dem Scrollschritt aktualisiert, nicht mittendrin – mehrere Meldungen eines Bildes ergeben eine Änderung.
    func update(visible rect: CGRect, layout: VirtualLayout, titles: [String]) {
        guard layout.hasHeaders else { return setDirect(nil) }
        // Linie unter Navigation und Werkzeugleiste, in Container-Koordinaten
        let line = Double(rect.minY + threshold + 1)
        let s = layout.section(atY: line)
        setDeferred(s.flatMap { titles.indices.contains($0) ? titles[$0] : nil })
    }
}
