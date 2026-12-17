import SwiftUI
import AppKit
import MLStudio

// Audio Studio 2.8 – Bausteine der Schnitt-Timeline: Werkzeugleiste (Schnitt setzen, Entfernen, Nur Markierung
// behalten, Wiederherstellen, Rückgängig/Wiederherstellen, Zurücksetzen, Vorhören Original/Ergebnis), Ergebnisleiste,
// Schnittliste mit genauen Zeiten sowie die Darstellung entfernter Bereiche, Markierungen und Schnittpunkte.

// MARK: - Werkzeugleiste

struct StudioCutToolbar: View {
    @ObservedObject var studio: StudioModel
    @Environment(\.musicColors) private var colors

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                tools
                Spacer(minLength: 8)
                summary
                previewToggle
            }
            VStack(alignment: .leading, spacing: 10) {
                tools
                HStack(spacing: 10) {
                    summary
                    Spacer(minLength: 8)
                    previewToggle
                }
            }
        }
    }

    private var tools: some View {
        HStack(spacing: 6) {
            CutToolButton(icon: Icons.cut, title: "Schnitt setzen", help: "Schnitt am Abspielkopf setzen (B)") {
                studio.addCutMarkerAtPlayhead()
            }
            CutToolButton(icon: Icons.delete, title: "Entfernen", help: "Markierte Bereiche entfernen (⌫)", prominent: !studio.marks.isEmpty) {
                studio.removeMarked()
            }
            .disabled(studio.marks.isEmpty)
            CutToolButton(icon: Icons.fitWidth, title: "Nur Markierung behalten", help: "Alles außer den Markierungen entfernen") {
                studio.keepMarked()
            }
            .disabled(studio.marks.isEmpty)
            CutToolButton(icon: Icons.restore, title: "Wiederherstellen", help: "Entfernte Teile in den Markierungen wiederherstellen") {
                studio.restoreMarked()
            }
            .disabled(!studio.marksTouchRemoved)
            Rectangle().fill(colors.hairline).frame(width: 1, height: 20).padding(.horizontal, 2)
            IconTap(icon: Icons.undo, label: "Rückgängig (⌘Z)", tint: colors.textPrimary, iconSize: 17, touch: 30) {
                studio.undoCut()
            }
            .disabled(!studio.canUndoCut)
            IconTap(icon: Icons.undo, label: "Wiederherstellen (⇧⌘Z)", tint: colors.textPrimary, iconSize: 17, touch: 30) {
                studio.redoCut()
            }
            .scaleEffect(x: -1, y: 1)
            .disabled(!studio.canRedoCut)
            IconTap(icon: Icons.restart, label: "Gesamten Schnitt zurücksetzen", tint: colors.textSecondary, iconSize: 17, touch: 30) {
                studio.resetCuts()
            }
            .disabled(studio.cutIsPristine)
        }
        .fixedSize()
    }

    @ViewBuilder
    private var summary: some View {
        if let text = studio.cutSummaryText {
            HStack(spacing: 6) {
                Icon(Icons.cut, size: 13, color: colors.accentText)
                Text(text)
                    .textStyle(Typo.labelMedium)
                    .monospacedDigit()
                    .foregroundColor(colors.textPrimary)
                    .lineLimit(1)
            }
            .fixedSize()
            .accessibilityElement(children: .combine)
        } else if !studio.marks.isEmpty {
            Text(markText)
                .textStyle(Typo.labelMedium)
                .monospacedDigit()
                .foregroundColor(colors.textSecondary)
                .lineLimit(1)
                .fixedSize()
        } else {
            Text("Ziehen markiert einen Bereich · zwei Schnitte (B) markieren auf Wunsch den Bereich dazwischen")
                .textStyle(Typo.labelSmall)
                .foregroundColor(colors.textTertiary)
                .lineLimit(1)
        }
    }

    private var markText: String {
        let total = studio.marks.reduce(0) { $0 + $1.length }
        let n = studio.marks.count
        return "\(n == 1 ? "1 Markierung" : "\(n) Markierungen") · \(StudioTime.format(total))"
    }

    private var previewToggle: some View {
        SegmentedControl(options: [false, true], selection: Binding(get: { studio.previewResult }, set: { studio.previewResult = $0 }),
                         label: { $0 ? "Ergebnis" : "Original" }, height: 28)
            .frame(width: 170)
            .disabled(!studio.hasCutRemovals)
            .opacity(studio.hasCutRemovals ? 1 : 0.5)
            .help("Vorhören: das fertige Ergebnis (entfernte Bereiche übersprungen) oder das Original")
    }
}

