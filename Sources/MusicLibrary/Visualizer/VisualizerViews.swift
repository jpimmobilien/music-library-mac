import SwiftUI
import AppKit
import MetalKit
import MLCore

// Music Visualizer (2.8) – Oberfläche: Metal-Fläche, Bedienleiste (Theme, Darstellung, Schließen), Theme-Auswahl
// mit lebendigen Vorschauen, erweiterte Fläche im Hauptfenster und der Umschalter in der Player-Leiste.

// MARK: - Metal-Fläche

/// Zeichenfläche eines Themes. Läuft nur, solange sie sichtbar ist; ohne Wiedergabe klingt sie aus und hält an.
struct VisualizerCanvas: View {
    let theme: VisualizerTheme
    var playing: Bool
    /// Kleine Vorschau (geringe Auflösung, 30 Bilder/s).
    var preview = false
    /// Beispielsignal statt Wiedergabe (Vorschauen ohne Musik).
    var demo = false
    /// Mausbewegung über der Fläche (Bedienleiste einblenden).
    var onPointer: (() -> Void)? = nil
    /// Doppelklick (Vollbild ein/aus).
    var onDoubleClick: (() -> Void)? = nil
    @Environment(\.musicColors) private var colors
    @Environment(\.continuousMotion) private var motion

    var body: some View {
        let dark = theme.alwaysDark || colors.dark
        let tint = Self.rgb(colors.accentARGB)
        if SnapshotRunner.isRequested || VisualizerRenderer.shared == nil {
            VisualizerStill(theme: theme, dark: dark, tint: tint, preview: preview)
        } else {
            VisualizerMetalView(config: VisualizerMTKView.Config(theme: theme, dark: dark, tint: tint, playing: playing,
                                                                  preview: preview, demo: demo, motion: motion ? 1 : 0.35),
                                onPointer: onPointer, onDoubleClick: onDoubleClick)
        }
    }

    static func rgb(_ argb: UInt32) -> SIMD3<Float> {
        SIMD3(Float((argb >> 16) & 0xFF) / 255, Float((argb >> 8) & 0xFF) / 255, Float(argb & 0xFF) / 255)
    }
}

/// Standbild eines Themes (Vorschaubilder der Build-Pipeline; ohne Metal ein ruhiger Verlauf).
struct VisualizerStill: View {
    let theme: VisualizerTheme
    let dark: Bool
    let tint: SIMD3<Float>
    var preview = false

    var body: some View {
        GeometryReader { geo in
            let scale = 2.0
            let w = max(Int(geo.size.width * scale), 8), h = max(Int(geo.size.height * scale), 8)
            if let image = Self.render(theme: theme, dark: dark, tint: tint, width: w, height: h) {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .frame(width: geo.size.width, height: geo.size.height)
            } else {
                LinearGradient(colors: dark ? [Color(white: 0.06), Color(white: 0.02)] : [Color(white: 0.97), Color(white: 0.91)],
                               startPoint: .top, endPoint: .bottom)
            }
        }
    }

    @MainActor
    static func render(theme: VisualizerTheme, dark: Bool, tint: SIMD3<Float>, width: Int, height: Int, time: Double = 12.4) -> CGImage? {
        guard let renderer = VisualizerRenderer.shared else { return nil }
        var u = VisualizerUniforms()
        VisualizerFeed.fillDemo(&u, time: time)
        u.a.w = dark ? 1 : 0
        u.tint = SIMD4(tint.x, tint.y, tint.z, 1)
        return renderer.renderImage(theme: theme, uniforms: u, width: width, height: height)
    }
}

private struct VisualizerMetalView: NSViewRepresentable {
    let config: VisualizerMTKView.Config
    var onPointer: (() -> Void)?
    var onDoubleClick: (() -> Void)?

    func makeNSView(context: Context) -> VisualizerMTKView {
        let view = VisualizerMTKView(frame: NSRect(x: 0, y: 0, width: 64, height: 64), device: VisualizerRenderer.shared?.device)
        view.meter = AppModel.shared?.player.engine.levels
        view.onPointer = onPointer
        view.onDoubleClick = onDoubleClick
        view.apply(config)
        VisualizerRenderer.shared?.prepare()
        return view
    }

    func updateNSView(_ view: VisualizerMTKView, context: Context) {
        view.onPointer = onPointer
        view.onDoubleClick = onDoubleClick
        view.apply(config)
    }

