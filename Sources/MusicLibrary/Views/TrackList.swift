import SwiftUI
import AppKit
import UniformTypeIdentifiers
import MLCore

/// Ein Eintrag einer Titelliste (in Playlists darf ein Titel mehrfach vorkommen → eigene Kennung).
struct TrackListItem: Identifiable, Hashable {
    let id: Int64
    let track: Track
    var entryId: Int64? = nil

    static func plain(_ tracks: [Track]) -> [TrackListItem] { tracks.map { TrackListItem(id: $0.uid, track: $0) } }
}

/// Darstellung und Verhalten einer Titelliste.
struct TrackListConfig {
    enum Numbering { case none, trackNumber, position }
    var showArtwork = true
    var showAlbum = true
    var numbering: Numbering = .none
    /// Playlist (Neuordnen per Drag & Drop, „Aus dieser Playlist entfernen“).
    var playlistID: Int64? = nil
    var source: PlaybackSource
    /// Zusätzlicher Text rechts (z. B. „12×“ bei „Meistgespielt“).
    var trailingText: ((Track) -> String?)? = nil
    /// Breites Fenster: Album als eigene Spalte (Zeile zeigt dann nur den Interpreten).
    var albumColumnWidth: CGFloat? = nil
    /// Jahr und Genre leise rechts („Zusatzinfos anzeigen“).
    var showDetails = false
    /// Albumansicht: Alben der Ansicht, aus der gestartet wird (für „Zufall nach Alben“ im Player).
    var albumContext: (() -> [[Int64]])? = nil
}

/// Anordnung einer Titelliste: Zeilen, Detailliste mit Spalten oder Kacheln (Raster).
enum TrackLayout {
    case rows
    case table(TrackTableSpec)
    case tiles(TileMetrics)
}

/// Spalten und Sortierung der Detailliste von Titeln.
struct TrackTableSpec {
    var context: LibraryViewContext
    var columns: [DetailColumn]
    var sort: TableSortSpec
}

/// Vergleichbare Darstellungsangaben einer Zeile (für `Equatable`-Zeilen).
struct TrackRowStyle: Equatable {
    var showArtwork: Bool
    var showAlbum: Bool
    var numbering: TrackListConfig.Numbering
    var albumColumnWidth: CGFloat?
    var showDetails: Bool

    init(_ config: TrackListConfig) {
        showArtwork = config.showArtwork
        showAlbum = config.showAlbum
        numbering = config.numbering
        albumColumnWidth = config.albumColumnWidth
        showDetails = config.showDetails
    }
}

/// Gemeinsame Tastaturbedienung: Die zuletzt angeklickte Liste reagiert auf Pfeiltasten, Eingabe, Löschen, ⌘A.
@MainActor
final class KeyboardFocus {
    static let shared = KeyboardFocus()
    struct ListHandle {
        var moveSelection: (Int, Bool) -> Void
        var playSelection: () -> Void
        var deleteSelection: () -> Void
        var selectAll: () -> Void
        var selectedUids: () -> [Int64]
    }
    private var handle: ListHandle?

    /// Die Liste gilt nur, solange das Hauptfenster vorne ist – in Blättern (Löschen, Zusammenfassen) und
    /// anderen Fenstern erreichen Eingabe, Pfeile und Löschen deren eigene Schaltflächen.
    var activeList: ListHandle? {
        get {
            if let key = NSApp.keyWindow, let main = MainWindowRef.window, key !== main { return nil }
            return handle
        }
        set { handle = newValue }
    }
}

/// Pasteboard-Typ für gezogene Titel (Kennungen, kommagetrennt).
enum TrackDrag {
    static let prefix = "musiclibrary-tracks:"

    static func provider(uids: [Int64], entryIds: [Int64]) -> NSItemProvider {
        let text = prefix + uids.map(String.init).joined(separator: ",") + "|" + entryIds.map(String.init).joined(separator: ",")
        return NSItemProvider(object: text as NSString)
    }

