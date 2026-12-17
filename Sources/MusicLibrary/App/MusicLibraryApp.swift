import SwiftUI
import AppKit
import MLCore
import MLStore
import MLStudio

@main
struct MusicLibraryApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model: AppModel = AppDelegate.makeModel()

    init() {
        // Vorschau- und Messmodus (Build-Pipeline): Hänger des Hauptthreads aufzeichnen
        if SnapshotRunner.isRequested { HangWatchdog.start(outputDirectory: SnapshotRunner.outputDirectory) }
        if Benchmark.isRequested { HangWatchdog.start(outputDirectory: Benchmark.outputDirectory) }
    }

    var body: some Scene {
        WindowGroup("Music Library", id: "main") {
            ThemedRoot(model: model) {
                MainWindow()
                    .frame(minWidth: 900, minHeight: 620)
                    .background(WindowRegistrar())
            }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1280, height: 840)
        .commands { AppCommands(model: model) }

        Window("Informationen", id: "editor") {
            ThemedRoot(model: model) { EditorWindowRoot() }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 780, height: 780)

        Window("Mini-Player", id: "mini") {
            ThemedRoot(model: model) { MiniPlayerWindow() }
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)

        Window("Equalizer", id: "equalizer") {
            ThemedRoot(model: model) { EqualizerWindow() }
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)

        // Eigenes Fenster statt `Settings`-Szene: lässt sich auf macOS 13 bis 26 gleich zuverlässig öffnen
        // (Zahnrad, ⌘, und Menü „Music Library → Einstellungen …“).
        Window("Einstellungen", id: SettingsWindow.id) {
            ThemedRoot(model: model) { SettingsView() }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 860, height: 680)

        MenuBarExtra(isInserted: Binding(get: { model.settings.showMenuBarPlayer },
                                         set: { v in if model.settings.showMenuBarPlayer != v { model.settings.showMenuBarPlayer = v } })) {
            ThemedRoot(model: model) { MenuBarPlayer() }
        } label: {
            Image(nsImage: NSImage.icon("vinyl", size: 16))
        }
        .menuBarExtraStyle(.window)
    }
}

/// Setzt Farbsatz, Erscheinungsbild (Hell/Dunkel/System) und Umgebungsobjekte für jedes Fenster.
struct ThemedRoot<Content: View>: View {
    @ObservedObject var model: AppModel
    @ViewBuilder var content: () -> Content

    var body: some View {
        content()
            .environmentObject(model)
            .environmentObject(model.player)
            .environmentObject(model.metadata)
            .environmentObject(model.visualizer)
            .musicTheme(glass: model.settings.glassEffects)
            .environment(\.performanceMode, model.settings.reduceTransparency)
            .environment(\.continuousMotion, model.settings.animationLevel != .off && !SystemMotion.reduce)
            .transaction { t in
                // Einstellung „Animationen: Aus“ – alle Übergänge sofort
                if model.settings.animationLevel == .off {
                    t.animation = nil
                    t.disablesAnimations = true
                }
            }
            .preferredColorScheme(model.settings.themeMode == .system ? nil : (model.settings.themeMode == .dark ? .dark : .light))
    }
}

/// Meldet die Fenster-Öffner (openWindow) an den `WindowRouter`, damit Menüs und Tastatur Fenster öffnen können.
private struct WindowRegistrar: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Color.clear
            .onAppear {
                WindowRouter.shared.openEditorAction = { openWindow(id: "editor") }
                WindowRouter.shared.openMiniPlayerAction = { openWindow(id: "mini") }
                WindowRouter.shared.openEqualizerAction = { openWindow(id: "equalizer") }
                WindowRouter.shared.openSettingsAction = { openWindow(id: SettingsWindow.id) }
            }
    }
}