/// Kompakte Werkzeug-Schaltfläche mit Symbol und kurzem Text.
private struct CutToolButton: View {
    @Environment(\.musicColors) private var colors
    @Environment(\.isEnabled) private var enabled
    let icon: String
    let title: String
    let help: String
    var prominent = false
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Icon(icon, size: 14, color: foreground)
                Text(title)
                    .textStyle(Typo.labelMedium)
                    .foregroundColor(foreground)
                    .lineLimit(1)
            }
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(Capsule().fill(background))
            .overlay(Capsule().fill(Color.white.opacity(hover && enabled ? (colors.dark ? 0.05 : 0.12) : 0)))
            .contentShape(Capsule())
        }
        .buttonStyle(PressScaleStyle(scale: 0.95))
        .onHover { hover = $0 }
        .help(help)
        .accessibilityLabel(title)
        .animation(Motion.easeOut(), value: prominent)
    }

    private var foreground: Color {
        let c = prominent ? colors.onAccent : colors.textPrimary
        return enabled ? c : colors.textPrimary.opacity(0.32)
    }

    private var background: Color {
        if prominent && enabled { return colors.accent }
        return colors.dark ? Color.white.opacity(0.07) : colors.textPrimary.opacity(0.05)
    }
}

// MARK: - Ergebnisleiste

/// Das Ergebnis in Kurzform: die behaltenen Abschnitte direkt hintereinander, maßstäblich – zeigt, wie der fertige
/// Titel zusammengesetzt wird.
struct StudioResultStrip: View {
    @ObservedObject var studio: StudioModel
    @Environment(\.musicColors) private var colors

    var body: some View {
        let cuts = studio.cutList
        let segs = cuts.keptSegments
        let total = max(cuts.resultDuration, 0.001)
        HStack(spacing: 8) {
            Text("Ergebnis")
                .textStyle(Typo.labelSmall)
                .foregroundColor(colors.textSecondary)
                .fixedSize()
            GeometryReader { geo in
                let gap: CGFloat = 3
                let usable = max(geo.size.width - gap * CGFloat(max(segs.count - 1, 0)), 1)
                HStack(spacing: gap) {
                    ForEach(Array(segs.enumerated()), id: \.offset) { i, s in
                        let w = max(CGFloat(s.length / total) * usable, 3)
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(colors.accent.opacity(i % 2 == 0 ? 0.85 : 0.62))
                            .frame(width: w)
                            .overlay(
                                Group {
                                    if w > 54 {
                                        Text(StudioTime.format(s.length, millis: false))
                                            .font(Typo.inter(10, .semibold))
                                            .monospacedDigit()
                                            .foregroundColor(colors.onAccent)
                                    }
                                }
                            )
                            .help("Abschnitt \(i + 1): \(StudioTime.format(s.start)) – \(StudioTime.format(s.end)) (\(StudioTime.format(s.length)))")
                    }
                }
            }
            .frame(height: 16)
            Text(StudioTime.format(cuts.resultDuration))
                .textStyle(Typo.labelSmall)
                .monospacedDigit()
                .foregroundColor(colors.textPrimary)
                .fixedSize()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Ergebnis: \(segs.count) Abschnitte, zusammen \(StudioTime.format(cuts.resultDuration, millis: false))")
    }
}

// MARK: - Schnittliste

/// Entfernte Bereiche mit genauen Zeiten (änderbar) und „Wiederherstellen“ je Bereich.
struct StudioCutList: View {
    @ObservedObject var studio: StudioModel
    @Environment(\.musicColors) private var colors
    @State private var expanded = true