    static func dismantleNSView(_ view: VisualizerMTKView, coordinator: ()) {
        view.stop()
    }
}

/// Metal-Fläche des Visualizers. Zeichnet in `draw(_:)` (ohne Delegate, Hauptthread), mit Auflösungsbudget – weiche
/// Themes brauchen keine volle Retina-Auflösung – und hält an, wenn sie nicht zu sehen ist (verdeckt, minimiert,
/// versteckt) oder ohne Wiedergabe alles ausgeklungen ist. Je Bild keine Speicheranforderungen der App.
final class VisualizerMTKView: MTKView {
    struct Config: Equatable {
        var theme: VisualizerTheme
        var dark: Bool
        var tint: SIMD3<Float>
        var playing: Bool
        var preview: Bool
        var demo: Bool
        var motion: Float
    }

    /// Pegelabgriff der Wiedergabe (nil in Vorschauen ohne Player).
    var meter: LevelMeter?
    var onPointer: (() -> Void)?
    var onDoubleClick: (() -> Void)?
    private var tracking: NSTrackingArea?
    /// Höchstzahl an Bildpunkten (wird bei hoher GPU-Last verringert).
    var pixelBudget: Double = 3_000_000 { didSet { if pixelBudget != oldValue { updateDrawableSize() } } }

    private var config: Config?
    private var visible = false
    private var stopped = false
    private var idleFrames = 0
    private var frameCount = 0
    private var themeChangedAt: CFTimeInterval = 0
    private var lastBudgetCheck = 0
    private var uniforms = VisualizerUniforms()
    private weak var observedWindow: NSWindow?

    override init(frame: CGRect, device: MTLDevice?) {
        super.init(frame: frame, device: device)
        colorPixelFormat = .bgra8Unorm
        framebufferOnly = true
        autoResizeDrawable = false
        enableSetNeedsDisplay = false
        presentsWithTransaction = false
        isPaused = true
        layer?.isOpaque = true
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("init(coder:) wird nicht verwendet") }

    override var isOpaque: Bool { true }

    static var defaultBudget: Double {
        guard let r = VisualizerRenderer.shared else { return 1_500_000 }
        return r.isAppleGPU ? 3_200_000 : 2_000_000
    }