// MARK: - App-Delegate

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var keyMonitor: Any?
    private var gestureMonitor: Any?

    /// Erzeugt den App-Zustand (Datenbank in „Application Support/Music Library“).
    @MainActor
    static func makeModel() -> AppModel {
        if let existing = AppModel.shared { return existing }
        if SnapshotRunner.isRequested {
            return SnapshotRunner.makeDemoModel()
        }
        if HoerspielE2E.isRequested {
            return HoerspielE2E.makeModel()
        }
        if Benchmark.isRequested {
            return Benchmark.makeModel()
        }
        let fm = FileManager.default
        let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("Music Library", isDirectory: true)
        try? fm.createDirectory(at: support, withIntermediateDirectories: true)
        let dbURL = support.appendingPathComponent("Library.sqlite")
        do {
            let store = try LibraryStore(path: dbURL.path)
            // (SQLiteError hat keinen öffentlichen Initialisierer – daher ein Foundation-Fehler)
            if store.integrityCheck() != "ok" { throw CocoaError(.fileReadCorruptFile) }
            return AppModel(store: store)
        } catch {
            // Beschädigte Datenbank: beiseitelegen (nicht löschen) und neu beginnen
            let broken = support.appendingPathComponent("Library-defekt-\(Int(Date().timeIntervalSince1970)).sqlite")
            try? fm.moveItem(at: dbURL, to: broken)
            let store = (try? LibraryStore(path: dbURL.path)) ?? (try! LibraryStore.inMemory())
            let model = AppModel(store: store)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                model.toast("Die Bibliotheksdatenbank war beschädigt und wurde neu angelegt. Die alte Datei liegt unter „\(broken.lastPathComponent)“.", isError: true)
            }
            return model
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task { @MainActor in
            // Cover im Farbraum des Bildschirms vorbereiten (spart Umrechnungen beim Zeichnen)
            ArtworkStore.shared.updateDisplayColorSpace()
            NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { _ in
                Task { @MainActor in ArtworkStore.shared.updateDisplayColorSpace() }
            }
            let model = AppDelegate.makeModel()
            if SnapshotRunner.isRequested {
                SnapshotRunner.run(model: model)
                return
            }
            if HoerspielE2E.isRequested {
                HoerspielE2E.run(model: model)
                return
            }
            if Benchmark.isRequested {
                Benchmark.run(model: model)
                return
            }
            model.reloadLibrary()
            model.library.start()
            model.metadata.cleanupBackups(days: model.settings.backupRetentionDays)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { model.player.restoreState() }
            self.installKeyMonitor(model: model)
            self.installGestureMonitor(model: model)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            for w in sender.windows where w.identifier?.rawValue.hasPrefix("main") == true || w.title == "Music Library" {
                w.makeKeyAndOrderFront(nil)
                return false
            }
        }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        AppModel.shared?.flushSettings()
        AppModel.shared?.player.shutdown()
    }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu()
        guard let player = AppModel.shared?.player else { return menu }
        if let t = player.current {
            let title = NSMenuItem(title: "\(t.displayTitle) – \(t.artistText ?? "")", action: nil, keyEquivalent: "")
            title.isEnabled = false
            menu.addItem(title)
            menu.addItem(.separator())
        }
        menu.addItem(DockAction(title: player.isPlaying ? "Pause" : "Abspielen") { player.togglePlay() }.item)
        menu.addItem(DockAction(title: "Nächster Titel") { player.next() }.item)
        menu.addItem(DockAction(title: "Vorheriger Titel") { player.previous() }.item)
        return menu
    }

    /// Trackpad und Maus: Wischen nach rechts (Systemeinstellung „Zwischen Seiten blättern“ mit drei Fingern)
    /// bzw. Maustaste „Zurück“ → eine Ebene zurück (Detailansicht → Übersicht, Player → Bibliothek);
    /// Wischen nach links öffnet den Player, Wischen nach oben/unten öffnet bzw. schließt ihn.
    @MainActor
    private func installGestureMonitor(model: AppModel) {
        gestureMonitor = NSEvent.addLocalMonitorForEvents(matching: [.swipe, .otherMouseDown]) { event in
            guard let window = event.window, window.isKeyWindow, window === MainWindowRef.window else { return event }
            switch event.type {
            case .otherMouseDown where event.buttonNumber == 3: // Maustaste „Zurück“
                return model.back() ? nil : event
            // NSEvent-Wischgesten: deltaX < 0 = nach rechts, > 0 = nach links; deltaY > 0 = nach oben, < 0 = nach unten
            case .swipe where abs(event.deltaX) > abs(event.deltaY):
                if event.deltaX < 0 { return model.back() ? nil : event }   // nach rechts wischen = zurück
                if model.player.current != nil && !model.playerOpen { model.playerOpen = true; return nil }
            case .swipe where event.deltaY != 0:
                if event.deltaY > 0, model.player.current != nil, !model.playerOpen { model.playerOpen = true; return nil }
                if event.deltaY < 0, model.playerOpen { model.playerOpen = false; return nil }
            default:
                break
            }
            return event
        }
    }

    /// Tastaturbedienung außerhalb von Textfeldern (Leertaste, Eingabe, Pfeile, Löschen, ⌘A, Esc).
    @MainActor
    private func installKeyMonitor(model: AppModel) {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            // Das Visualizer-Vollbild hat eigene Tasten (Esc, Pfeile, Leertaste)
            if event.window?.identifier == VisualizerWindowController.windowIdentifier { return event }
            // In Textfeldern bleibt alles beim Alten
            if let responder = event.window?.firstResponder, responder is NSText || responder is NSTextView { return event }
            guard event.window?.isKeyWindow == true else { return event }
            // v2.1: Dialoge (Löschen, „Als Album zusammenfassen“) bekommen ihre Tasten selbst – auch Leertaste/Eingabe
            if event.window?.isSheet == true || event.window?.attachedSheet != nil { return event }
            // Pfeiltasten tragen zusätzlich .numericPad/.function – für den Vergleich entfernen
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.numericPad, .function])
            // In „Hinzufügen“ und im Studio sind die Listen der Bibliothek nicht sichtbar: Eingabe, Löschen, Pfeile und ⌘A gehen nicht an sie
            let list = model.studioOpen && !model.playerOpen ? nil : KeyboardFocus.shared.activeList
            // Leertaste steuert das Vorhören (nicht den Hauptplayer), I/O setzen Start/Ende am Abspielkopf
            if !model.playerOpen && flags.isEmpty, let studio = model.activeStudio, studio.waveform != nil {
                switch event.keyCode {
                case 49: // Leertaste
                    studio.togglePreview()
                    return nil
                case 34: // I
                    studio.setSelection(start: studio.playback.playhead, end: studio.shownSelection.end)
                    return nil
                case 31: // O
                    studio.setSelection(start: studio.shownSelection.start, end: studio.playback.playhead)
                    return nil
                default:
                    break
                }
            }
            // 2.8: Schnitt-Tasten (B, Entfernen, Esc, ⌘Z/⇧⌘Z, ←/→, Komma/Punkt)
            if !model.playerOpen, let studio = model.activeStudio, studio.waveform != nil, !studio.needsPreparation,
               Self.handleCutKey(event, flags: flags, studio: studio) {
                return nil
            }
            switch event.keyCode {
            case 49 where flags.isEmpty: // Leertaste
                model.player.togglePlay()
                return nil
            case 36 where flags.isEmpty, 76 where flags.isEmpty: // Eingabe
                if let list { list.playSelection(); return nil }
            case 51 where flags.isEmpty || flags == .command, 117 where flags.isEmpty: // Löschen
                if let list { list.deleteSelection(); return nil }
            case 126 where flags.isEmpty || flags == .shift: // ↑
                if let list { list.moveSelection(-1, flags.contains(.shift)); return nil }
            case 125 where flags.isEmpty || flags == .shift: // ↓
                if let list { list.moveSelection(1, flags.contains(.shift)); return nil }
            case 0 where flags == .command: // ⌘A
                if let list { list.selectAll(); return nil }
            case 34 where flags == .command: // ⌘I
                let uids = list?.selectedUids() ?? []
                if !uids.isEmpty { model.showInfo(uids) } else if let c = model.player.current { model.showInfo([c.uid]) }
                return nil
            case 53: // Esc
                if model.playerOpen { model.playerOpen = false; return nil }
                if model.sidePanel != nil { model.sidePanel = nil; return nil }
            default:
                break
            }
            return event
        }
    }
}