    static func decode(_ text: String) -> (uids: [Int64], entryIds: [Int64])? {
        guard text.hasPrefix(prefix) else { return nil }
        let parts = text.dropFirst(prefix.count).split(separator: "|", omittingEmptySubsequences: false)
        let uids = parts.first.map { $0.split(separator: ",").compactMap { Int64($0) } } ?? []
        let entries = parts.count > 1 ? parts[1].split(separator: ",").compactMap { Int64($0) } : []
        return (uids, entries)
    }

    /// Liest gezogene Titel aus Drop-Providern (asynchron).
    static func load(_ providers: [NSItemProvider], completion: @escaping ([Int64], [Int64]) -> Void) {
        guard let p = providers.first(where: { $0.canLoadObject(ofClass: NSString.self) }) else { return }
        _ = p.loadObject(ofClass: NSString.self) { obj, _ in
            guard let s = obj as? String, let d = decode(s) else { return }
            DispatchQueue.main.async { completion(d.uids, d.entryIds) }
        }
    }
}

/// Titelliste mit Mehrfachauswahl (⌘/⇧-Klick, Auswahlrahmen), Doppelklick zum Abspielen, Kontextmenü,
/// Drag & Drop – als Zeilen, Detailliste (Spalten, Klick auf den Kopf sortiert) oder Kacheln. Zeilen und
/// Kacheln sind `Equatable`-Werte ohne Umgebungsobjekte (flüssiges Scrollen mit 10.000 Titeln).
///
/// Auswahlrahmen (v2.1): auf freier Fläche (Rand links/rechts, unter der letzten Zeile, zwischen Kacheln)
/// sofort, auf einer Zeile nach kurzem Halten; sofortiges Ziehen einer Zeile zieht wie bisher per Drag & Drop.
struct TrackListView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var player: PlayerService
    @Environment(\.musicColors) private var colors
    @Environment(\.libraryViewport) private var viewport
    @Environment(\.libraryTopChrome) private var topChrome
    @Environment(\.libraryMarqueeTail) private var marqueeTail
    @Environment(\.librarySectionTracker) private var sectionTracker
    @Environment(\.libraryScrollAnchor) private var scrollAnchor

    let items: [TrackListItem]
    let config: TrackListConfig
    var layout: TrackLayout = .rows
    /// Abschnitte (Erscheinungsjahr, Hinzugefügt) – nil = ohne Überschriften.
    var sections: [LibrarySectionRun]? = nil
    @State private var selection: Set<Int64> = []
    @State private var anchor: Int?
    @State private var dropTarget: Int64?
    /// Bewusst gewählt (⌘/⇧-Klick, Rahmen, ⌘A) – ein einfacher Klick markiert nur die Zeile, ohne Auswahlleiste.
    @State private var explicitSelection = false
    @State private var owner = UUID()
    @StateObject private var marquee = MarqueeController<Int64>()
    /// 2.7: sichtbarer Bereich der virtualisierten Liste.
    /// Hält den sichtbaren Bereich, ohne diese Ansicht beim Scrollen neu auszuwerten (siehe `VirtualViewportHolder`).
    @StateObject private var scrollViewportHolder = VirtualViewportHolder()
    private var scrollViewport: VirtualViewport { scrollViewportHolder.viewport }
    @State private var revisions = VirtualRevision()

    var body: some View {
        let generation = configureMarquee(layoutGeneration())
        Group {
            switch layout {
            case .rows: rows(generation)
            case .table(let spec): table(spec, generation)
            case .tiles(let metrics): tiles(metrics, generation)
            }
        }
        // nur bei bestehender Auswahl über alle Kennungen gehen (sonst bei jeder Aktualisierung 10.000 Einträge)
        .onChange(of: selection.isEmpty ? [] : items.map(\.id)) { ids in
            guard !selection.isEmpty else { return }
            let valid = selection.intersection(ids)
            if valid != selection { selection = valid } else { publishSelection() }
        }
        .onChange(of: SelectionState(ids: selection, explicit: explicitSelection)) { _ in publishSelection() }
        .onAppear { applySeed() }
        .onDisappear { LibrarySelectionStore.shared.withdraw(owner: owner) }
        .modifier(SectionRunsPublisher(runs: sections))
    }

    // MARK: Geometrie (2.7)

    private var sectionRanges: [Range<Int>]? { sections.map { $0.map(\.range) } }

    /// Zeilen untereinander (Listen und Detailliste) – Überschriften wie bisher mit Luft davor.
    private func listGeometry(rowHeight: CGFloat) -> VirtualGeometry {
        let metrics = VirtualLayout.Metrics(
            rowHeight: Double(rowHeight),
            headerHeight: Double(SectionHeaderMetrics.height(first: false, gridSpacing: nil)),
            firstHeaderHeight: Double(SectionHeaderMetrics.height(first: true, gridSpacing: nil))
        )
        return VirtualGeometry(layout: VirtualLayout(itemCount: items.count, metrics: metrics, sections: sectionRanges), columns: VirtualColumns())
    }

    /// Kacheln: feste Spalten, alle Kacheln gleich hoch.
    private func tileGeometry(_ m: TileMetrics) -> VirtualGeometry {
        let s = m.rowSpacing
        let metrics = VirtualLayout.Metrics(
            columns: m.columnCount,
            rowHeight: Double(m.style.tileHeight(width: m.tileWidth, captionsBelow: true)),
            rowSpacing: Double(s),
            headerHeight: Double(SectionHeaderMetrics.height(first: false, gridSpacing: s)),
            firstHeaderHeight: Double(SectionHeaderMetrics.height(first: true, gridSpacing: s)),
            headerGap: Double(s),
            sectionGap: Double(s)
        )
        return VirtualGeometry(layout: VirtualLayout(itemCount: items.count, metrics: metrics, sections: sectionRanges),
                               columns: VirtualColumns(fixedWidth: m.tileWidth, spacing: m.spacing))
    }

    /// Container mit Auswahlrahmen, Abschnittsanzeige und Anker für die Scrollposition.
    private func virtual<Item: View>(_ geometry: VirtualGeometry, gridSpacing: CGFloat? = nil,
                                     @ViewBuilder item: @escaping (Int) -> Item) -> some View {
        let list = items
        let runs = sections ?? []
        marquee.useGeometry(geometry) { list[$0].id }
        if let tracker = sectionTracker, geometry.layout.hasHeaders {
            let titles = runs.map(\.title)
            let layout = geometry.layout
            scrollViewport.onVisibleChange = { [weak tracker] rect in tracker?.update(visible: rect, layout: layout, titles: titles) }
        } else {
            scrollViewport.onVisibleChange = nil
        }
        scrollAnchor?.offer(viewport: scrollViewport, geometry: geometry, idAt: { AnyHashable(list[$0].id) },
                            indexOf: { key in list.firstIndex { AnyHashable($0.id) == key } })
        return VirtualCollection(geometry: geometry, id: { list[$0].id }, item: item, header: { s in
            if runs.indices.contains(s) {
                LibrarySectionHeader(run: runs[s], countText: Formatting.tracks(runs[s].count), first: s == 0,
                                     gridSpacing: gridSpacing, reportsPosition: false)
            }
        }, viewport: scrollViewport, revision: revisions.next())
        .marqueeContainer(marquee)
    }

    // MARK: Anordnungen

    private func rows(_ generation: Int) -> some View {
        let style = TrackRowStyle(config)
        let currentUid = player.current?.uid
        let list = items
        return virtual(listGeometry(rowHeight: style.showArtwork ? Metrics.trackRowHeight : 44)) { position in
            let item = list[position]
            let uid = item.track.uid
            let current = currentUid == uid
            let row = TrackRowView(
                track: item.track,
                position: position,
                style: style,
                trailing: config.trailingText?(item.track),
                selected: selection.contains(item.id),
                current: current,
                playing: current && player.isPlaying,
                favorite: model.isFavorite(uid),
                dropAbove: dropTarget == item.id,
                shuffleExcluded: model.isShuffleExcluded(uid),
                toggleFavorite: { model.toggleFavorite([uid]) }
            )
            interactive(row.equatable(), position: position, item: item, generation: generation)
        }
    }

    private func table(_ spec: TrackTableSpec, _ generation: Int) -> some View {
        let widths: [CGFloat] = spec.columns.map { CGFloat($0.defaultWidth) }
        let currentUid = player.current?.uid
        let list = items
        return VStack(spacing: 0) {
            DetailTableHeader(context: spec.context, columns: spec.columns, widths: widths, sort: spec.sort)
            virtual(listGeometry(rowHeight: 42)) { position in
                let item = list[position]
                let track = item.track
                let current = currentUid == track.uid
                let stats = model.stats[track.uid]
                let row = DetailTableRow(
                    item: LibraryItems.track(track, favorite: model.isFavorite(track.uid), current: current,
                                             shuffleExcluded: model.isShuffleExcluded(track.uid)),
                    cells: spec.columns.map { TrackCells.value(track, $0, stats: stats) },
                    columns: spec.columns,
                    widths: widths,
                    selected: selection.contains(item.id),
                    unavailable: !track.available,
                    dropAbove: dropTarget == item.id,
                    playing: current && player.isPlaying,
                    onFavorite: { model.toggleFavorite([track.uid]) }
                )
                interactive(row.equatable(), position: position, item: item, generation: generation)
            }
        }
        .padding(.top, 4)
    }

    private func tiles(_ metrics: TileMetrics, _ generation: Int) -> some View {
        let currentUid = player.current?.uid
        let list = items
        return virtual(tileGeometry(metrics), gridSpacing: metrics.rowSpacing) { position in
            let item = list[position]
            let track = item.track
            let current = currentUid == track.uid
            let tile = CollectionTile(
                item: LibraryItems.track(track, favorite: model.isFavorite(track.uid), current: current,
                                         shuffleExcluded: model.isShuffleExcluded(track.uid)),
                style: metrics.style,
                selected: selection.contains(item.id),
                playing: current && player.isPlaying,
                onPlay: { play(from: position) },
                onFavorite: { model.toggleFavorite([track.uid]) }
            )
            interactive(tile.equatable(), position: position, item: item, generation: generation)
        }
        .padding(.top, 8)
    }

    /// Klick, Kontextmenü, Ziehen und Ablegen – gleich für alle Anordnungen. Ablegen nur in Playlists
    /// (jedes Ablageziel kostet beim Scrollen; in anderen Listen hätte es keine Wirkung).
    @ViewBuilder
    private func interactive<V: View>(_ view: V, position: Int, item: TrackListItem, generation: Int) -> some View {
        let base = view
            .contentShape(Rectangle())
            .onTapGesture { click(position, item) }
            .contextMenu { contextMenu(for: item) }
            .onDrag { dragProvider(for: item) }
        if config.playlistID != nil {
            base.onDrop(of: [UTType.plainText], isTargeted: dropBinding(item.id)) { providers in
                handleDrop(providers, before: position)
            }
        } else {
            base
        }
    }

    private func dropBinding(_ id: Int64) -> Binding<Bool> {
        Binding(
            get: { dropTarget == id },
            set: { on in dropTarget = on ? id : (dropTarget == id ? nil : dropTarget) }
        )
    }

    // MARK: Auswahl

    private func click(_ position: Int, _ item: TrackListItem) {
        if MarqueeRouter.shared.justFinishedMarquee { return }
        let flags = NSEvent.modifierFlags
        let clicks = NSApp.currentEvent?.clickCount ?? 1
        if clicks >= 2 {
            play(from: position)
            return
        }
        if flags.contains(.command) {
            if selection.contains(item.id) { selection.remove(item.id) } else { selection.insert(item.id) }
            anchor = position
            explicitSelection = true
        } else if flags.contains(.shift), let a = anchor {
            // Anker kann nach dem Filtern/Sortieren hinter dem Listenende liegen
            let lower = min(a, position)
            let upper = min(max(a, position), items.count - 1)
            if lower <= upper { selection = Set((lower...upper).map { items[$0].id }) }
            explicitSelection = true
        } else {
            LibrarySelectionStore.shared.clearOthers(than: owner)
            selection = [item.id]
            anchor = position
            explicitSelection = false
        }
        registerKeyboard()
    }

    /// Auswahlrahmen: Auswahl lesen und setzen (bei jedem Aufbau neu, damit die Funktionen aktuell sind).
    private func configureMarquee(_ generation: Int) -> Int {
        marquee.prepare(generation: generation)
        marquee.topChrome = topChrome
        marquee.bottomSlack = marqueeTail
        marquee.selection = { selection }
        marquee.apply = { ids in
            selection = ids
            explicitSelection = true
            registerKeyboard()
        }
        return generation
    }

    /// Kennung des Aufbaus für den Auswahlrahmen. Seit 2.7 liefert die berechnete Geometrie die Rahmen – hier
    /// genügt ein kleiner Wert (früher: alle 10.000 Kennungen bei jeder Aktualisierung).
    private func layoutGeneration() -> Int {
        var h = Hasher()
        h.combine(viewport.width)
        h.combine(items.count)
        h.combine(items.first?.id)
        h.combine(items.last?.id)
        return h.finalize()
    }

    private func registerKeyboard() {
        KeyboardFocus.shared.activeList = KeyboardFocus.ListHandle(
            moveSelection: { delta, extend in moveSelection(delta, extend: extend) },
            playSelection: {
                if let first = items.firstIndex(where: { selection.contains($0.id) }) { play(from: first) }
            },
            deleteSelection: { deleteSelected() },
            selectAll: {
                selection = Set(items.map(\.id))
                explicitSelection = true
            },
            selectedUids: { selectedTracks().map(\.uid) }
        )
    }

    private func moveSelection(_ delta: Int, extend: Bool) {
        guard !items.isEmpty else { return }
        let current = anchor ?? items.firstIndex(where: { selection.contains($0.id) }) ?? -1
        let next = min(max(current + delta, 0), items.count - 1)
        if extend {
            selection.insert(items[next].id)
            explicitSelection = true
        } else {
            selection = [items[next].id]
            explicitSelection = false
        }
        anchor = next
    }

    private func selectedTracks() -> [Track] {
        items.filter { selection.contains($0.id) }.map(\.track)
    }

    /// Kontextmenü wirkt auf die Auswahl, wenn der angeklickte Titel dazugehört, sonst nur auf ihn.
    private func targets(for item: TrackListItem) -> [TrackListItem] {
        selection.contains(item.id) ? items.filter { selection.contains($0.id) } : [item]
    }

    private func play(from position: Int) {
        let uids = items.map(\.track.uid)
        player.play(uids: uids, startIndex: position, shuffle: .keep, source: config.source, albumContext: config.albumContext?())
    }

    private func deleteSelected() {
        let targets = items.filter { selection.contains($0.id) }
        guard !targets.isEmpty else { return }
        if let pid = config.playlistID {
            model.removeFromPlaylist(pid, entryIds: targets.compactMap(\.entryId))
        } else {
            RemoveTracksDialog.present(model: model, uids: targets.map(\.track.uid))
        }
    }

    /// Auswahl an die Auswahlleiste melden: ab zwei Titeln oder wenn bewusst gewählt.
    private func publishSelection() {
        let store = LibrarySelectionStore.shared
        let picked = items.filter { selection.contains($0.id) }
        guard picked.count >= 2 || (explicitSelection && !picked.isEmpty) else {
            store.withdraw(owner: owner)
            return
        }
        store.publish(LibrarySelectionInfo(
            owner: owner,
            kind: .tracks,
            count: picked.count,
            uids: picked.map(\.track.uid),
            groups: [],
            names: picked.prefix(3).map(\.track.displayTitle),
            source: picked.count == items.count ? config.source : PlaybackSource(kind: .list, label: "Auswahl"),
            playlistID: config.playlistID,
            entryIds: picked.compactMap(\.entryId),
            clear: {
                selection = []
                explicitSelection = false
            }
        ))
    }

    /// Vorschaubilder: erste Titel auswählen.
    private func applySeed() {
        guard let count = LibrarySelectionSeed.take(.tracks) else { return }
        selection = Set(items.prefix(count).map(\.id))
        explicitSelection = true
    }

    // MARK: Drag & Drop

    private func dragProvider(for item: TrackListItem) -> NSItemProvider {
        let t = targets(for: item)
        return TrackDrag.provider(uids: t.map(\.track.uid), entryIds: t.compactMap(\.entryId))
    }

    private func handleDrop(_ providers: [NSItemProvider], before position: Int) -> Bool {
        guard let pid = config.playlistID else { return false }
        TrackDrag.load(providers) { uids, entryIds in
            let own = Set(items.compactMap(\.entryId))
            if !entryIds.isEmpty && entryIds.allSatisfy({ own.contains($0) }) {
                model.movePlaylistEntries(pid, entryIds: entryIds, to: position)
            } else if !uids.isEmpty {
                model.addToPlaylist(pid, trackUids: uids, at: position)
            }
        }
        dropTarget = nil
        return true
    }

    // MARK: Kontextmenü

    @ViewBuilder
    private func contextMenu(for item: TrackListItem) -> some View {
        let t = targets(for: item)
        let uids = t.map(\.track.uid)
        let single = t.count == 1 ? t.first?.track : nil
        TrackMenuItems(uids: uids, single: single, playlistID: config.playlistID, entryIds: t.compactMap(\.entryId),
                       playAction: { if let p = items.firstIndex(of: t[0]) { play(from: p) } })
    }
}

