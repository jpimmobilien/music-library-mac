import SwiftUI
import AppKit
import MLCore
import MLVisualizer

// Music Visualizer 2.8.1 – anpassbares Fenster im Hauptfenster: liegt über dem Inhalt des Bereichs, lässt sich an
// jeder Stelle verschieben und an allen Kanten und Ecken in der Größe ändern; außerhalb bleibt die Bibliothek voll
// bedienbar (Titel, Alben, Playlists wählen, während der Visualizer weiterläuft). Lage und Größe bleiben gespeichert.

/// Bereich für das Visualizer-Fenster: zwischen Navigation und Mini-Player, über dem Inhalt des Bereichs.
struct VisualizerPanelHost: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var visualizer: MusicVisualizer
    let miniPlayer: Bool

    var body: some View {
        let shown = visualizer.isOn && visualizer.presentedMode == .window && !model.playerOpen
        GeometryReader { geo in
            if shown {
                VisualizerPanel(area: geo.size)
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
            }
        }
        .padding(.top, Chrome.contentTop - 2)
        .padding(.bottom, Chrome.contentBottom(miniPlayer: miniPlayer) - 8)
        .padding(.horizontal, 14)
        .animation(Motion.easeOut(Motion.medium), value: shown)
    }
}

/// Das Fenster selbst: Metal-Fläche mit Glasrand, Bedienelemente beim Darüberfahren.
struct VisualizerPanel: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var player: PlayerService
    @EnvironmentObject private var vis: MusicVisualizer
    @Environment(\.musicColors) private var colors
    let area: CGSize

    /// Lage während des Ziehens (sonst aus den Einstellungen).
    @State private var live: CGRect?
    @State private var dragStart: CGRect?
    @State private var chrome = VisualizerPanel.alwaysShowChrome
    @State private var hideTask: Task<Void, Never>?
    @State private var menuOpen = false
    @State private var moving = false

    static let corner: CGFloat = 16
    /// Bedienelemente immer zeigen (nur Vorschaubilder der Build-Pipeline).
    nonisolated(unsafe) static var alwaysShowChrome = false

    private var stored: CGRect {
        let r = model.settings.visualizerPanel.rect(in: Double(area.width), Double(area.height))
        return CGRect(x: r.x, y: r.y, width: r.width, height: r.height)
    }

    var body: some View {
        let rect = live ?? stored
        let theme = model.settings.visualizerTheme
        content(theme: theme, size: rect.size)
            .frame(width: rect.width, height: rect.height)
            .overlay(VisualizerResizeHandles(onChange: { edges, t in resize(edges, t) }, onEnd: { finish() }))
            .background(GeometryReader { g in
                Color.clear
                    .onAppear { vis.panelRectInWindow = g.frame(in: .global) }
                    .onChange(of: g.frame(in: .global)) { vis.panelRectInWindow = $0 }
            })
            .position(x: rect.midX, y: rect.midY)
            .modifier(VisualizerDarkOverride(active: theme.alwaysDark))
    }

    private func content(theme: VisualizerTheme, size: CGSize) -> some View {
        let small = size.width < 420 || size.height < 250
        return ZStack {
            VisualizerCanvas(theme: theme, playing: player.isPlaying, interactive: false)
            if chrome || menuOpen {
                VisualizerPanelChrome(menuOpen: $menuOpen, small: small)
                    .transition(.opacity)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: Self.corner, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Self.corner, style: .continuous)
                .strokeBorder(Color.white.opacity(colors.dark || theme.alwaysDark ? 0.14 : 0.55), lineWidth: 1)
        )
        .overlay(
            // Feiner innerer Lichtrand oben – Glas
            RoundedRectangle(cornerRadius: Self.corner, style: .continuous)
                .inset(by: 1)
                .strokeBorder(LinearGradient(colors: [Color.white.opacity(0.22), .clear], startPoint: .top, endPoint: .center), lineWidth: 1)
                .allowsHitTesting(false)
        )
        .shadow(color: Color.black.opacity(moving ? 0.42 : (colors.dark ? 0.40 : 0.20)), radius: moving ? 30 : 22, y: moving ? 16 : 10)
        .scaleEffect(moving ? 1.006 : 1)
        .contentShape(RoundedRectangle(cornerRadius: Self.corner, style: .continuous))
        .gesture(moveGesture)
        .onTapGesture(count: 2) { vis.toggleFullscreen() }
        .onContinuousHover { phase in
            switch phase {
            case .active: poke()
            case .ended: scheduleHide(after: 0.9)
            }
        }
        .onDisappear { hideTask?.cancel() }
        .animation(Motion.easeOut(Motion.short), value: chrome)
        .animation(Motion.easeOut(Motion.short), value: moving)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Music Visualizer – \(theme.label)")
        .accessibilityHint("Ziehen verschiebt das Fenster, Doppelklick öffnet das Vollbild")
        .accessibilityAction(named: "Vollbild") { vis.toggleFullscreen() }
        .accessibilityAction(named: "Ausschalten") { vis.turnOff() }
    }

    // MARK: Verschieben und Größe

    private var moveGesture: some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .global)
            .onChanged { value in
                let start = dragStart ?? stored
                if dragStart == nil {
                    dragStart = start
                    moving = true
                    NSCursor.closedHand.push()
                }
                var r = start
                r.origin.x = start.minX + value.translation.width
                r.origin.y = start.minY + value.translation.height
                live = snapped(clamped(r))
            }
            .onEnded { _ in
                if dragStart != nil { NSCursor.pop() }
                moving = false
                finish()
            }
    }

    private func resize(_ edges: VisualizerResizeHandles.Edges, _ t: CGSize) {
        let start = dragStart ?? stored
        if dragStart == nil { dragStart = start }
        let minW = min(CGFloat(VisualizerPanelFrame.minWidth), area.width)
        let minH = min(CGFloat(VisualizerPanelFrame.minHeight), area.height)
        var x = start.minX, y = start.minY, w = start.width, h = start.height
        if edges.contains(.left) {
            x = min(max(start.minX + t.width, 0), start.maxX - minW)
            if x < 10 { x = 0 }
            w = start.maxX - x
        }
        if edges.contains(.right) {
            w = min(max(start.width + t.width, minW), area.width - start.minX)
            if area.width - (start.minX + w) < 10 { w = area.width - start.minX }
        }
        if edges.contains(.top) {
            y = min(max(start.minY + t.height, 0), start.maxY - minH)
            if y < 10 { y = 0 }
            h = start.maxY - y
        }
        if edges.contains(.bottom) {
            h = min(max(start.height + t.height, minH), area.height - start.minY)
            if area.height - (start.minY + h) < 10 { h = area.height - start.minY }
        }
        live = CGRect(x: x, y: y, width: w, height: h)
        poke()
    }

    /// Ende einer Bewegung: Lage sichern (als Anteile – passt sich danach jeder Fenstergröße an).
    private func finish() {
        if let r = live {
            vis.savePanel(VisualizerPanelFrame.from(x: Double(r.minX), y: Double(r.minY), width: Double(r.width), height: Double(r.height),
                                                    in: Double(area.width), Double(area.height)))
        }
        live = nil
        dragStart = nil
    }

    private func clamped(_ r: CGRect) -> CGRect {
        var r = r
        r.origin.x = min(max(r.minX, 0), max(0, area.width - r.width))
        r.origin.y = min(max(r.minY, 0), max(0, area.height - r.height))
        return r
    }

    /// Sanftes Einrasten an den Rändern des Bereichs (10 pt).
    private func snapped(_ r: CGRect) -> CGRect {
        var r = r
        if r.minX < 10 { r.origin.x = 0 }
        if area.width - r.maxX < 10 { r.origin.x = max(0, area.width - r.width) }
        if r.minY < 10 { r.origin.y = 0 }
        if area.height - r.maxY < 10 { r.origin.y = max(0, area.height - r.height) }
        return r
    }

    // MARK: Bedienelemente ein- und ausblenden

    private func poke() {
        if !chrome { chrome = true }
        scheduleHide(after: 2.6)
    }

    private func scheduleHide(after seconds: Double) {
        hideTask?.cancel()
        hideTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled, !menuOpen, dragStart == nil, !Self.alwaysShowChrome else { return }
            chrome = false
        }
    }
}

