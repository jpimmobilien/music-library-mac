import SwiftUI
import AppKit
import MLCore

// 2.7: Scrollposition je Ansicht merken und beim Zurückkehren wiederherstellen.
//
// Bis 2.6 wurde die Übersicht beim Öffnen eines Albums (bzw. Interpret, Genre, Playlist, „Album öffnen“ aus dem
// Kontextmenü, Bereichswechsel) verworfen und beim Zurückkehren neu aufgebaut – ganz oben. Sortierung, Filter, Suche
// und Bereich lagen schon im `AppModel` und blieben erhalten, nur die Position nicht.
//
// Gemerkt wird je Ansicht (Bereich + Ziel, wie `SectionHost` sie unterscheidet):
//   • der oberste sichtbare Eintrag unter den festen Leisten (stabile ID) und sein Abstand zu dieser Linie,
//   • zusätzlich der Abstand vom Anfang (Rückfall, falls der Eintrag nicht mehr in der Liste ist).
// Beim Zurückkehren wird der Eintrag wieder genau an diese Stelle gebracht – auch wenn sich inzwischen die
// Fenstergröße (andere Spaltenzahl) geändert hat. Kommen kurz danach noch Daten aus der Hintergrundberechnung,
// wird die Position bis zu zwei Sekunden lang nachgeführt; scrollt man selbst, endet das sofort.

@MainActor
final class LibraryScrollMemory {
    static let shared = LibraryScrollMemory()

    struct Entry: Equatable {
        /// Abstand vom Anfang des Inhalts (Punkte).
        var offsetFromTop: CGFloat
        var anchor: AnyHashable?
        /// Oberkante des Anker-Eintrags minus Linie unter den Leisten (Container-Koordinaten).
        var anchorDelta: CGFloat
    }

    private var entries: [String: Entry] = [:]

    func entry(_ key: String) -> Entry? { entries[key] }

    func save(_ entry: Entry, for key: String) { entries[key] = entry }

    func forget(_ key: String) { entries[key] = nil }

    /// Alles vergessen (Vorschaubilder: jedes Szenario beginnt oben).
    func reset() { entries.removeAll() }
}

/// Der maßgebliche virtualisierte Container einer Ansicht (der erste, der sich meldet): liefert Anker und deren Lage.
@MainActor
final class ScrollAnchorSource {
    private(set) weak var viewport: VirtualViewport?
    private var geometry: VirtualGeometry?
    private var idAt: ((Int) -> AnyHashable)?
    private var indexOf: ((AnyHashable) -> Int?)?

    /// Meldet einen Container an (nur der erste lebende wird verwendet).
    func offer(viewport: VirtualViewport, geometry: VirtualGeometry, idAt: @escaping (Int) -> AnyHashable,
               indexOf: @escaping (AnyHashable) -> Int?) {
        if let current = self.viewport, current !== viewport, current.probe?.window != nil { return }
        self.viewport = viewport
        self.geometry = geometry
        self.idAt = idAt
        self.indexOf = indexOf
    }

    /// Anker an einer Linie (Dokument-Koordinaten): erster Eintrag, dessen Zeile darunter endet.
    func anchor(atDocumentY y: CGFloat) -> (id: AnyHashable, delta: CGFloat)? {
        guard let viewport, let geometry, let idAt, let line = viewport.containerPoint(fromDocument: CGPoint(x: 0, y: y)) else { return nil }
        guard line.y >= 0, let i = geometry.layout.firstItem(below: Double(line.y)), let top = geometry.layout.position(ofItem: i)?.y else { return nil }
        return (idAt(i), CGFloat(top) - line.y)
    }

    /// Lage der Linie (Dokument-Koordinaten), an der der Anker-Eintrag wieder mit `delta` Abstand stehen soll.
    func documentLine(for id: AnyHashable, delta: CGFloat) -> CGFloat? {
        guard let viewport, let geometry, let indexOf, let i = indexOf(id), let top = geometry.layout.position(ofItem: i)?.y,
              let point = viewport.documentPoint(CGPoint(x: 0, y: CGFloat(top) - delta)) else { return nil }
        return point.y
    }
}

private struct ScrollAnchorSourceKey: EnvironmentKey {
    static let defaultValue: ScrollAnchorSource? = nil
}

private struct LibraryScrollKeyKey: EnvironmentKey {
    static let defaultValue: String? = nil
}

extension EnvironmentValues {
    /// Vom Gerüst bereitgestellt: Anker-Quelle für die Scrollposition.
    var libraryScrollAnchor: ScrollAnchorSource? {
        get { self[ScrollAnchorSourceKey.self] }
        set { self[ScrollAnchorSourceKey.self] = newValue }
    }

    /// Kennung der Ansicht (Bereich + Ziel) für das Positionsgedächtnis – von `SectionHost` gesetzt.
    var libraryScrollKey: String? {
        get { self[LibraryScrollKeyKey.self] }
        set { self[LibraryScrollKeyKey.self] = newValue }
    }
}

/// Unsichtbare Hilfsansicht im Scrollinhalt des Gerüsts: merkt die Position laufend und stellt sie beim Erscheinen
/// wieder her.
struct LibraryScrollMemoryReader: NSViewRepresentable {
    let key: String?
    let anchors: ScrollAnchorSource
    /// Höhe der festen Leisten über dem Inhalt: Die Linie darunter ist der „oberste sichtbare“ Punkt.
    let topInset: CGFloat