    var body: some View {
        let removed = studio.removedRanges
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(Motion.easeOut(Motion.short)) { expanded.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Icon(expanded ? Icons.expandMore : Icons.chevronRight, size: 16, color: colors.textSecondary)
                    Text("Entfernte Bereiche (\(removed.count))")
                        .textStyle(Typo.labelLarge)
                        .foregroundColor(colors.textPrimary)
                    Text("· zusammen \(StudioTime.format(removed.reduce(0) { $0 + $1.length }))")
                        .textStyle(Typo.labelMedium)
                        .monospacedDigit()
                        .foregroundColor(colors.textSecondary)
                    Spacer()
                    if expanded && removed.count > 1 {
                        Button("Alle wiederherstellen") { studio.restoreAllRemoved() }
                            .buttonStyle(.plain)
                            .textStyle(Typo.labelMedium)
                            .foregroundColor(colors.accentText)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if expanded {
                VStack(spacing: 6) {
                    ForEach(Array(removed.enumerated()), id: \.offset) { i, r in
                        row(index: i, range: r)
                    }
                }
                .transition(.opacity)
            }
        }
    }

    private func row(index i: Int, range r: TrimRange) -> some View {
        let d = studio.duration
        return HStack(spacing: 8) {
            Text("\(i + 1)")
                .font(Typo.inter(11, .semibold))
                .monospacedDigit()
                .foregroundColor(colors.textSecondary)
                .frame(width: 20, alignment: .trailing)
            StudioTimeField(value: r.start, label: "Anfang des entfernten Bereichs \(i + 1)") { v in
                studio.setRemovedRange(at: i, to: TrimRange(start: min(max(0, v), d), end: r.end))
            }
            .frame(width: 98, height: 28)
            .modifier(StudioTimeFieldChrome())
            Text("–").foregroundColor(colors.textTertiary)
            StudioTimeField(value: r.end, label: "Ende des entfernten Bereichs \(i + 1)") { v in
                studio.setRemovedRange(at: i, to: TrimRange(start: r.start, end: min(max(0, v), d)))
            }
            .frame(width: 98, height: 28)
            .modifier(StudioTimeFieldChrome())
            Text(StudioTime.format(r.length))
                .textStyle(Typo.labelMedium)
                .monospacedDigit()
                .foregroundColor(colors.textSecondary)
                .frame(width: 84, alignment: .leading)
            Spacer(minLength: 4)
            IconTap(icon: Icons.play, label: "Ab hier vorhören", tint: colors.textSecondary, iconSize: 15, touch: 28) {
                studio.seek(to: max(0, r.start - 2))
                if !studio.playback.playing { studio.togglePreview() }
            }
            IconTap(icon: Icons.restore, label: "Bereich wiederherstellen", tint: colors.accentText, iconSize: 15, touch: 28) {
                studio.restoreRemoved(at: i)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(colors.textPrimary.opacity(colors.dark ? 0.04 : 0.025)))
    }
}

// MARK: - Darstellung in der Wellenform

/// Entfernter Bereich: abgedunkelt, schraffiert, mit gestrichelten Rändern und Länge – deutlich anders als die
/// behaltenen Abschnitte.
struct RemovedRangeOverlay: View {
    @Environment(\.musicColors) private var colors
    let width: CGFloat
    let height: CGFloat
    let length: Double
    var active = false

    var body: some View {
        ZStack(alignment: .top) {
            Rectangle()
                .fill(colors.background.opacity(colors.dark ? 0.45 : 0.55))
            Canvas { ctx, size in
                let path = CGMutablePath()
                var x: CGFloat = -size.height
                while x < size.width {
                    path.move(to: CGPoint(x: x, y: size.height))
                    path.addLine(to: CGPoint(x: x + size.height, y: 0))
                    x += 9
                }
                ctx.stroke(Path(path), with: .color(colors.danger.opacity(colors.dark ? 0.22 : 0.16)), lineWidth: 1)
            }
            .clipped()
            HStack(spacing: 0) {
                DashedEdge(color: colors.danger.opacity(active ? 0.95 : 0.6))
                Spacer(minLength: 0)
                DashedEdge(color: colors.danger.opacity(active ? 0.95 : 0.6))
            }
            if width > 64 {
                HStack(spacing: 4) {
                    Icon(Icons.cut, size: 11, color: colors.danger)
                    Text("−\(StudioTime.format(length, millis: length < 10))")
                        .font(Typo.inter(10, .semibold))
                        .monospacedDigit()
                        .foregroundColor(colors.danger)
                }
                .padding(.horizontal, 7)
                .frame(height: 18)
                .background(Capsule().fill(colors.surface.opacity(0.92)))
                .overlay(Capsule().strokeBorder(colors.danger.opacity(0.35), lineWidth: 0.8))
                .padding(.top, 6)
                .fixedSize()
            }
        }
        .frame(width: width, height: height)
        .allowsHitTesting(false)
    }
}

/// Gestrichelte senkrechte Linie (Rand eines entfernten Bereichs, Schnittpunkt).
struct DashedEdge: View {
    let color: Color
    var lineWidth: CGFloat = 1.5

    var body: some View {
        GeometryReader { geo in
            Path { p in
                p.move(to: CGPoint(x: lineWidth / 2, y: 0))
                p.addLine(to: CGPoint(x: lineWidth / 2, y: geo.size.height))
            }
            .stroke(color, style: StrokeStyle(lineWidth: lineWidth, dash: [4, 3]))
        }
        .frame(width: lineWidth)
    }
}

/// Markierter Bereich: helle Fläche mit Rahmen (Auswahl zum Entfernen oder Behalten).
struct MarkOverlay: View {
    @Environment(\.musicColors) private var colors
    let width: CGFloat
    let height: CGFloat

    var body: some View {
        RoundedRectangle(cornerRadius: 5, style: .continuous)
            .fill(colors.textPrimary.opacity(colors.dark ? 0.12 : 0.07))
            .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(colors.textPrimary.opacity(0.65), lineWidth: 1.5))
            .frame(width: max(width, 2), height: height)
            .allowsHitTesting(false)
    }
}

/// Schnittpunkt: gestrichelte Linie mit kleiner Raute oben.
struct CutMarkerView: View {
    @Environment(\.musicColors) private var colors
    let height: CGFloat
    var active = false

    var body: some View {
        ZStack(alignment: .top) {
            DashedEdge(color: colors.textPrimary.opacity(active ? 0.95 : 0.7), lineWidth: active ? 2 : 1.5)
                .frame(height: height)
            Rectangle()
                .fill(colors.textPrimary.opacity(active ? 1 : 0.85))
                .frame(width: 8, height: 8)
                .rotationEffect(.degrees(45))
                .offset(y: -4)
        }
        .frame(width: 10, height: height)
        .allowsHitTesting(false)
    }
}