    func apply(_ c: Config) {
        let old = config
        config = c
        if old == nil || old?.preview != c.preview {
            preferredFramesPerSecond = c.preview ? 30 : 60
            pixelBudget = c.preview ? 140_000 : Self.defaultBudget
            updateTrackingAreas()
        }
        if let old, old.theme != c.theme { themeChangedAt = CACurrentMediaTime() }
        if old != c { idleFrames = 0 }
        clearColor = c.dark ? MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1) : MTLClearColor(red: 0.955, green: 0.95, blue: 0.975, alpha: 1)
        updateRunning()
    }

    /// Endgültig anhalten (Ansicht wird entfernt).
    func stop() {
        stopped = true
        isPaused = true
        stopObserving()
    }

    private func updateRunning() {
        guard let c = config else { return }
        let run = !stopped && visible && (c.demo || c.playing || idleFrames < 45)
        if isPaused == run { isPaused = !run }
    }

    // MARK: Maus

    /// Vorschauen (in Schaltflächen) lassen Klicks durch; die große Fläche nimmt Doppelklick und Verschieben an.
    override func hitTest(_ point: NSPoint) -> NSView? {
        config?.preview == true ? nil : super.hitTest(point)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        guard config?.preview != true else { tracking = nil; return }
        let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseMoved(with event: NSEvent) {
        onPointer?()
    }

    override func mouseEntered(with event: NSEvent) {
        onPointer?()
    }

    override func mouseDown(with event: NSEvent) {
        onPointer?()
        if event.clickCount == 2, let onDoubleClick {
            onDoubleClick()
            return
        }
        // Im eigenen Fenster: Ziehen an der Fläche verschiebt das Fenster
        if let window, window.frameAutosaveName == "MusicVisualizer", !window.styleMask.contains(.fullScreen) {
            window.performDrag(with: event)
            return
        }
        super.mouseDown(with: event)
    }

    // MARK: Größe und Sichtbarkeit

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        updateDrawableSize()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateDrawableSize()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        stopObserving()
        updateDrawableSize()
        if let window {
            let center = NotificationCenter.default
            for name in [NSWindow.didChangeOcclusionStateNotification, NSWindow.didMiniaturizeNotification, NSWindow.didDeminiaturizeNotification] {
                center.addObserver(self, selector: #selector(windowStateChanged(_:)), name: name, object: window)
            }
            observedWindow = window
        }
        checkVisibility()
    }

    private func stopObserving() {
        if let w = observedWindow {
            let center = NotificationCenter.default
            for name in [NSWindow.didChangeOcclusionStateNotification, NSWindow.didMiniaturizeNotification, NSWindow.didDeminiaturizeNotification] {
                center.removeObserver(self, name: name, object: w)
            }
        }
        observedWindow = nil
    }

    @objc private func windowStateChanged(_ note: Notification) {
        checkVisibility()
    }

    override func viewDidHide() {
        super.viewDidHide()
        checkVisibility()
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        checkVisibility()
    }

    func checkVisibility() {
        let v: Bool
        if let window {
            v = window.occlusionState.contains(.visible) && !window.isMiniaturized && !isHiddenOrHasHiddenAncestor
        } else {
            v = false
        }
        guard v != visible else { return }
        visible = v
        idleFrames = 0
        updateRunning()
    }

    func updateDrawableSize() {
        let size = bounds.size
        guard size.width > 1, size.height > 1 else { return }
        let backing = Double(window?.backingScaleFactor ?? 2)
        let points = Double(size.width * size.height)
        let scale = min(backing, max(0.5, (pixelBudget / points).squareRoot()))
        let new = CGSize(width: max(1, (Double(size.width) * scale).rounded()), height: max(1, (Double(size.height) * scale).rounded()))
        if drawableSize != new { drawableSize = new }
    }

    // MARK: Zeichnen

    override func draw(_ dirtyRect: NSRect) {
        guard let c = config, let renderer = VisualizerRenderer.shared else { return }
        guard renderer.isReady, let readyAt = renderer.readyAt else {
            renderer.prepare()
            return
        }
        let now = CACurrentMediaTime()
        if c.demo {
            VisualizerFeed.fillDemo(&uniforms, time: now.truncatingRemainder(dividingBy: 3600))
        } else {
            uniforms = VisualizerFeed.shared.step(now: now, meter: meter, playing: c.playing)
        }
        let size = drawableSize
        uniforms.a.x = Float(size.width)
        uniforms.a.y = Float(size.height)
        uniforms.a.w = c.dark ? 1 : 0
        uniforms.c.w = c.motion
        // Weich einblenden: nach dem Übersetzen der Shader und beim Theme-Wechsel
        let fadeIn = min(1, (now - readyAt) / 0.45)
        let themeFade = themeChangedAt > 0 ? min(1, 0.35 + (now - themeChangedAt) / 0.4) : 1
        uniforms.tint = SIMD4(c.tint.x, c.tint.y, c.tint.z, Float(min(fadeIn, themeFade)))
        guard let pass = currentRenderPassDescriptor, let drawable = currentDrawable,
              let cb = renderer.queue.makeCommandBuffer() else { return }
        renderer.encode(theme: c.theme, uniforms: &uniforms, pass: pass, into: cb)
        frameCount += 1
        if !c.preview, frameCount % 30 == 0 {
            cb.addCompletedHandler { [weak renderer] b in renderer?.report(gpuSeconds: b.gpuEndTime - b.gpuStartTime) }
        }
        cb.present(drawable)
        cb.commit()
        adaptBudget(renderer: renderer, preview: c.preview)
        // Ohne Wiedergabe: nach dem Ausklingen anhalten (das letzte Bild bleibt stehen)
        if !c.demo, !c.playing, !VisualizerFeed.shared.isActive, fadeIn >= 1, themeFade >= 1 {
            idleFrames += 1
            if idleFrames >= 45 { updateRunning() }
        } else {
            idleFrames = 0
        }
    }

    /// Bei hoher GPU-Last weniger Bildpunkte, bei Reserve wieder mehr (höchstens das Grundbudget).
    private func adaptBudget(renderer: VisualizerRenderer, preview: Bool) {
        guard !preview, frameCount - lastBudgetCheck >= 90 else { return }
        lastBudgetCheck = frameCount
        let ms = renderer.gpuMillis
        guard ms > 0 else { return }
        if ms > 9, pixelBudget > 700_000 {
            pixelBudget = max(700_000, pixelBudget * 0.8)
        } else if ms < 4, pixelBudget < Self.defaultBudget {
            pixelBudget = min(Self.defaultBudget, pixelBudget * 1.15)
        }
    }
}