extension AppDelegate {
    /// Tasten der Schnitt-Timeline. Buchstaben und Satzzeichen nach dem Zeichen (nicht der Tastenposition), damit
    /// ⌘Z auch mit deutscher Tastatur passt.
    @MainActor
    static func handleCutKey(_ event: NSEvent, flags: NSEvent.ModifierFlags, studio: StudioModel) -> Bool {
        let char = event.charactersIgnoringModifiers?.lowercased() ?? ""
        // 2.8.1: offene Abfrage nach zwei Schnittpunkten – Eingabe = Ja, Esc = Nein
        if studio.cutPairPrompt != nil, flags.isEmpty {
            switch event.keyCode {
            case 36, 76:
                studio.answerCutPairPrompt(select: true)
                return true
            case 53:
                studio.answerCutPairPrompt(select: false)
                return true
            default:
                break
            }
        }
        switch event.keyCode {
        case 51, 117: // Löschen: markierte Bereiche entfernen
            guard flags.isEmpty, !studio.marks.isEmpty else { return false }
            studio.removeMarked()
            return true
        case 53: // Esc: Markierungen aufheben
            guard flags.isEmpty, !studio.marks.isEmpty else { return false }
            studio.clearMarks()
            return true
        case 123, 124: // ← / →: Abspielkopf 1 s (⇧ 10 s, ⌥ 10 ms)
            let sign: Double = event.keyCode == 123 ? -1 : 1
            switch flags {
            case []: studio.nudgePlayhead(by: sign)
            case .shift: studio.nudgePlayhead(by: sign * 10)
            case .option: studio.nudgePlayhead(by: sign * 0.01)
            default: return false
            }
            return true
        default:
            break
        }
        switch (char, flags) {
        case ("b", []):
            studio.addCutMarkerAtPlayhead()
            return true
        case ("z", .command):
            guard studio.canUndoCut else { return false }
            studio.undoCut()
            return true
        case ("z", [.command, .shift]):
            guard studio.canRedoCut else { return false }
            studio.redoCut()
            return true
        case (",", []):
            studio.jumpToPreviousBoundary()
            return true
        case (".", []):
            studio.jumpToNextBoundary()
            return true
        default:
            return false
        }
    }
}

