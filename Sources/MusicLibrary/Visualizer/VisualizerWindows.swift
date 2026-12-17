import SwiftUI
import AppKit
import MLCore
import MLVisualizer

/// Echtes Vollbild des Music Visualizers (2.8.1): ein eigenes Fenster, das nur für das macOS-Vollbild existiert –
/// mit eigenem Space, ausgeblendeter Menüleiste und Dock. Es öffnet sich genau dort, wo das Visualizer-Fenster im
/// Hauptfenster liegt, und kehrt beim Verlassen dorthin zurück; danach wird es geschlossen und das Fenster im
/// Hauptfenster übernimmt wieder. Esc, die Schaltfläche, das grüne Ampellicht oder Mission Control führen zurück.
@MainActor
final class VisualizerWindowController: NSObject, NSWindowDelegate, VisualizerWindowHosting {
    private weak var model: AppModel?
    private var window: NSWindow?
    private var closingProgrammatically = false
    /// Nach dem Verlassen des Vollbilds schließen (immer – das Fenster gibt es nur für das Vollbild).
    private var exiting = false
    /// Ausschalten während des Übergangs ins Vollbild: danach gleich wieder verlassen.
    private var pendingDismiss = false
    private var keyMonitor: Any?

    /// Kennung des Vollbild-Fensters (die Tastatur der App lässt es in Ruhe).
    static let windowIdentifier = NSUserInterfaceItemIdentifier("MusicVisualizer")

    init(model: AppModel) {
        self.model = model
        super.init()
    }

    private var isFullscreen: Bool { window?.styleMask.contains(.fullScreen) ?? false }

    private func makeWindow() -> NSWindow {
        if let window { return window }
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 360),
                         styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
                         backing: .buffered, defer: false)
        w.title = "Visualizer"
        w.identifier = Self.windowIdentifier
        w.titleVisibility = .hidden
        w.titlebarAppearsTransparent = true
        w.isReleasedWhenClosed = false
        w.minSize = NSSize(width: 300, height: 190)
        w.collectionBehavior = [.fullScreenPrimary, .managed]
        w.backgroundColor = .black
        w.tabbingMode = .disallowed
        w.animationBehavior = .none
        w.delegate = self
        if let model {
            let root = ThemedRoot(model: model) { VisualizerSurface() }
            let host = NSHostingView(rootView: root)
            host.sizingOptions = []
            w.contentView = host
        }
        window = w
        installKeyMonitor()
        return w
    }

    /// Bildschirmrechteck des Fensters im Hauptfenster (Ausgangspunkt der Animation) – sonst mittig auf dessen
    /// Bildschirm.
    private func startFrame(from rect: CGRect?) -> NSRect {
        if let rect, rect.width > 40, rect.height > 40, let main = MainWindowRef.window, let content = main.contentView {
            let local = NSRect(x: rect.minX, y: content.bounds.height - rect.maxY, width: rect.width, height: rect.height)
            return main.convertToScreen(content.convert(local, to: nil))
        }
        let screen = MainWindowRef.window?.screen ?? NSScreen.main
        let f = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        return NSRect(x: f.midX - 300, y: f.midY - 180, width: 600, height: 360)
    }

    // MARK: VisualizerWindowHosting

    func showFullscreen(from rect: CGRect?) {
        let w = makeWindow()
        exiting = false
        pendingDismiss = false
        guard !isFullscreen else { return }
        if !w.isVisible { w.setFrame(startFrame(from: rect), display: false) }
        w.alphaValue = 1
        w.makeKeyAndOrderFront(nil)
        w.toggleFullScreen(nil)
    }

    func leaveFullscreen() {
        guard let w = window else { return }
        if isFullscreen {
            exiting = true
            w.toggleFullScreen(nil)
        } else if w.isVisible {
            // Noch im Übergang ins Vollbild: nach dem Ankommen gleich wieder verlassen
            pendingDismiss = true
        }
    }

    func dismissAll() {
        leaveFullscreen()
    }

    private func closeWindow() {
        guard let w = window, w.isVisible else { return }
        closingProgrammatically = true
        w.close()
        closingProgrammatically = false
    }

    // MARK: NSWindowDelegate

    func windowWillClose(_ notification: Notification) {
        guard !closingProgrammatically else { return }
        model?.visualizer.windowDidClose()
    }

    func windowDidEnterFullScreen(_ notification: Notification) {
        if pendingDismiss || model?.visualizer.isOn != true || model?.visualizer.presentedMode != .fullscreen {
            pendingDismiss = false
            exiting = true
            window?.toggleFullScreen(nil)
            return
        }
        model?.visualizer.windowDidEnterFullscreen()
    }

    func windowDidFailToEnterFullScreen(_ window: NSWindow) {
        closeWindow()
        model?.visualizer.windowDidExitFullscreen()
    }

    func windowDidExitFullScreen(_ notification: Notification) {
        NSCursor.setHiddenUntilMouseMoves(false)
        exiting = false
        // Zurück ins Fenster im Hauptfenster (beim Verlassen über das grüne Ampellicht bzw. Mission Control meldet
        // erst dies den Wechsel), dann dieses Fenster schließen
        model?.visualizer.windowDidExitFullscreen()
        closeWindow()
        MainWindowRef.window?.makeKeyAndOrderFront(nil)
    }

    // MARK: Tasten im Vollbild

    /// Esc beendet das Vollbild, ←/→ wechseln das Theme, Leertaste spielt bzw. pausiert.
    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let w = self.window, event.window === w, let model = self.model else { return event }
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.numericPad, .function])
            guard flags.isEmpty else { return event }
            switch event.keyCode {
            case 53: // Esc
                model.visualizer.exitFullscreen()
                return nil
            case 123: // ←
                model.visualizer.cycleTheme(-1)
                return nil
            case 124: // →
                model.visualizer.cycleTheme(1)
                return nil
            case 49: // Leertaste
                model.player.togglePlay()
                return nil
            default:
                return event
            }
        }
    }
}

/// Menü „Darstellung“: Visualizer ein/aus (⌥⌘V), Theme, Darstellung und Vollbild (⇧⌥⌘V).
struct VisualizerMenu: View {
    @ObservedObject var model: AppModel
    @ObservedObject var visualizer: MusicVisualizer

    var body: some View {
        Divider()
        Button(visualizer.isOn ? "Visualizer ausschalten" : "Visualizer einschalten") { visualizer.toggle() }
            .keyboardShortcut("v", modifiers: [.command, .option])
        Menu("Visualizer-Theme") {
            ForEach(VisualizerTheme.allCases, id: \.self) { t in
                Button((model.settings.visualizerTheme == t ? "✓ " : "") + t.label) { visualizer.setTheme(t) }
            }
        }
        Menu("Visualizer-Darstellung") {
            ForEach(VisualizerMode.allCases, id: \.self) { m in
                let current = visualizer.isOn ? visualizer.presentedMode == m : model.settings.visualizerMode == m
                Button((current ? "✓ " : "") + m.label) { visualizer.setMode(m) }
            }
            Divider()
            Button("Fenstergröße und -lage zurücksetzen") {
                visualizer.savePanel(VisualizerPanelFrame())
            }
        }
        Button(visualizer.isOn && visualizer.presentedMode == .fullscreen ? "Visualizer-Vollbild beenden" : "Visualizer im Vollbild") {
            visualizer.toggleFullscreen()
        }
        .keyboardShortcut("v", modifiers: [.command, .option, .shift])
    }
}