// MARK: - Oberfläche mit Bedienleiste

enum VisualizerPlacement { case window, expanded, fullscreen }

/// Visualizer mit dezenter Bedienleiste (erscheint bei Mausbewegung, verschwindet nach kurzer Zeit).
struct VisualizerSurface: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var player: PlayerService
    @Environment(\.musicColors) private var colors
    let placement: VisualizerPlacement
    @State private var controls = true
    @State private var hideTask: Task<Void, Never>?
    @State private var menuOpen = false

    var body: some View {
        let theme = model.settings.visualizerTheme
        ZStack {
            VisualizerCanvas(theme: theme, playing: player.isPlaying, onPointer: { poke() },
                             onDoubleClick: { model.visualizer.toggleFullscreen() })
                .id(placement)
            if controls || menuOpen {
                VStack(spacing: 0) {
                    HStack(alignment: .top) {
                        if placement != .window { VisualizerNowPlaying() }
                        Spacer(minLength: 12)
                        VisualizerControlBar(placement: placement, menuOpen: $menuOpen)
                    }
                    Spacer(minLength: 0)
                    if placement == .fullscreen {
                        VisualizerTransport()
                            .padding(.bottom, 26)
                    }
                }
                .padding(.top, placement == .window ? 8 : 16)
                .padding(.horizontal, 16)
                .transition(.opacity)
            }
        }
        .contentShape(Rectangle())
        .onContinuousHover { phase in
            switch phase {
            case .active: poke()
            case .ended: scheduleHide(after: 0.8)
            }
        }
        .onAppear { poke() }
        .onDisappear { hideTask?.cancel() }
        .animation(Motion.easeOut(Motion.medium), value: controls)
        // Neon Pulse und Vollbild immer dunkel – nur hier, nicht für das ganze Fenster
        .modifier(VisualizerDarkOverride(active: theme.alwaysDark || placement == .fullscreen))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Music Visualizer – \(theme.label)")
    }

    /// Mausbewegung: Bedienleiste zeigen und Ausblenden neu planen (Vollbild: Zeiger mit ausblenden).
    private func poke() {
        if !controls { controls = true }
        scheduleHide(after: placement == .fullscreen ? 2.6 : 3.0)
    }

    private func scheduleHide(after seconds: Double) {
        hideTask?.cancel()
        hideTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled, !menuOpen else { return }
            controls = false
            if placement == .fullscreen { NSCursor.setHiddenUntilMouseMoves(true) }
        }
    }
}

/// Titel und Interpret (erweitert und Vollbild).
private struct VisualizerNowPlaying: View {
    @EnvironmentObject private var player: PlayerService
    @Environment(\.musicColors) private var colors

    var body: some View {
        HStack(spacing: 10) {
            if let t = player.current {
                VStack(alignment: .leading, spacing: 2) {
                    Text(t.displayTitle)
                        .textStyle(Typo.titleSmall)
                        .foregroundColor(colors.textPrimary)
                        .lineLimit(1)
                    Text(t.artistText ?? "")
                        .textStyle(Typo.labelMedium)
                        .foregroundColor(colors.textSecondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: 320, alignment: .leading)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .glassSurface(RoundedRectangle(cornerRadius: 16, style: .continuous), strong: true)
        .opacity(player.current == nil ? 0 : 1)
    }
}

/// Dunkle Farben nur für diesen Teil der Oberfläche.
private struct VisualizerDarkOverride: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.musicColors) private var colors
    let active: Bool

    func body(content: Content) -> some View {
        // Gleiche Ansichtsstruktur in beiden Fällen – die Metal-Fläche bleibt beim Theme-Wechsel erhalten
        content
            .environment(\.colorScheme, active ? .dark : scheme)
            .environment(\.musicColors, active ? MusicColors.forScheme(.dark) : colors)
    }
}

/// Bedienleiste: Theme-Auswahl, Darstellung (Fenster, erweitert, Vollbild) und Schließen.
struct VisualizerControlBar: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var vis: MusicVisualizer
    @Environment(\.musicColors) private var colors
    let placement: VisualizerPlacement
    @Binding var menuOpen: Bool