/// Kleine Hilfe für Dock-Menüeinträge mit Closure.
@MainActor
final class DockAction: NSObject {
    let item: NSMenuItem
    private let action: () -> Void
    private static var retained: [DockAction] = []

    init(title: String, action: @escaping () -> Void) {
        self.action = action
        self.item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        super.init()
        item.target = self
        item.action = #selector(run)
        DockAction.retained.append(self)
        if DockAction.retained.count > 30 { DockAction.retained.removeFirst(10) }
    }

    @objc private func run() { action() }
}

// MARK: - Menüs

struct AppCommands: Commands {
    @ObservedObject var model: AppModel

    var body: some Commands {
        CommandGroup(replacing: .appSettings) {
            Button("Einstellungen …") { WindowRouter.shared.openSettings() }
                .keyboardShortcut(",", modifiers: .command)
        }
        CommandGroup(replacing: .newItem) {
            Button("Neue Playlist …") { NewPlaylistDialog.present(model: model, trackUids: []) }
                .keyboardShortcut("n", modifiers: .command)
            Button("Musikordner hinzufügen …") { model.library.chooseFolders() }
                .keyboardShortcut("o", modifiers: [.command, .shift])
            Divider()
            Button("Bibliothek neu einlesen") { model.library.rescan(reason: "Menü") }
                .keyboardShortcut("r", modifiers: .command)
        }
        CommandGroup(after: .undoRedo) {
            Divider()
            Button("Letzte Metadaten-Änderung widerrufen") { model.metadata.undoLast() }
                .keyboardShortcut("z", modifiers: [.command, .option])
                .disabled(!model.metadata.canUndo)
        }
        CommandGroup(after: .textEditing) {
            Button("Suchen") { model.searchFocusRequest += 1 }
                .keyboardShortcut("f", modifiers: .command)
        }
        CommandMenu("Darstellung") {
            ForEach(LibrarySection.allCases, id: \.self) { s in
                Button(s.label) { model.playerOpen = false; model.select(s) }
                    .keyboardShortcut(KeyEquivalent(s.shortcutDigit), modifiers: .command)
            }
            Divider()
            Button(model.playerOpen ? "Player schließen" : "Player öffnen") { model.playerOpen.toggle() }
                .keyboardShortcut("f", modifiers: [.command, .shift])
                .disabled(model.player.current == nil)
            Button("Warteschlange") { model.sidePanel = model.sidePanel == .queue ? nil : .queue }
                .keyboardShortcut("u", modifiers: [.command, .option])
            Button("Liedtext") { model.sidePanel = model.sidePanel == .lyrics ? nil : .lyrics }
                .keyboardShortcut("l", modifiers: .command)
            Divider()
            Button("Mini-Player") { WindowRouter.shared.openMiniPlayer() }
                .keyboardShortcut("m", modifiers: [.command, .option])
            Button("Equalizer") { WindowRouter.shared.openEqualizer() }
                .keyboardShortcut("e", modifiers: [.command, .option])
            VisualizerMenu(model: model, visualizer: model.visualizer)
            Divider()
            Button("Zurück") { model.back() }
                .keyboardShortcut("[", modifiers: .command)
        }
        // Gruppen: ViewBuilder erlaubt bei Zielsystem macOS 13 höchstens 10 direkte Elemente je Block.
        CommandMenu("Steuerung") {
            Group {
                Button(model.player.isPlaying ? "Pause (Leertaste)" : "Abspielen (Leertaste)") { model.player.togglePlay() }
                Button("Nächster Titel") { model.player.next() }
                    .keyboardShortcut(.rightArrow, modifiers: .command)
                Button("Vorheriger Titel") { model.player.previous() }
                    .keyboardShortcut(.leftArrow, modifiers: .command)
                Button("\(model.settings.skipSeconds) Sekunden vor") { model.player.skipForward() }
                    .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
                Button("\(model.settings.skipSeconds) Sekunden zurück") { model.player.skipBackward() }
                    .keyboardShortcut(.leftArrow, modifiers: [.command, .option])
            }
            Divider()
            Group {
                Button("Lauter") { adjustVolume(0.05) }
                    .keyboardShortcut(.upArrow, modifiers: .command)
                Button("Leiser") { adjustVolume(-0.05) }
                    .keyboardShortcut(.downArrow, modifiers: .command)
            }
            Divider()
            Button(model.player.shuffleEnabled ? "Zufallswiedergabe aus" : "Zufallswiedergabe an") { model.player.toggleShuffle() }
                .keyboardShortcut("s", modifiers: [.command, .option])
            Menu("Wiederholen") {
                ForEach(RepeatSetting.allCases, id: \.self) { r in
                    Button((model.player.repeatMode == r ? "✓ " : "") + r.label) { model.player.setRepeat(r) }
                }
            }
            Menu("Sleep-Timer") {
                ForEach(SleepTimerLogic.presetMinutes, id: \.self) { m in
                    Button("\(m) Minuten") { model.player.startSleepTimer(minutes: m) }
                }
                Button("Am Ende des Titels") { model.player.sleepAtEndOfTrack() }
                Divider()
                Button("Ausschalten") { model.player.cancelSleepTimer() }
                    .disabled(model.player.sleepTimer == nil)
            }
            Divider()
            Button("Aktuellen Titel zu Favoriten") {
                if let c = model.player.current { model.toggleFavorite([c.uid]) }
            }
            .keyboardShortcut("l", modifiers: [.command, .shift])
            .disabled(model.player.current == nil)
            Button("Informationen …") {
                let uids = KeyboardFocus.shared.activeList?.selectedUids() ?? []
                if !uids.isEmpty { model.showInfo(uids) } else if let c = model.player.current { model.showInfo([c.uid]) }
            }
            .keyboardShortcut("i", modifiers: .command)
        }
        StudioCommands(model: model, adder: model.addStudio, studio: model.studio)
    }