/// Auswahl und ob sie bewusst getroffen wurde (für `onChange`).
private struct SelectionState: Equatable {
    let ids: Set<Int64>
    let explicit: Bool
}

/// Einträge des Kontextmenüs eines oder mehrerer Titel (Android `TrackContextMenu`, ergänzt um Mac-Funktionen).
struct TrackMenuItems: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var player: PlayerService
    let uids: [Int64]
    let single: Track?
    var playlistID: Int64? = nil
    var entryIds: [Int64] = []
    var playAction: (() -> Void)? = nil

    var body: some View {
        let allFavorite = uids.allSatisfy { model.isFavorite($0) }
        // In Gruppen: höchstens 10 direkte Elemente je ViewBuilder unter macOS 13
        Group {
            Button(single != nil ? "Wiedergeben" : "\(Formatting.tracks(uids.count)) wiedergeben") {
                if let playAction {
                    playAction()
                } else {
                    player.play(uids: uids, startIndex: 0, shuffle: .off, source: PlaybackSource(kind: .singleTrack, label: single?.displayTitle ?? "Auswahl"))
                }
            }
            if playAction != nil {
                Button(single != nil ? "Nur diesen Titel wiedergeben" : "Nur diese Titel wiedergeben") {
                    player.play(uids: uids, startIndex: 0, shuffle: .off, source: PlaybackSource(kind: .singleTrack, label: single?.displayTitle ?? "Auswahl"))
                }
            }
            Button("Als Nächstes spielen") { player.playNext(uids: uids) }
            Button("Zur Warteschlange") { player.addToQueue(uids: uids) }
            Divider()
            PlaylistSubmenu(uids: uids)
            Button(allFavorite ? "Aus Favoriten entfernen" : "Zu Favoriten hinzufügen") {
                model.setFavorite(uids, !allFavorite)
            }
            ShuffleTrackMenuItem(uids: uids)
        }
        Group {
            if let single {
                Divider()
                Button("Album öffnen") { model.openAlbum(of: single) }
                    .disabled(single.album == nil)
                if let artist = single.artists.first {
                    Button("Interpret öffnen") { model.openArtist(named: artist) }
                }
            }
            Divider()
            Button(single != nil ? "Informationen bearbeiten …" : "Informationen bearbeiten (\(Formatting.tracks(uids.count))) …") { model.showInfo(uids) }
            // Audio Studio (2.2): nur bei genau einem Titel
            if let single {
                Button("Titel bearbeiten …") {
                    model.studio.openTrackEditor(single.uid)
                    model.openStudio()
                }
                .disabled(!single.available)
                Button("Im Studio schneiden …") {
                    model.studio.openLibraryTrack(single.uid)
                    model.openStudio()
                }
                .disabled(!single.available)
            }
            Button("Metadaten kopieren") { model.metadata.copyMetadata(from: uids.first) }
                .disabled(uids.count != 1)
            Button("Metadaten einfügen …") { model.metadata.pasteMetadata(to: uids) }
                .disabled(!model.metadata.hasClipboard)
        }
        Group {
            Button("Im Finder zeigen") {
                let urls = model.tracks(uids).map { URL(fileURLWithPath: $0.path) }
                NSWorkspace.shared.activateFileViewerSelecting(urls)
            }
            if uids.count > 1 {
                Button("Als Album zusammenfassen …") { MergeAlbumDialog.present(model: model, uids: uids) }
            }
            if let pid = playlistID, !entryIds.isEmpty {
                Divider()
                Button("Aus dieser Playlist entfernen") { model.removeFromPlaylist(pid, entryIds: entryIds) }
            }
            Divider()
            Button(single != nil ? "Titel löschen …" : "\(Formatting.tracks(uids.count)) löschen …") {
                RemoveTracksDialog.present(model: model, uids: uids)
            }
        }
    }
}