    var body: some View {
        HStack(spacing: 2) {
            Button { menuOpen.toggle() } label: {
                HStack(spacing: 6) {
                    Icon(Icons.palette, size: 16, color: colors.textPrimary)
                    Text(model.settings.visualizerTheme.label)
                        .textStyle(Typo.labelLarge)
                        .foregroundColor(colors.textPrimary)
                        .lineLimit(1)
                        .fixedSize()
                    Icon(Icons.expandMore, size: 14, color: colors.textSecondary)
                }
                .padding(.horizontal, 10)
                .frame(height: 30)
                .contentShape(Capsule())
            }
            .buttonStyle(PressScaleStyle(scale: 0.95))
            .help("Theme wählen")
            .accessibilityLabel("Theme: \(model.settings.visualizerTheme.label)")
            .popover(isPresented: $menuOpen, arrowEdge: .bottom) {
                VisualizerThemePicker { menuOpen = false }
                    .padding(12)
                    .environmentObject(model)
                    .environmentObject(model.player)
                    .environmentObject(vis)
                    .environment(\.musicColors, colors)
                    .environment(\.colorScheme, colors.dark ? .dark : .light)
            }
            Rectangle().fill(colors.hairline).frame(width: 1, height: 18).padding(.horizontal, 4)
            modeButton(.window, icon: Icons.visualizerWindow, label: "Schwebendes Fenster")
            modeButton(.expanded, icon: Icons.visualizerExpanded, label: "Erweiterte Darstellung im Hauptfenster")
            if placement == .fullscreen {
                IconTap(icon: Icons.fullscreenExit, label: "Vollbild beenden (Esc)", tint: colors.accentText, iconSize: 18, touch: 30) {
                    vis.exitFullscreen()
                }
            } else {
                modeButton(.fullscreen, icon: Icons.fullscreen, label: "Vollbild (⇧⌥⌘V, Doppelklick)")
            }
            Rectangle().fill(colors.hairline).frame(width: 1, height: 18).padding(.horizontal, 4)
            IconTap(icon: Icons.close, label: "Visualizer ausschalten", tint: colors.textPrimary, iconSize: 16, touch: 30) {
                vis.turnOff()
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .glassSurface(Capsule(), strong: true, elevated: true)
    }

    private func modeButton(_ m: VisualizerMode, icon: String, label: String) -> some View {
        let current = vis.presentedMode == m
        return IconTap(icon: icon, label: label, tint: current ? colors.accentText : colors.textPrimary, iconSize: 17, touch: 30) {
            vis.setMode(m)
        }
        .background(Circle().fill(current ? colors.accentSoft : .clear).frame(width: 28, height: 28))
        .disabled(current)
    }
}

/// Kleine Wiedergabesteuerung im Vollbild (das Hauptfenster ist dann nicht zu sehen).
private struct VisualizerTransport: View {
    @EnvironmentObject private var player: PlayerService
    @Environment(\.musicColors) private var colors

    var body: some View {
        HStack(spacing: 6) {
            IconTap(icon: Icons.previous, label: "Vorheriger Titel", tint: colors.textPrimary, iconSize: 20, touch: 38) { player.previous() }
            IconTap(icon: player.isPlaying ? Icons.pause : Icons.play, label: player.isPlaying ? "Pause" : "Abspielen",
                    tint: colors.textPrimary, iconSize: 24, touch: 44) { player.togglePlay() }
            IconTap(icon: Icons.next, label: "Nächster Titel", tint: colors.textPrimary, iconSize: 20, touch: 38) { player.next() }
                .disabled(!player.queue.hasNext)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .glassSurface(Capsule(), strong: true, elevated: true)
    }
}

// MARK: - Theme-Auswahl

/// Die fünf Themes mit lebendigen Vorschauen (bei Wiedergabe mit der Musik, sonst mit einem Beispielsignal).
struct VisualizerThemePicker: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var player: PlayerService
    @Environment(\.musicColors) private var colors
    var columns = 3
    var done: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Theme")
                .textStyle(Typo.sectionLabel)
                .foregroundColor(colors.textSecondary)
                .textCase(.uppercase)
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(150), spacing: 10), count: columns), alignment: .leading, spacing: 12) {
                ForEach(VisualizerTheme.allCases, id: \.self) { t in
                    VisualizerThemeTile(theme: t, selected: model.settings.visualizerTheme == t, playing: player.isPlaying) {
                        model.visualizer.setTheme(t)
                    }
                }
            }
        }
    }
}