    @MainActor
    private func adjustVolume(_ delta: Float) {
        let v = min(AudioEffectsSettings.maxVolume, max(0, model.player.liveVolume + delta))
        model.player.setLiveVolume(v)
        model.settings.effects.volume = model.player.liveVolume   // auf die Höchstlautstärke begrenzt
    }
}

/// Menü „Studio“ (2.4/2.5): Studio (⌘7), KI-Musik (⌘8) und „Hinzufügen“ (⌘9) öffnen, Quelle wählen, Vorhören, Auswahl, Werkzeuge.
/// Vorhören und Auswahl wirken auf den gerade offenen Bereich.
struct StudioCommands: Commands {
    @ObservedObject var model: AppModel
    @ObservedObject var adder: StudioModel
    @ObservedObject var studio: StudioModel

    var body: some Commands {
        CommandMenu("Studio") {
            Button("Studio öffnen") { model.open(.studio) }
                .keyboardShortcut("7", modifiers: .command)
            Button("KI-Musik öffnen") { model.open(.ai) }
                .keyboardShortcut("8", modifiers: .command)
            Button("Hinzufügen öffnen") { model.open(.add) }
                .keyboardShortcut("9", modifiers: .command)
            Button("KI-Hörbücher öffnen") { model.open(.audiobooks) }
                .keyboardShortcut("0", modifiers: .command)
            Divider()
            Group {
                Button("Datei öffnen …") {
                    model.open(.add)
                    adder.chooseFiles()
                }
                Button("Adresse aus der Zwischenablage einfügen") {
                    model.open(.add)
                    adder.pasteFromClipboard()
                }
                Button(model.workspace == .studio ? "Titel schließen" : "Quelle schließen") { active?.clearSource() }
                    .disabled(active?.source == nil)
            }
            Divider()
            Group {
                Button("Vorhören / Pause (Leertaste)") { active?.togglePreview() }
                    .disabled(active?.waveform == nil)
                Button("Auswahl von Anfang an vorhören") { active?.previewSelection() }
                    .disabled(active?.waveform == nil)
                Button("Ganze Datei auswählen") { active?.selectAll() }
                    .disabled(active?.source == nil)
                Button("Auf die Auswahl zoomen") { active?.zoomToSelection() }
                    .disabled(active?.waveform == nil || active?.exportWholeFile != false)
            }
            Divider()
            Group {
                Button("Schnitt am Abspielkopf setzen (B)") { active?.addCutMarkerAtPlayhead() }
                    .disabled(active?.waveform == nil)
                Button("Markierte Bereiche entfernen (⌫)") { active?.removeMarked() }
                    .disabled(active?.marks.isEmpty ?? true)
                Button("Nur Markierung behalten") { active?.keepMarked() }
                    .disabled(active?.marks.isEmpty ?? true)
                Button("Schnitt rückgängig (⌘Z)") { active?.undoCut() }
                    .disabled(!(active?.canUndoCut ?? false))
                Button("Schnitt wiederherstellen (⇧⌘Z)") { active?.redoCut() }
                    .disabled(!(active?.canRedoCut ?? false))
                Button("Alle entfernten Bereiche wiederherstellen") { active?.restoreAllRemoved() }
                    .disabled(active?.removedRanges.isEmpty ?? true)
                Button("Schnitt zurücksetzen") { active?.resetCuts() }
                    .disabled(active?.cutIsPristine ?? true)
            }
            Divider()
            Button("Werkzeuge für Internet-Quellen …") {
                model.open(.add)
                StudioToolsSheet.present()
            }
        }
    }

    /// Modell des offenen Bereichs (nil in der Bibliothek).
    private var active: StudioModel? {
        switch model.workspace {
        case .library: return nil
        case .add: return adder
        case .studio: return studio
        case .ai, .audiobooks: return nil
        }
    }
}