/// Bedienelemente des Fensters: oben Titel, Theme, Vollbild, Schließen; Griff zum Verschieben; Ecke zum Ziehen der
/// Größe. Eigene Ansicht, damit die Farben aus der Umgebung des Fensters kommen (immer dunkle Themes: dunkle Farben).
private struct VisualizerPanelChrome: View {
    @EnvironmentObject private var player: PlayerService
    @EnvironmentObject private var vis: MusicVisualizer
    @Environment(\.musicColors) private var colors
    @Binding var menuOpen: Bool
    let small: Bool

    var body: some View {
        ZStack {
            // Weicher Schleier oben – die Bedienelemente bleiben auf jedem Theme lesbar
            VStack(spacing: 0) {
                LinearGradient(colors: [Color.black.opacity(colors.dark ? 0.38 : 0.10), .clear], startPoint: .top, endPoint: .bottom)
                    .frame(height: 64)
                Spacer(minLength: 0)
            }
            .allowsHitTesting(false)
            VStack(spacing: 0) {
                HStack(alignment: .center, spacing: 8) {
                    if !small, let t = player.current {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(t.displayTitle)
                                .textStyle(Typo.labelLarge)
                                .foregroundColor(colors.textPrimary)
                                .lineLimit(1)
                            Text(t.artistText ?? "")
                                .textStyle(Typo.labelSmall)
                                .foregroundColor(colors.textSecondary)
                                .lineLimit(1)
                        }
                        .shadow(color: colors.dark ? .black.opacity(0.35) : .white.opacity(0.5), radius: 3)
                        .allowsHitTesting(false)
                    }
                    Spacer(minLength: 6)
                    HStack(spacing: 2) {
                        VisualizerThemeButton(menuOpen: $menuOpen, compact: true)
                        Rectangle().fill(colors.hairline).frame(width: 1, height: 16).padding(.horizontal, 3)
                        IconTap(icon: Icons.fullscreen, label: "Vollbild (⇧⌥⌘V, Doppelklick)", tint: colors.textPrimary, iconSize: 16, touch: 28) {
                            vis.setMode(.fullscreen)
                        }
                        IconTap(icon: Icons.close, label: "Visualizer ausschalten (⌥⌘V)", tint: colors.textPrimary, iconSize: 15, touch: 28) {
                            vis.turnOff()
                        }
                    }
                    .padding(.horizontal, 4)
                    .padding(.vertical, 2)
                    .glassSurface(Capsule(), strong: true, elevated: true)
                }
                .padding(.horizontal, 10)
                .padding(.top, 9)
                Spacer(minLength: 0)
                HStack {
                    Spacer()
                    VisualizerResizeGrip(color: colors.dark ? .white : .black)
                        .padding(.trailing, 7)
                        .padding(.bottom, 7)
                        .allowsHitTesting(false)
                }
            }
            // Griff oben in der Mitte: zeigt, dass sich das Fenster verschieben lässt
            VStack {
                Capsule()
                    .fill((colors.dark ? Color.white : Color.black).opacity(colors.dark ? 0.55 : 0.30))
                    .frame(width: 34, height: 4)
                    .padding(.top, 4)
                Spacer()
            }
            .allowsHitTesting(false)
        }
    }
}