private struct VisualizerThemeTile: View {
    @Environment(\.musicColors) private var colors
    let theme: VisualizerTheme
    let selected: Bool
    let playing: Bool
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                VisualizerCanvas(theme: theme, playing: playing, preview: true, demo: !playing)
                    .frame(width: 150, height: 88)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(selected ? colors.accent : colors.hairline, lineWidth: selected ? 2 : 1)
                    )
                    .shadow(color: Color.black.opacity(hover ? 0.18 : 0.08), radius: hover ? 8 : 4, y: 2)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 4) {
                        Text(theme.label)
                            .textStyle(Typo.labelLarge)
                            .foregroundColor(selected ? colors.accentText : colors.textPrimary)
                        if selected { Icon(Icons.check, size: 13, color: colors.accentText) }
                    }
                    Text(theme.subtitle)
                        .textStyle(Typo.labelSmall)
                        .foregroundColor(colors.textSecondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(width: 150, alignment: .leading)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.97))
        .onHover { hover = $0 }
        .accessibilityLabel("\(theme.label)\(selected ? ", ausgewählt" : "")")
        .accessibilityHint(theme.subtitle)
        .animation(Motion.easeOut(Motion.short), value: hover)
    }
}

// MARK: - Erweiterte Darstellung im Hauptfenster

/// Große Glasfläche über dem Inhalt des Bereichs (Navigation, Seitenleiste und Player bleiben bedienbar).
struct VisualizerExpandedPanel: View {
    @Environment(\.musicColors) private var colors

    var body: some View {
        VisualizerSurface(placement: .expanded)
            .clipShape(RoundedRectangle(cornerRadius: Radius.panel, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Radius.panel, style: .continuous)
                    .strokeBorder(Color.white.opacity(colors.dark ? 0.10 : 0.45), lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(colors.dark ? 0.45 : 0.16), radius: 24, y: 10)
    }
}

// MARK: - Umschalter in der Player-Leiste

/// Schalter mit Symbol: Klick schaltet den Visualizer ein bzw. aus; der kleine Pfeil öffnet Theme und Darstellung.
struct VisualizerToggle: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var visualizer: MusicVisualizer
    @Environment(\.musicColors) private var colors
    var large = false
    @State private var hover = false
    @State private var menuOpen = false

    var body: some View {
        let on = visualizer.isOn
        HStack(spacing: 0) {
            Button {
                visualizer.toggle()
            } label: {
                HStack(spacing: 5) {
                    VisualizerToggleGlyph(on: on, size: large ? 17 : 16)
                    if large {
                        Text("Visualizer")
                            .font(Typo.inter(11.5, .semibold))
                            .foregroundColor(on ? colors.accentText : colors.textPrimary)
                            .fixedSize()
                    }
                }
                .padding(.leading, large ? 9 : 7)
                .padding(.trailing, 3)
                .frame(minHeight: 28)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle(scale: 0.92))
            .help(on ? "Visualizer ausschalten (⌥⌘V)" : "Visualizer einschalten (⌥⌘V)")
            .accessibilityLabel("Music Visualizer")
            .accessibilityValue(on ? "Ein" : "Aus")
            .accessibilityAddTraits(.isButton)
            Button { menuOpen.toggle() } label: {
                Icon(Icons.expandMore, size: 13, color: (on ? colors.accentText : colors.textSecondary))
                    .frame(width: 16, height: 28)
                    .padding(.trailing, 4)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle(scale: 0.9))
            .help("Theme und Darstellung des Visualizers")
            .accessibilityLabel("Theme und Darstellung des Visualizers")
            .popover(isPresented: $menuOpen, arrowEdge: .top) {
                VisualizerQuickPanel { menuOpen = false }
                    .padding(14)
                    .environmentObject(model)
                    .environmentObject(model.player)
                    .environmentObject(visualizer)
                    .environment(\.musicColors, colors)
                    .environment(\.colorScheme, colors.dark ? .dark : .light)
            }
        }
        .background(Capsule().fill(on ? colors.accentSoft : colors.textPrimary.opacity(hover ? 0.08 : 0)))
        .contentShape(Capsule())
        .onHover { h in
            hover = h
            // Shader schon beim Darüberfahren übersetzen – das Einschalten ist dann sofort da
            if h { VisualizerRenderer.shared?.prepare() }
        }
        .animation(Motion.easeOut(Motion.short), value: on)
    }
}