/// Eine Zeile der Titelliste (Android `TrackRow`) – bewusst ohne Karte und ohne Tabellenraster:
/// Cover, Titel, Interpret · Album (bei breitem Fenster Album als eigene Spalte), rechtsbündige Spieldauer
/// mit gleich breiten Ziffern, zurückhaltendes Herz. Ein reiner Wert ohne Umgebungsobjekte.
struct TrackRowView: View, Equatable {
    @Environment(\.musicColors) private var colors
    let track: Track
    let position: Int
    let style: TrackRowStyle
    let trailing: String?
    let selected: Bool
    let current: Bool
    let playing: Bool
    let favorite: Bool
    var dropAbove: Bool = false
    /// 2.7: von der Zufallswiedergabe ausgeschlossen (einzeln oder über das Album).
    var shuffleExcluded: Bool = false
    let toggleFavorite: () -> Void
    @State private var hover = false

    static func == (a: TrackRowView, b: TrackRowView) -> Bool {
        a.track == b.track && a.position == b.position && a.style == b.style && a.trailing == b.trailing && a.selected == b.selected
            && a.current == b.current && a.playing == b.playing && a.favorite == b.favorite && a.dropAbove == b.dropAbove
            && a.shuffleExcluded == b.shuffleExcluded
    }

    var body: some View {
        let textStart: CGFloat = style.showArtwork ? Metrics.trackArtwork + 12 : (style.numbering != .none ? 38 : 0)
        HStack(spacing: 0) {
            leading
            texts
                .frame(maxWidth: .infinity, alignment: .leading)
            columns
            trailingItems
        }
        .padding(.leading, 6)
        .padding(.trailing, 2)
        .frame(height: style.showArtwork ? Metrics.trackRowHeight : 44)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(selected ? colors.selectionFill : (hover ? colors.textPrimary.opacity(colors.dark ? 0.045 : 0.035) : .clear))
        )
        .overlay(alignment: .bottom) {
            if !selected { Hairline(leading: textStart + 6) }
        }
        .overlay(alignment: .top) {
            if dropAbove {
                Capsule().fill(colors.accent).frame(height: 2.5).padding(.horizontal, 4)
            }
        }
        .onHover { hover = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(track.displayTitle), \(subtitle)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder
    private var leading: some View {
        if !style.showArtwork, style.numbering != .none {
            ZStack {
                if current {
                    NowPlayingBars(playing: playing)
                } else {
                    Text(numberText)
                        .textStyle(Typo.duration)
                        .monospacedDigit()
                        .foregroundColor(colors.textTertiary)
                }
            }
            .frame(width: 30)
            Spacer().frame(width: 8)
        }
        if style.showArtwork {
            ZStack {
                TrackArtwork(track: track, size: .small, cornerRadius: Radius.artworkSmall)
                if current {
                    RoundedRectangle(cornerRadius: Radius.artworkSmall, style: .continuous)
                        .fill(Color.black.opacity(0.38))
                    NowPlayingBars(playing: playing, color: .white)
                }
            }
            .frame(width: Metrics.trackArtwork, height: Metrics.trackArtwork)
            Spacer().frame(width: 12)
        }
    }

    private var texts: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(track.displayTitle)
                .font(Typo.inter(Typo.bodyLarge.size, current ? .semibold : .medium))
                .tracking(Typo.bodyLarge.tracking)
                .foregroundColor(current ? colors.accentText : (track.available ? colors.textPrimary : colors.textTertiary))
                .lineLimit(1)
            Text(subtitle)
                .textStyle(Typo.bodySmall)
                .foregroundColor(colors.textSecondary)
                .lineLimit(1)
        }
    }

    @ViewBuilder
    private var columns: some View {
        if let width = style.albumColumnWidth, style.showAlbum {
            Text(track.album ?? "")
                .textStyle(Typo.bodySmall)
                .foregroundColor(colors.textSecondary)
                .lineLimit(1)
                .frame(width: width, alignment: .leading)
                .padding(.leading, 12)
        }
        if style.showDetails, let meta = metaText {
            Text(meta)
                .textStyle(Typo.labelMedium)
                .foregroundColor(colors.textTertiary)
                .lineLimit(1)
                .frame(width: 130, alignment: .trailing)
                .padding(.leading, 8)
        }
    }

    @ViewBuilder
    private var trailingItems: some View {
        if !track.available {
            Text("nicht verfügbar")
                .textStyle(Typo.labelSmall)
                .foregroundColor(colors.textTertiary)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(Capsule().fill(colors.fieldFill))
                .padding(.leading, 8)
        }
        if shuffleExcluded {
            ShuffleExcludedMark(size: 13)
                .padding(.leading, 8)
        }
        if let trailing {
            Text(trailing)
                .textStyle(Typo.duration)
                .monospacedDigit()
                .foregroundColor(colors.accentText)
                .padding(.leading, 10)
        }
        if track.durationMs > 0 {
            Text(Formatting.duration(track.durationMs))
                .textStyle(Typo.duration)
                .monospacedDigit()
                .foregroundColor(colors.textTertiary)
                .frame(minWidth: 52, alignment: .trailing)
        }
        HeartButton(favorite: favorite, iconSize: 15, touch: 30, subject: "„\(track.displayTitle)“", toggle: toggleFavorite)
            .opacity(favorite || hover || selected ? 1 : 0.55)
            .padding(.leading, 4)
    }

    private var numberText: String {
        switch style.numbering {
        case .trackNumber: return track.trackNumber.map { String($0) } ?? "–"
        case .position: return "\(position + 1)"
        case .none: return ""
        }
    }

    private var subtitle: String {
        var parts: [String] = [track.artistText ?? "Unbekannter Interpret"]
        if style.showAlbum, style.albumColumnWidth == nil, let album = track.album { parts.append(album) }
        return parts.joined(separator: " · ")
    }

    private var metaText: String? {
        let parts: [String?] = [track.year.map { String($0) }, track.genres.first]
        let joined = parts.compactMap { $0 }.joined(separator: " · ")
        return joined.isEmpty ? nil : joined
    }
}