/// Unsichtbare Griffe an Kanten (6 pt) und Ecken (16 pt) mit dem passenden Mauszeiger.
struct VisualizerResizeHandles: View {
    struct Edges: OptionSet, Hashable {
        let rawValue: Int
        static let left = Edges(rawValue: 1)
        static let right = Edges(rawValue: 2)
        static let top = Edges(rawValue: 4)
        static let bottom = Edges(rawValue: 8)
    }

    var onChange: (Edges, CGSize) -> Void
    var onEnd: () -> Void

    private static let edge: CGFloat = 6
    private static let cornerSize: CGFloat = 16

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let e = Self.edge, c = Self.cornerSize
            ZStack(alignment: .topLeading) {
                handle([.top], width: max(0, w - 2 * c), height: e).offset(x: c, y: -e / 2)
                handle([.bottom], width: max(0, w - 2 * c), height: e).offset(x: c, y: h - e / 2)
                handle([.left], width: e, height: max(0, h - 2 * c)).offset(x: -e / 2, y: c)
                handle([.right], width: e, height: max(0, h - 2 * c)).offset(x: w - e / 2, y: c)
                handle([.top, .left], width: c, height: c).offset(x: -e / 2, y: -e / 2)
                handle([.top, .right], width: c, height: c).offset(x: w - c + e / 2, y: -e / 2)
                handle([.bottom, .left], width: c, height: c).offset(x: -e / 2, y: h - c + e / 2)
                handle([.bottom, .right], width: c, height: c).offset(x: w - c + e / 2, y: h - c + e / 2)
            }
        }
    }

    private func handle(_ edges: Edges, width: CGFloat, height: CGFloat) -> some View {
        Color.clear
            .frame(width: width, height: height)
            .contentShape(Rectangle())
            .modifier(HoverCursor(cursor: Self.cursor(edges)))
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { onChange(edges, $0.translation) }
                    .onEnded { _ in onEnd() }
            )
            .accessibilityHidden(true)
    }

    static func cursor(_ edges: Edges) -> NSCursor {
        if #available(macOS 15.0, *) {
            let position: NSCursor.FrameResizePosition
            switch edges {
            case [.top]: position = .top
            case [.bottom]: position = .bottom
            case [.left]: position = .left
            case [.right]: position = .right
            case [.top, .left]: position = .topLeft
            case [.top, .right]: position = .topRight
            case [.bottom, .left]: position = .bottomLeft
            default: position = .bottomRight
            }
            return NSCursor.frameResize(position: position, directions: .all)
        }
        if edges == [.left] || edges == [.right] { return .resizeLeftRight }
        if edges == [.top] || edges == [.bottom] { return .resizeUpDown }
        return .crosshair
    }
}

/// Mauszeiger beim Darüberfahren (ausgeglichen: jedes Setzen wird wieder aufgehoben).
private struct HoverCursor: ViewModifier {
    let cursor: NSCursor
    @State private var pushed = false

    func body(content: Content) -> some View {
        content
            .onHover { inside in
                if inside, !pushed {
                    cursor.push()
                    pushed = true
                } else if !inside, pushed {
                    NSCursor.pop()
                    pushed = false
                }
            }
            .onDisappear {
                if pushed {
                    NSCursor.pop()
                    pushed = false
                }
            }
    }
}

/// Dezentes Zeichen unten rechts: hier lässt sich die Größe ziehen.
private struct VisualizerResizeGrip: View {
    var color: Color = .white

    var body: some View {
        Canvas { ctx, size in
            for i in 0..<2 {
                let o = CGFloat(i) * 4.5
                var p = Path()
                p.move(to: CGPoint(x: size.width - 1, y: o + 1))
                p.addLine(to: CGPoint(x: o + 1, y: size.height - 1))
                ctx.stroke(p, with: .color(color.opacity(0.6)), style: StrokeStyle(lineWidth: 1.4, lineCap: .round))
            }
        }
        .frame(width: 11, height: 11)
    }
}