    func makeNSView(context: Context) -> MemoryView {
        let view = MemoryView()
        view.configure(key: key, anchors: anchors, topInset: topInset)
        return view
    }

    func updateNSView(_ nsView: MemoryView, context: Context) {
        nsView.configure(key: key, anchors: anchors, topInset: topInset)
    }

    static func dismantleNSView(_ nsView: MemoryView, coordinator: ()) {
        nsView.detach()
    }

    final class MemoryView: NSView {
        private var key: String?
        private var anchors: ScrollAnchorSource?
        private var topInset: CGFloat = 0
        private weak var scroll: NSScrollView?
        private var restoring = false
        private var target: LibraryScrollMemory.Entry?
        private var attempts = 0
        private var stable = 0
        private var monitor: Any?

        /// Wie lange (Versuche à 50 ms) nachgeführt wird, während Daten noch eintreffen.
        static let maxAttempts = 40

        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        func configure(key: String?, anchors: ScrollAnchorSource, topInset: CGFloat) {
            let keyChanged = key != self.key
            self.key = key
            self.anchors = anchors
            self.topInset = topInset
            if keyChanged, window != nil { attach() }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil { attach() } else { detach() }
        }

        private func attach() {
            detach()
            guard let scroll = enclosingScrollView else { return }
            self.scroll = scroll
            scroll.contentView.postsBoundsChangedNotifications = true
            NotificationCenter.default.addObserver(self, selector: #selector(boundsChanged(_:)), name: NSView.boundsDidChangeNotification,
                                                   object: scroll.contentView)
            beginRestore()
        }

        func detach() {
            NotificationCenter.default.removeObserver(self)
            endRestore(save: false)
            scroll = nil
        }

        deinit { NotificationCenter.default.removeObserver(self) }

        // MARK: Merken

        @objc private func boundsChanged(_ note: Notification) {
            guard !restoring else { return }
            save()
        }

        private func save() {
            guard let key, let scroll, let document = scroll.documentView, window != nil else { return }
            let clip = scroll.contentView
            let fromTop = offsetFromTop(clip: clip, document: document)
            let anchor = anchors?.anchor(atDocumentY: lineInDocument(clip: clip, document: document))
            LibraryScrollMemory.shared.save(.init(offsetFromTop: fromTop, anchor: anchor?.id, anchorDelta: anchor?.delta ?? 0), for: key)
        }

        private func offsetFromTop(clip: NSClipView, document: NSView) -> CGFloat {
            document.isFlipped ? clip.bounds.minY : max(0, document.frame.height - clip.bounds.maxY)
        }

        /// Linie unter den festen Leisten in Dokument-Koordinaten.
        private func lineInDocument(clip: NSClipView, document: NSView) -> CGFloat {
            document.isFlipped ? clip.bounds.minY + topInset : clip.bounds.maxY - topInset
        }

        // MARK: Wiederherstellen

        private func beginRestore() {
            guard let key, let entry = LibraryScrollMemory.shared.entry(key), entry.offsetFromTop > 1 else { return }
            target = entry
            restoring = true
            attempts = 0
            stable = 0
            // Eigenes Scrollen beendet das Nachführen sofort.
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .leftMouseDown, .keyDown]) { [weak self] event in
                if let self, event.window === self.window { self.endRestore(save: true) }
                return event
            }
            DispatchQueue.main.async { [weak self] in self?.tick() }
        }

        private func endRestore(save shouldSave: Bool) {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            let was = restoring
            restoring = false
            target = nil
            if was && shouldSave { save() }
        }

        private func tick() {
            guard restoring, let target, let scroll, let document = scroll.documentView, window != nil else { return endRestore(save: false) }
            attempts += 1
            let clip = scroll.contentView
            let clipHeight = clip.bounds.height
            let maxOffset = max(0, document.frame.height - clipHeight)
            // Ziel: Anker-Eintrag wieder an derselben Stelle – sonst Abstand vom Anfang
            var wanted: CGFloat?
            if let id = target.anchor, let line = anchors?.documentLine(for: id, delta: target.anchorDelta) {
                let fromTopLine = document.isFlipped ? line : document.frame.height - line
                wanted = fromTopLine - topInset
            } else if target.anchor == nil || attempts > 10 {
                wanted = target.offsetFromTop
            }
            if let wanted {
                let clamped = min(max(wanted, 0), maxOffset)
                // Inhalt noch nicht vollständig (Daten im Hintergrund)? Weiter warten.
                let reachable = wanted <= maxOffset + 0.5
                let current = offsetFromTop(clip: clip, document: document)
                if abs(current - clamped) > 0.5 {
                    var origin = clip.bounds.origin
                    origin.y = document.isFlipped ? clamped : maxOffset - clamped
                    clip.scroll(to: origin)
                    scroll.reflectScrolledClipView(clip)
                    stable = 0
                } else if reachable {
                    stable += 1
                }
            }
            if stable >= 3 || attempts >= Self.maxAttempts { return endRestore(save: true) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in self?.tick() }
        }
    }
}
