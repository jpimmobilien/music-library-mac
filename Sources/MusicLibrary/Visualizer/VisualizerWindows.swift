import SwiftUI
import AppKit
import MLCore

/// Fenster des Music Visualizers (2.8): ein eigenes, schwebendes Fenster (verschiebbar, Größe änderbar, über allen
/// Bereichen sichtbar) und dessen Vollbild. Vollbild ist das macOS-Vollbild dieses Fensters – mit eigenem Space,
/// ausgeblendeter Menüleiste und Dock; Esc oder die Schaltfläche führen zurück.
@MainActor
final class VisualizerWindowController: NSObject, NSWindowDelegate, VisualizerWindowHosting {
    private weak var model: AppModel?
    private var window: NSWindow?
    /// Nach dem Verlassen des Vollbilds: Fenster schließen bzw. ausblenden (Wechsel zu „erweitert“ oder Ausschalten).
    private var afterExit: AfterExit = .stay
    private var closingProgrammatically = false
    private var keyMonitor: Any?

    private enum AfterExit { case stay, hide, close }

    init(model: AppModel) {
        self.model = model
        super.init()
    }

    private var isFullscreen: Bool { window?.styleMask.contains(.fullScreen) ?? false }

    private func makeWindow() -> NSWindow {
        if let window { return window }
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 360),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                         backing: .buffered, defer: false)
        w.title = "Visualizer"
        w.titleVisibility = .hidden
        w.titlebarAppearsTransparent = true
        w.isMovableByWindowBackground = true
        w.isReleasedWhenClosed = false
        w.minSize = NSSize(width: 320, height: 200)
        w.collectionBehavior = [.fullScreenPrimary, .managed]
        w.backgroundColor = .black
        w.tabbingMode = .disallowed
        w.animationBehavior = .documentWindow
        w.delegate = self
        if let model {
            let root = ThemedRoot(model: model) { VisualizerSurface(placement: .window) }
            let host = NSHostingView(rootView: root)
            host.sizingOptions = []
            w.contentView = host
        }
        if !w.setFrameUsingName("MusicVisualizer") {
            placeNearMainWindow(w)
        }
        w.setFrameAutosaveName("MusicVisualizer")
        window = w
        installKeyMonitor()
        return w
    }

    /// Erstes Öffnen: unten rechts im Hauptfenster (über dem Player), sonst Bildschirmmitte.
    private func placeNearMainWindow(_ w: NSWindow) {
        let size = NSSize(width: 600, height: 360)
        if let main = MainWindowRef.window {
            let f = main.frame
            let origin = NSPoint(x: f.maxX - size.width - 28, y: f.minY + 130)
            w.setFrame(NSRect(origin: origin, size: size), display: false)
        } else {
            w.setContentSize(size)
            w.center()
        }
    }

    private var floats: Bool { model?.settings.visualizerWindowFloats ?? true }

    // MARK: VisualizerWindowHosting

    func showWindow(fromFullscreen: Bool) {
        let w = makeWindow()
        afterExit = .stay
        if isFullscreen {
            w.toggleFullScreen(nil)
            return
        }
        w.level = floats ? .floating : .normal
        if !w.isVisible { w.alphaValue = 0 }
        w.makeKeyAndOrderFront(nil)
        if w.alphaValue < 1 {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.22
                w.animator().alphaValue = 1
            }
        }
    }

    func hideWindow() {
        guard let w = window else { return }
        if isFullscreen {
            afterExit = .hide
            w.toggleFullScreen(nil)
        } else if w.isVisible {
            w.orderOut(nil)
        }
    }

    func showFullscreen() {
        let w = makeWindow()
        afterExit = .stay
        guard !isFullscreen else { return }
        w.level = .normal
        if !w.isVisible {
            // Auf den Bildschirm des Hauptfensters
            if let screen = MainWindowRef.window?.screen ?? NSScreen.main {
                let f = screen.visibleFrame
                w.setFrame(NSRect(x: f.midX - 300, y: f.midY - 180, width: 600, height: 360), display: false)
            }
            w.alphaValue = 1
            w.makeKeyAndOrderFront(nil)
        } else {
            w.makeKeyAndOrderFront(nil)
        }
        w.toggleFullScreen(nil)
    }

    func dismissAll() {
        guard let w = window else { return }
        if isFullscreen {
            afterExit = .close
            w.toggleFullScreen(nil)
        } else if w.isVisible {
            closingProgrammatically = true
            w.close()
            closingProgrammatically = false
        }
    }

    // MARK: NSWindowDelegate

    func windowWillClose(_ notification: Notification) {
        guard !closingProgrammatically else { return }
        model?.visualizer.windowDidClose()
    }

    func windowDidEnterFullScreen(_ notification: Notification) {
        model?.visualizer.windowDidEnterFullscreen()
    }

    func windowDidExitFullScreen(_ notification: Notification) {
        guard let w = window else { return }
        NSCursor.setHiddenUntilMouseMoves(false)
        switch afterExit {
        case .close:
            afterExit = .stay
            closingProgrammatically = true
            w.close()
            closingProgrammatically = false
        case .hide:
            afterExit = .stay
            w.orderOut(nil)
        case .stay:
            w.level = floats ? .floating : .normal
            model?.visualizer.windowDidExitFullscreen()
        }
    }

    /// Einstellung „Fenster im Vordergrund“ geändert.
    func updateLevel() {
        guard let w = window, w.isVisible, !isFullscreen else { return }
        w.level = floats ? .floating : .normal
    }

    // MARK: Tasten im Visualizer-Fenster

    /// Esc beendet das Vollbild, ←/→ wechseln das Theme, Leertaste spielt bzw. pausiert.
    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let w = self.window, event.window === w, let model = self.model else { return event }
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.numericPad, .function])
            guard flags.isEmpty else { return event }
            switch event.keyCode {
            case 53: // Esc
                if self.isFullscreen { model.visualizer.exitFullscreen(); return nil }
                return event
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
            Button((model.settings.visualizerWindowFloats ? "✓ " : "") + "Fenster immer im Vordergrund") {
                model.settings.visualizerWindowFloats.toggle()
            }
        }
        Button(visualizer.isOn && visualizer.presentedMode == .fullscreen ? "Visualizer-Vollbild beenden" : "Visualizer im Vollbild") {
            visualizer.toggleFullscreen()
        }
        .keyboardShortcut("v", modifiers: [.command, .option, .shift])
    }
}