/// Kleines Symbol aus drei Balken, die bei „Ein“ sanft auf- und abgehen (nur bei Wiedergabe und erlaubter Bewegung).
private struct VisualizerToggleGlyph: View {
    @EnvironmentObject private var player: PlayerService
    @Environment(\.musicColors) private var colors
    @Environment(\.continuousMotion) private var motion
    let on: Bool
    let size: CGFloat

    private static let base: [CGFloat] = [0.45, 0.85, 0.6, 0.35]

    var body: some View {
        let animate = on && motion && player.isPlaying
        TimelineView(.animation(minimumInterval: 1.0 / 20, paused: !animate)) { ctx in
            bars(time: animate ? ctx.date.timeIntervalSinceReferenceDate : nil)
        }
        .accessibilityHidden(true)
    }
}

extension VisualizerToggleGlyph {
    /// Höhe eines Balkens (0…1); `time` nil = ruhend.
    static func height(_ i: Int, time: Double?, on: Bool) -> CGFloat {
        let b = base[i]
        guard on else { return b }
        guard let t = time else { return b * 0.775 }
        let phase: Double = t * (3.1 + Double(i) * 0.9) + Double(i) * 1.3
        let wave = CGFloat(0.5 + 0.5 * sin(phase))
        return b * (0.55 + 0.45 * wave)
    }

    func bars(time: Double?) -> some View {
        let color: Color = on ? colors.accentText : colors.textPrimary
        return HStack(alignment: .center, spacing: size * 0.12) {
            ForEach(0..<4, id: \.self) { i in
                Capsule()
                    .fill(color)
                    .frame(width: size * 0.14, height: max(2, size * Self.height(i, time: time, on: on)))
            }
        }
        .frame(width: size, height: size)
    }
}

/// Popover der Player-Leiste: Ein/Aus, Darstellung und Theme.
struct VisualizerQuickPanel: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var vis: MusicVisualizer
    @Environment(\.musicColors) private var colors
    var done: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Music Visualizer")
                        .textStyle(Typo.titleMedium)
                        .foregroundColor(colors.textPrimary)
                    Text("Reagiert in Echtzeit auf Bass, Mitten und Höhen der Wiedergabe.")
                        .textStyle(Typo.bodySmall)
                        .foregroundColor(colors.textSecondary)
                }
                Spacer(minLength: 12)
                MusicToggle(isOn: Binding(get: { vis.isOn }, set: { $0 ? vis.turnOn() : vis.turnOff() }), label: "Music Visualizer")
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("Darstellung")
                    .textStyle(Typo.sectionLabel)
                    .foregroundColor(colors.textSecondary)
                    .textCase(.uppercase)
                HStack(spacing: 8) {
                    modeTile(.window, icon: Icons.visualizerWindow, text: "Schwebendes Fenster")
                    modeTile(.expanded, icon: Icons.visualizerExpanded, text: "Großer Bereich im Fenster")
                    modeTile(.fullscreen, icon: Icons.fullscreen, text: "Ganzer Bildschirm")
                }
            }
            VisualizerThemePicker(done: done)
        }
        .frame(width: 3 * 150 + 2 * 10)
    }

    private func modeTile(_ m: VisualizerMode, icon: String, text: String) -> some View {
        let selected = vis.isOn ? vis.presentedMode == m : model.settings.visualizerMode == m
        return Button {
            vis.setMode(m)
            if m == .fullscreen { done() }
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Icon(icon, size: 18, color: selected ? colors.accentText : colors.textPrimary)
                Text(m.label)
                    .textStyle(Typo.labelLarge)
                    .foregroundColor(selected ? colors.accentText : colors.textPrimary)
                Text(text)
                    .textStyle(Typo.labelSmall)
                    .foregroundColor(colors.textSecondary)
                    .lineLimit(1)
            }
            .padding(10)
            .frame(width: 150, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(selected ? colors.accentSoft : colors.textPrimary.opacity(0.045)))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(selected ? colors.accent.opacity(0.6) : .clear, lineWidth: 1.2))
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(PressScaleStyle(scale: 0.97))
        .accessibilityLabel("\(m.label): \(text)\(selected ? ", ausgewählt" : "")")
    }
}
