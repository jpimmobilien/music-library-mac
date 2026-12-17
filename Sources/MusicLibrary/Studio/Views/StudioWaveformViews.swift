import SwiftUI
import AppKit
import MLStudio

// Audio Studio – Wellenform-Editor: Zeitlineal, symmetrische Balken (nur die sichtbaren Spalten), Auswahl mit
// zwei Griffen, Abspielkopf (eigene kleine Ansicht – nur sie beobachtet `StudioPlayback`), Zoom per Regler,
// Trackpad und ⌘-Mausrad, horizontales Verschieben, Übersicht beim Zoomen.

// MARK: - Karte

struct StudioEditorCard: View {
    @ObservedObject var studio: StudioModel
    @Environment(\.musicColors) private var colors

    var body: some View {
        let ready = studio.waveform != nil && !studio.needsPreparation
        StudioCard(icon: studio.isLibraryTrack ? Icons.cut : Icons.waveform, title: "Schnitt", subtitle: subtitle) {
            StudioZoomControls(studio: studio)
                .disabled(!ready)
                .opacity(ready ? 1 : 0.5)
        } content: {
            VStack(alignment: .leading, spacing: 14) {
                if studio.needsPreparation {
                    StudioPreparePanel(studio: studio)
                } else if let wf = studio.waveform {
                    StudioWaveformEditor(studio: studio, waveform: wf)
                } else {
                    StudioWaveformPlaceholder(progress: studio.waveformProgress)
                }
                if ready {
                    StudioCutToolbar(studio: studio)
                    if studio.hasCutRemovals {
                        StudioResultStrip(studio: studio)
                            .transition(.opacity)
                    }
                }
                StudioTransportBar(studio: studio)
                    .disabled(!ready)
                if ready && !studio.removedRanges.isEmpty {
                    StudioCutList(studio: studio)
                        .transition(.opacity)
                }
            }
            .animation(Motion.easeOut(Motion.short), value: studio.hasCutRemovals)
            .animation(Motion.easeOut(Motion.short), value: studio.removedRanges.isEmpty)
        }
    }

    private var subtitle: String {
        if studio.needsPreparation { return "Zum Schneiden die Audiospur laden – oder direkt die ganze Datei exportieren" }
        if studio.waveform == nil { return "Wellenform wird vorbereitet" }
        let sel = studio.shownSelection
        let outer = studio.exportWholeFile
            ? "Ganze Datei · \(StudioTime.format(studio.duration, millis: false))"
            : "\(StudioTime.format(sel.start)) – \(StudioTime.format(sel.end)) · Länge \(StudioTime.format(sel.length))"
        if let cut = studio.cutSummaryText { return "\(outer) · \(cut)" }
        return outer
    }
}

enum WaveformMetrics {
    static let ruler: CGFloat = 20
    /// Höhe der Wellenform (niedriger bei kleinen Fenstern, siehe `studioWaveHeight`).
    static let wave: CGFloat = 156
    static let compactWave: CGFloat = 116
    static let handleHit: CGFloat = 10
}

private struct StudioWaveHeightKey: EnvironmentKey {
    static let defaultValue: CGFloat = WaveformMetrics.wave
}

extension EnvironmentValues {
    /// Höhe der Wellenform im Editor.
    var studioWaveHeight: CGFloat {
        get { self[StudioWaveHeightKey.self] }
        set { self[StudioWaveHeightKey.self] = newValue }
    }
}

// MARK: - Editor

struct StudioWaveformEditor: View {
    @ObservedObject var studio: StudioModel
    let waveform: WaveformData
    @Environment(\.musicColors) private var colors
    @Environment(\.studioWaveHeight) private var waveHeight
    @StateObject private var input = WaveformInputMonitor()
    /// Bereich während des Ziehens (Auswahl, Markierung oder entfernter Bereich – je nach `mode`); wird beim Loslassen
    /// übernommen – flüssig, ohne das ganze Studio neu zu zeichnen.
    @State private var live: TrimRange?
    /// Schnittpunkt während des Ziehens.
    @State private var liveMarker: Double?
    @State private var mode: DragMode?
    @State private var resizeCursor = false

    private enum DragMode: Equatable {
        /// Griff der Auswahl (Anfang/Ende) ziehen; `fixed` = der andere, feststehende Rand.
        case handle(fixed: Double, moving: Double)
        /// Rand eines entfernten Bereichs ziehen.
        case removedEdge(index: Int, fixed: Double, moving: Double)
        /// Schnittpunkt verschieben (Markierungsränder darauf gehen mit).
        case marker(original: Double)
        /// Rand einer Markierung ziehen (verlängern, verkürzen).
        case markEdge(index: Int, fixed: Double, moving: Double)
        /// Neue Markierung ab `anchor` (⌘: zusätzlich zu den vorhandenen).
        case create(anchor: Double, additive: Bool)
        /// Maustaste gedrückt, noch nicht bewegt (Klick = Abspielkopf setzen, Doppelklick = Abschnitt markieren).
        case pending(at: Double, additive: Bool)
    }

    /// Was unter dem Zeiger liegt (Griffe, Ränder entfernter Bereiche, Schnittpunkte).
    private enum Hit {
        case handle(fixed: Double, moving: Double)
        case removedEdge(index: Int, fixed: Double, moving: Double)
        case marker(Double)
        case markEdge(index: Int, fixed: Double, moving: Double)
    }

    var body: some View {
        VStack(spacing: 8) {
            GeometryReader { geo in
                let width = max(geo.size.width, 1)
                let range = studio.visibleRange
                let sel = handleLive ?? studio.shownSelection
                let x0 = x(for: sel.start, range: range, width: width)
                let x1 = x(for: sel.end, range: range, width: width)
                ZStack(alignment: .topLeading) {
                    WaveformRuler(range: range, label: colors.textTertiary, tick: colors.textPrimary.opacity(0.22))
                        .equatable()
                        .frame(width: width, height: WaveformMetrics.ruler)
                    waveArea(width: width, range: range, sel: sel, x0: x0, x1: x1)
                        .offset(y: WaveformMetrics.ruler)
                }
                .frame(width: width, height: WaveformMetrics.ruler + waveHeight, alignment: .topLeading)
                .contentShape(Rectangle())
                .gesture(dragGesture(width: width, range: range, sel: sel, x0: x0, x1: x1))
                .onContinuousHover(coordinateSpace: .local) { phase in
                    switch phase {
                    case .active(let p):
                        input.hoverX = p.x
                        setResizeCursor(hit(at: p, range: range, width: width, sel: sel, x0: x0, x1: x1) != nil)
                    case .ended:
                        input.hoverX = nil
                        setResizeCursor(false)
                    }
                }
                // 2.8.1: Abfrage nach zwei neuen Schnittpunkten – über der Wellenform, außerhalb ihrer Geste
                .overlay(alignment: .topLeading) {
                    if let pair = studio.cutPairPrompt {
                        let mid = x(for: (pair.start + pair.end) / 2, range: range, width: width)
                        CutPairPromptView(range: pair,
                                          onYes: { studio.answerCutPairPrompt(select: true) },
                                          onNo: { studio.answerCutPairPrompt(select: false) })
                            .offset(x: min(max(mid - CutPairPromptView.width / 2, 4), max(4, width - CutPairPromptView.width - 4)),
                                    y: WaveformMetrics.ruler + 10)
                            .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .top)))
                    }
                }
                .animation(Motion.easeOut(Motion.short), value: studio.cutPairPrompt)
                .onAppear { input.width = width }
                .onChange(of: width) { input.width = $0 }
            }
            .frame(height: WaveformMetrics.ruler + waveHeight)
            if studio.zoom > 1.01 {
                WaveformOverview(studio: studio, waveform: waveform)
                    .frame(height: 30)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .animation(Motion.easeOut(Motion.short), value: studio.zoom > 1.01)
        .onAppear {
            input.studio = studio
            input.install()
        }
        .onDisappear {
            input.uninstall()
            setResizeCursor(false)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Wellenform")
        .accessibilityValue(accessibilityValue)
        .accessibilityHint("Ziehen markiert einen Bereich, ⌘-Ziehen einen weiteren, Doppelklick markiert einen Abschnitt. B setzt einen Schnitt am Abspielkopf; nach zwei neuen Schnitten fragt das Studio, ob der Bereich dazwischen markiert werden soll. Die Entfernen-Taste schneidet Markierungen heraus. Klicken setzt den Abspielkopf.")
    }

    private var accessibilityValue: String {
        var parts: [String] = []
        parts.append(studio.exportWholeFile ? "Ganze Datei" : "Von \(StudioTime.format(studio.selection.start)) bis \(StudioTime.format(studio.selection.end))")
        if let summary = studio.cutSummaryText { parts.append(summary) }
        if !studio.marks.isEmpty { parts.append(studio.marks.count == 1 ? "1 Markierung" : "\(studio.marks.count) Markierungen") }
        return parts.joined(separator: ", ")
    }

    // MARK: Angezeigter Zustand (während des Ziehens mit dem gezogenen Wert)

    private var handleLive: TrimRange? {
        if case .handle? = mode { return live }
        return nil
    }

    private var shownRemoved: [TrimRange] {
        var r = studio.removedRanges
        if case .removedEdge(let i, _, _)? = mode, let live, r.indices.contains(i) { r[i] = live }
        return r
    }

    private var shownMarks: [TrimRange] {
        if case .create(_, let additive)? = mode, let live { return (additive ? studio.marks : []) + [live] }
        if case .markEdge(let i, _, _)? = mode, let live, studio.marks.indices.contains(i) {
            var m = studio.marks
            m[i] = live
            return m
        }
        // Schnittpunkt wird gezogen: Markierungsränder auf ihm gehen mit
        if case .marker(let original)? = mode, let liveMarker {
            return StudioModel.movingEdges(of: studio.marks, from: original, to: liveMarker)
        }
        return studio.marks
    }

    private var shownMarkers: [Double] {
        guard case .marker(let original)? = mode, let liveMarker else { return studio.cutMarkers }
        var m = studio.cutMarkers
        if let i = m.indices.min(by: { abs(m[$0] - original) < abs(m[$1] - original) }) { m[i] = liveMarker }
        return m
    }

    private var draggedRemovedIndex: Int? {
        if case .removedEdge(let i, _, _)? = mode, live != nil { return i }
        return nil
    }

    @ViewBuilder
    private func waveArea(width: CGFloat, range: ClosedRange<Double>, sel: TrimRange, x0: CGFloat, x1: CGFloat) -> some View {
        let h = waveHeight
        let bx0 = min(max(x0, 0), width)
        let bx1 = min(max(x1, 0), width)
        let removed = shownRemoved
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(colors.textPrimary.opacity(colors.dark ? 0.05 : 0.035))
            Rectangle()
                .fill(colors.textPrimary.opacity(0.08))
                .frame(width: width, height: 1)
                .offset(y: h / 2 - 0.5)
            // Auswahl: zarte Fläche mit Rahmen oben und unten
            if bx1 - bx0 > 0.5 {
                ZStack(alignment: .top) {
                    Rectangle().fill(colors.accent.opacity(colors.dark ? 0.15 : 0.10))
                    Rectangle().fill(colors.accent).frame(height: 2)
                    Rectangle().fill(colors.accent).frame(height: 2).offset(y: h - 2)
                }
                .frame(width: bx1 - bx0, height: h)
                .offset(x: bx0)
            }
            WaveformCanvas(waveform: waveform, range: range, selection: sel, fadeIn: studio.fadeIn, fadeOut: studio.fadeOut,
                           selected: colors.accent, muted: colors.textPrimary.opacity(colors.dark ? 0.30 : 0.24),
                           removed: removed.sorted { $0.start < $1.start })
                .equatable()
                .frame(width: width, height: h)
            // Entfernte Bereiche: abgedunkelt und schraffiert, mit Länge
            ForEach(Array(removed.enumerated()), id: \.offset) { i, r in
                let rx0 = x(for: r.start, range: range, width: width)
                let rx1 = x(for: r.end, range: range, width: width)
                if rx1 >= 0, rx0 <= width {
                    let a = max(rx0, 0), b = min(rx1, width)
                    RemovedRangeOverlay(width: max(b - a, 1.5), height: h, length: r.length, active: draggedRemovedIndex == i)
                        .offset(x: a)
                }
            }
            // Bereich der offenen Abfrage (gestrichelt)
            if let pair = studio.cutPairPrompt {
                let px0 = x(for: pair.start, range: range, width: width)
                let px1 = x(for: pair.end, range: range, width: width)
                if px1 >= 0, px0 <= width {
                    let a = max(px0, 0), b = min(px1, width)
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .strokeBorder(colors.accent, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                        .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(colors.accent.opacity(0.06)))
                        .frame(width: max(b - a, 2), height: h)
                        .offset(x: a)
                        .allowsHitTesting(false)
                }
            }
            // Markierungen (zum Entfernen oder Behalten)
            ForEach(Array(shownMarks.enumerated()), id: \.offset) { _, m in
                let mx0 = x(for: m.start, range: range, width: width)
                let mx1 = x(for: m.end, range: range, width: width)
                if mx1 >= 0, mx0 <= width {
                    let a = max(mx0, 0), b = min(mx1, width)
                    MarkOverlay(width: b - a, height: h)
                        .offset(x: a)
                }
            }
            // Schnittpunkte
            ForEach(Array(shownMarkers.enumerated()), id: \.offset) { _, t in
                let mx = x(for: t, range: range, width: width)
                if mx >= -6, mx <= width + 6 {
                    CutMarkerView(height: h, active: isDraggingMarker(t))
                        .offset(x: mx - 5)
                }
            }
            if x0 >= -WaveformMetrics.handleHit, x0 <= width + WaveformMetrics.handleHit {
                TrimHandle(active: isDragging(edge: sel.start), height: h)
                    .offset(x: x0 - 8)
            }
            if x1 >= -WaveformMetrics.handleHit, x1 <= width + WaveformMetrics.handleHit {
                TrimHandle(active: isDragging(edge: sel.end), height: h)
                    .offset(x: x1 - 8)
            }
            WaveformPlayhead(playback: studio.playback, range: range, width: width, height: h)
            if let label = dragLabel() {
                Text(label.text)
                    .font(Typo.inter(11, .semibold))
                    .monospacedDigit()
                    .foregroundColor(label.danger ? .white : colors.onAccent)
                    .padding(.horizontal, 8)
                    .frame(height: 22)
                    .background(Capsule().fill(label.danger ? colors.danger : colors.accent))
                    .fixedSize()
                    .offset(x: min(max(x(for: label.at, range: range, width: width) - 40, 2), max(2, width - 190)), y: 8)
                    .allowsHitTesting(false)
            }
        }
        .frame(width: width, height: h, alignment: .topLeading)
    }

    // MARK: Gesten

    private func hit(at p: CGPoint, range: ClosedRange<Double>, width: CGFloat, sel: TrimRange, x0: CGFloat, x1: CGFloat) -> Hit? {
        guard p.y > WaveformMetrics.ruler else { return nil }
        var best: (hit: Hit, distance: CGFloat)?
        func consider(_ h: Hit, _ d: CGFloat, within limit: CGFloat) {
            guard d <= limit else { return }
            if let b = best, b.distance <= d { return }
            best = (h, d)
        }
        consider(.handle(fixed: sel.end, moving: sel.start), abs(p.x - x0), within: WaveformMetrics.handleHit)
        consider(.handle(fixed: sel.start, moving: sel.end), abs(p.x - x1), within: WaveformMetrics.handleHit)
        for (i, r) in studio.removedRanges.enumerated() {
            consider(.removedEdge(index: i, fixed: r.end, moving: r.start), abs(p.x - x(for: r.start, range: range, width: width)), within: 7)
            consider(.removedEdge(index: i, fixed: r.start, moving: r.end), abs(p.x - x(for: r.end, range: range, width: width)), within: 7)
        }
        for m in studio.cutMarkers {
            consider(.marker(m), abs(p.x - x(for: m, range: range, width: width)), within: 6)
        }
        // Ränder von Markierungen (liegt ein Schnittpunkt darauf, gewinnt der Schnittpunkt – die Markierung folgt ihm)
        for (i, m) in studio.marks.enumerated() {
            for (edge, other) in [(m.start, m.end), (m.end, m.start)] where !studio.cutMarkers.contains(where: { abs($0 - edge) < 0.0005 }) {
                consider(.markEdge(index: i, fixed: other, moving: edge), abs(p.x - x(for: edge, range: range, width: width)), within: 6)
            }
        }
        return best?.hit
    }

    private func dragGesture(width: CGFloat, range: ClosedRange<Double>, sel: TrimRange, x0: CGFloat, x1: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { g in
                let flags = NSEvent.modifierFlags
                // Einrasten an Kanten, Schnittpunkten und Abspielkopf (6 px); ⌥ schaltet es aus
                let tolerance = flags.contains(.option) ? 0 : Double(6 / width) * (range.upperBound - range.lowerBound)
                let snapped = { (t: Double, excluding: Double?) -> Double in
                    snap(t, tolerance: tolerance, excluding: excluding)
                }
                let t = time(at: g.location.x, range: range, width: width)
                let moved = abs(g.translation.width) > 0.5
                if mode == nil {
                    switch hit(at: g.startLocation, range: range, width: width, sel: sel, x0: x0, x1: x1) {
                    case .handle(let fixed, let moving)?:
                        mode = .handle(fixed: fixed, moving: moving)
                    case .removedEdge(let i, let fixed, let moving)?:
                        mode = .removedEdge(index: i, fixed: fixed, moving: moving)
                    case .marker(let m)?:
                        mode = .marker(original: m)
                    case .markEdge(let i, let fixed, let moving)?:
                        mode = .markEdge(index: i, fixed: fixed, moving: moving)
                    case nil:
                        mode = .pending(at: time(at: g.startLocation.x, range: range, width: width), additive: flags.contains(.command))
                    }
                }
                switch mode {
                case .handle(let fixed, let moving)?:
                    guard moved || live != nil else { return }
                    live = ordered(fixed, snapped(t, moving))
                case .removedEdge(_, let fixed, let moving)?:
                    guard moved || live != nil else { return }
                    live = ordered(fixed, snapped(t, moving))
                case .marker(let original)?:
                    guard moved || liveMarker != nil else { return }
                    liveMarker = snapped(t, original)
                case .markEdge(_, let fixed, let moving)?:
                    guard moved || live != nil else { return }
                    live = ordered(fixed, snapped(t, moving))
                case .pending(let a, let additive)?:
                    if abs(g.translation.width) > 3 {
                        let anchor = snapped(a, nil)
                        mode = .create(anchor: anchor, additive: additive)
                        live = ordered(anchor, snapped(t, nil))
                    }
                case .create(let a, _)?:
                    live = ordered(a, snapped(t, nil))
                case nil:
                    break
                }
            }
            .onEnded { _ in
                switch mode {
                case .pending(let a, let additive)?:
                    let clicks = NSApp.currentEvent?.clickCount ?? 1
                    if clicks >= 2 {
                        studio.markPiece(at: a, additive: additive)
                    } else {
                        if !additive { studio.clearMarks() }
                        studio.seek(to: a)
                    }
                case .handle?:
                    if let l = live, l.length >= 0.01 {
                        studio.setSelection(start: l.start, end: l.end)
                    }
                case .removedEdge(let i, _, _)?:
                    if let l = live {
                        // Auf null zusammengeschoben: Bereich wiederherstellen
                        if l.length >= CutList.minimumLength { studio.setRemovedRange(at: i, to: l) } else { studio.restoreRemoved(at: i) }
                    }
                case .marker(let original)?:
                    if let m = liveMarker {
                        studio.moveCutMarker(from: original, to: m)
                    } else if NSEvent.modifierFlags.contains(.option) {
                        // ⌥-Klick auf einen Schnittpunkt entfernt ihn
                        studio.removeCutMarker(near: original, tolerance: 0.0005)
                    } else {
                        studio.seek(to: original)
                    }
                case .markEdge(let i, _, _)?:
                    if let l = live { studio.setMark(at: i, to: l) }
                case .create(_, let additive)?:
                    if let l = live { studio.mark(l, additive: additive) }
                case nil:
                    break
                }
                live = nil
                liveMarker = nil
                mode = nil
            }
    }

    private func ordered(_ a: Double, _ b: Double) -> TrimRange {
        TrimRange(start: min(a, b), end: max(a, b))
    }

    private func snap(_ t: Double, tolerance: Double, excluding: Double?) -> Double {
        tolerance > 0 ? studio.snapCutTime(t, tolerance: tolerance, excluding: excluding) : t
    }

    private func isDragging(edge: Double) -> Bool {
        guard case .handle(let fixed, _)? = mode, live != nil else { return false }
        return abs(fixed - edge) > 1e-9
    }

    private func isDraggingMarker(_ t: Double) -> Bool {
        guard case .marker? = mode, let liveMarker else { return false }
        return abs(liveMarker - t) < 1e-9
    }

    private func dragLabel() -> (text: String, at: Double, danger: Bool)? {
        switch mode {
        case .handle(let fixed, _)?:
            guard let r = live else { return nil }
            let moving = abs(r.start - fixed) < 1e-9 ? r.end : r.start
            return (StudioTime.format(moving), moving, false)
        case .removedEdge(_, let fixed, _)?:
            guard let r = live else { return nil }
            let moving = abs(r.start - fixed) < 1e-9 ? r.end : r.start
            return ("\(StudioTime.format(moving)) · −\(StudioTime.format(r.length))", moving, true)
        case .marker?:
            guard let m = liveMarker else { return nil }
            return ("Schnitt \(StudioTime.format(m))", m, false)
        case .markEdge(_, let fixed, _)?:
            guard let r = live else { return nil }
            let moving = abs(r.start - fixed) < 1e-9 ? r.end : r.start
            return ("\(StudioTime.format(moving)) · \(StudioTime.format(r.length))", moving, false)
        case .create?:
            guard let r = live else { return nil }
            return ("\(StudioTime.format(r.start)) – \(StudioTime.format(r.end)) · \(StudioTime.format(r.length))", r.start, false)
        default:
            return nil
        }
    }

    // MARK: Umrechnung

    private func x(for t: Double, range: ClosedRange<Double>, width: CGFloat) -> CGFloat {
        let span = max(range.upperBound - range.lowerBound, 1e-6)
        return CGFloat((t - range.lowerBound) / span) * width
    }

    private func time(at x: CGFloat, range: ClosedRange<Double>, width: CGFloat) -> Double {
        let span = range.upperBound - range.lowerBound
        var t = range.lowerBound + Double(min(max(x, 0), width) / width) * span
        // Am Rand einrasten (Anfang/Ende der Datei)
        let snap = Double(4 / width) * span
        if t < snap { t = 0 }
        if t > studio.duration - snap { t = studio.duration }
        return min(max(t, 0), studio.duration)
    }

    private func setResizeCursor(_ on: Bool) {
        guard on != resizeCursor else { return }
        resizeCursor = on
        if on { NSCursor.resizeLeftRight.set() } else { NSCursor.arrow.set() }
    }
}

/// 2.8.1: Abfrage nach zwei neuen Schnittpunkten (Ja = Eingabe, Nein = Esc).
struct CutPairPromptView: View {
    @Environment(\.musicColors) private var colors
    let range: TrimRange
    let onYes: () -> Void
    let onNo: () -> Void
    static let width: CGFloat = 316

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                Icon(Icons.cut, size: 16, color: colors.accentText)
                    .padding(.top, 1)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Möchtest du den Bereich zwischen diesen beiden Schnittpunkten auswählen?")
                        .textStyle(Typo.labelLarge)
                        .foregroundColor(colors.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("\(StudioTime.format(range.start)) – \(StudioTime.format(range.end)) · \(StudioTime.format(range.length))")
                        .textStyle(Typo.labelSmall)
                        .monospacedDigit()
                        .foregroundColor(colors.textSecondary)
                }
            }
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                PillButton(title: "Nein", style: .plain, minWidth: 72, action: onNo)
                    .help("Schnittpunkte behalten, nichts markieren (Esc)")
                PillButton(title: "Ja", style: .filled, minWidth: 72, action: onYes)
                    .help("Bereich zwischen den Schnittpunkten markieren (Eingabe)")
            }
        }
        .padding(14)
        .frame(width: Self.width, alignment: .leading)
        .glassSurface(RoundedRectangle(cornerRadius: 16, style: .continuous), strong: true, elevated: true)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Bereich zwischen den Schnittpunkten auswählen?")
    }
}

/// Griff am Rand der Auswahl (rosé Linie mit Griffleiste).
private struct TrimHandle: View {
    @Environment(\.musicColors) private var colors
    let active: Bool
    let height: CGFloat

    var body: some View {
        ZStack {
            Capsule()
                .fill(colors.accent)
                .frame(width: 3, height: height)
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(colors.accent)
                .frame(width: active ? 14 : 12, height: active ? 46 : 40)
                .overlay(
                    HStack(spacing: 2.5) {
                        Capsule().fill(Color.white.opacity(0.9)).frame(width: 1.5, height: 16)
                        Capsule().fill(Color.white.opacity(0.9)).frame(width: 1.5, height: 16)
                    }
                )
                .shadow(color: Color.black.opacity(colors.dark ? 0.45 : 0.22), radius: 4, y: 1.5)
        }
        .frame(width: 16, height: height)
        .animation(Motion.standardSpring, value: active)
        .allowsHitTesting(false)
    }
}

// MARK: - Zeichnen

/// Zeitlineal über der Wellenform (Teilstriche und Zeiten, je nach Zoom).
struct WaveformRuler: View, Equatable {
    let range: ClosedRange<Double>
    let label: Color
    let tick: Color

    var body: some View {
        Canvas { ctx, size in
            let span = range.upperBound - range.lowerBound
            guard span > 0, size.width > 1 else { return }
            let pxPerSecond = Double(size.width) / span
            let major = Self.majorSteps.first { $0 * pxPerSecond >= 74 } ?? 3600
            let ratio = Self.minorRatio(major)
            let minor = major / Double(ratio)
            let first = Int((range.lowerBound / minor).rounded(.up))
            let last = Int((range.upperBound / minor).rounded(.down))
            guard last >= first, last - first < 4000 else { return }
            let ticks = CGMutablePath()
            for i in first...last {
                let t = Double(i) * minor
                let x = CGFloat((t - range.lowerBound) * pxPerSecond)
                let isMajor = i % ratio == 0
                let h: CGFloat = isMajor ? 7 : 3.5
                ticks.addRect(CGRect(x: x - 0.5, y: size.height - h, width: 1, height: h))
                if isMajor {
                    let text = Text(Self.label(t, step: major)).font(Typo.inter(10, .medium)).foregroundColor(label).monospacedDigit()
                    ctx.draw(text, at: CGPoint(x: x + 3, y: 1), anchor: .topLeading)
                }
            }
            ctx.fill(Path(ticks), with: .color(tick))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    static let majorSteps: [Double] = [0.05, 0.1, 0.2, 0.25, 0.5, 1, 2, 5, 10, 15, 30, 60, 120, 300, 600, 900, 1800, 3600]

    static func minorRatio(_ major: Double) -> Int {
        switch major {
        case 0.2, 2, 60, 120, 3600: return 4
        case 15, 30, 900, 1800: return 3
        default: return 5
        }
    }

    static func label(_ t: Double, step: Double) -> String {
        if step >= 1 { return StudioTime.format(t, millis: false) }
        let full = StudioTime.format(t)            // „1:05.250“
        let digits = step >= 0.1 ? 1 : 2
        return String(full.dropLast(3 - digits))
    }
}

/// Symmetrische Balken mit runden Enden – nur die sichtbaren Spalten. Zwei Striche (Auswahl / Rest) statt einer
/// Füllung je Balken; gezeichnet über `CGMutablePath` (SwiftUI-`Path` mit sehr vielen abgerundeten Rechtecken
/// füllte unter macOS 26 fehlerhaft).
struct WaveformCanvas: View, Equatable {
    let waveform: WaveformData
    let range: ClosedRange<Double>
    let selection: TrimRange
    var fadeIn: Double = 0
    var fadeOut: Double = 0
    let selected: Color
    let muted: Color
    /// Entfernte Bereiche (2.8): Balken darin sehr blass – deutlich anders als die behaltenen Abschnitte.
    var removed: [TrimRange] = []
    var barWidth: CGFloat = 2.2
    var step: CGFloat = 3.4

    var body: some View {
        Canvas { ctx, size in
            let n = max(1, Int(size.width / step))
            let cols = waveform.columns(range: range, columns: n)
            guard !cols.isEmpty else { return }
            let span = range.upperBound - range.lowerBound
            let peak = max(Double(waveform.peak), 0.05)
            let mid = size.height / 2
            let maxH = max(mid - 6, 1)
            let cap = barWidth / 2
            let inside = CGMutablePath()
            let outside = CGMutablePath()
            let cut = CGMutablePath()
            // Entfernte Bereiche sind geordnet: ein Zeiger statt Suche je Spalte
            var ri = 0
            for i in 0..<cols.count {
                let c = cols[i]
                let t = range.lowerBound + (Double(i) + 0.5) * span / Double(n)
                var a = c.min <= c.max ? Double(max(abs(c.min), abs(c.max))) / peak : 0
                a = min(max(a, 0), 1)
                while ri < removed.count, removed[ri].end < t { ri += 1 }
                let isRemoved = ri < removed.count && t >= removed[ri].start && t <= removed[ri].end
                let sel = t >= selection.start && t <= selection.end
                if sel {
                    if fadeIn > 0 { a *= min(max((t - selection.start) / fadeIn, 0), 1) }
                    if fadeOut > 0 { a *= min(max((selection.end - t) / fadeOut, 0), 1) }
                }
                // Halbe Höhe ohne die runden Enden (die Linie wird um `cap` länger gezeichnet)
                let h = max(0.4, CGFloat(pow(a, 0.85)) * maxH - cap)
                let x = CGFloat(i) * step + step / 2
                let path = isRemoved ? cut : (sel ? inside : outside)
                path.move(to: CGPoint(x: x, y: mid - h))
                path.addLine(to: CGPoint(x: x, y: mid + h))
            }
            let style = StrokeStyle(lineWidth: barWidth, lineCap: .round)
            ctx.stroke(Path(outside), with: .color(muted), style: style)
            ctx.stroke(Path(inside), with: .color(selected), style: style)
            if !cut.isEmpty { ctx.stroke(Path(cut), with: .color(muted.opacity(0.45)), style: style) }
            // Blendkurven (Hüllkurve über dem Ausschnitt)
            if fadeIn > 0 || fadeOut > 0 {
                func px(_ t: Double) -> CGFloat { CGFloat((t - range.lowerBound) / max(span, 1e-6)) * size.width }
                let curve = CGMutablePath()
                if fadeIn > 0 {
                    let end = px(min(selection.start + fadeIn, selection.end))
                    curve.move(to: CGPoint(x: end, y: mid - maxH))
                    curve.addLine(to: CGPoint(x: px(selection.start), y: mid))
                    curve.addLine(to: CGPoint(x: end, y: mid + maxH))
                }
                if fadeOut > 0 {
                    let start = px(max(selection.end - fadeOut, selection.start))
                    curve.move(to: CGPoint(x: start, y: mid - maxH))
                    curve.addLine(to: CGPoint(x: px(selection.end), y: mid))
                    curve.addLine(to: CGPoint(x: start, y: mid + maxH))
                }
                ctx.stroke(Path(curve), with: .color(selected.opacity(0.9)), style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round, dash: [3, 3]))
            }
        }
        .allowsHitTesting(false)
    }
}

/// Abspielkopf – eigene kleine Ansicht: nur sie wird ~30× pro Sekunde neu gezeichnet.
struct WaveformPlayhead: View {
    @ObservedObject var playback: StudioPlayback
    @Environment(\.musicColors) private var colors
    let range: ClosedRange<Double>
    let width: CGFloat
    let height: CGFloat

    var body: some View {
        let t = playback.playhead
        let span = max(range.upperBound - range.lowerBound, 1e-6)
        let x = CGFloat((t - range.lowerBound) / span) * width
        if (playback.playing || t > 0.0005), x >= -1, x <= width + 1 {
            ZStack(alignment: .top) {
                Rectangle()
                    .fill(colors.textPrimary)
                    .frame(width: 1.6, height: height)
                Circle()
                    .fill(colors.textPrimary)
                    .frame(width: 9, height: 9)
                    .offset(y: -4.5)
            }
            .frame(width: 10, height: height)
            .offset(x: x - 5)
            .shadow(color: colors.background.opacity(0.6), radius: 1.5)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

/// Übersicht der ganzen Datei beim Zoomen: sichtbarer Bereich als Glasfenster, Ziehen verschiebt.
private struct WaveformOverview: View {
    @ObservedObject var studio: StudioModel
    let waveform: WaveformData
    @Environment(\.musicColors) private var colors

    var body: some View {
        GeometryReader { geo in
            let w = max(geo.size.width, 1)
            let d = max(studio.duration, 0.001)
            let vr = studio.visibleRange
            let tx0 = CGFloat(vr.lowerBound / d) * w
            let tx1 = CGFloat(vr.upperBound / d) * w
            ZStack(alignment: .topLeading) {
                WaveformCanvas(waveform: waveform, range: 0...d, selection: studio.shownSelection,
                               selected: colors.accent.opacity(0.75), muted: colors.textPrimary.opacity(0.22),
                               removed: studio.removedRanges, barWidth: 1.4, step: 2.2)
                    .equatable()
                    .frame(width: w, height: geo.size.height)
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.white.opacity(colors.dark ? 0.10 : 0.35))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(colors.accent, lineWidth: 1.5))
                    .frame(width: max(tx1 - tx0, 10), height: geo.size.height)
                    .offset(x: min(tx0, w - max(tx1 - tx0, 10)))
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { g in
                let center = Double(min(max(g.location.x, 0), w) / w) * d
                let span = studio.visibleSpan
                studio.visibleStart = studio.clampedStart(center - span / 2, span: span)
            })
        }
        .padding(3)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(colors.textPrimary.opacity(colors.dark ? 0.05 : 0.035)))
        .accessibilityElement()
        .accessibilityLabel("Übersicht")
        .accessibilityValue("Sichtbar von \(StudioTime.format(studio.visibleRange.lowerBound, millis: false)) bis \(StudioTime.format(studio.visibleRange.upperBound, millis: false))")
    }
}

/// Platzhalter, solange die Wellenform berechnet wird: ruhig wogende Balken mit Fortschritt.
struct StudioWaveformPlaceholder: View {
    @Environment(\.musicColors) private var colors
    @Environment(\.continuousMotion) private var motion
    @Environment(\.studioWaveHeight) private var waveHeight
    let progress: Double?
    var showsLabel: Bool = true
    var animated: Bool = true

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(colors.textPrimary.opacity(colors.dark ? 0.05 : 0.035))
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !(motion && animated))) { context in
                let t = (motion && animated) ? context.date.timeIntervalSinceReferenceDate : 0
                Canvas { ctx, size in
                    let step: CGFloat = 3.4
                    let n = Int(size.width / step)
                    let mid = size.height / 2
                    let done = CGFloat(progress ?? 0) * size.width
                    let lit = CGMutablePath()
                    let dim = CGMutablePath()
                    for i in 0..<max(n, 0) {
                        let p = Double(i) / Double(max(n, 1))
                        let env = 0.35 + 0.65 * sin(p * .pi) * (0.6 + 0.4 * sin(p * 9.0))
                        let wave = 0.55 + 0.45 * sin(Double(i) * 0.31 - t * 2.4) * sin(Double(i) * 0.07 + t * 0.9)
                        let h = max(0.4, CGFloat(env * wave) * (mid - 10) - 1.1)
                        let x = CGFloat(i) * step + step / 2
                        let path = x < done ? lit : dim
                        path.move(to: CGPoint(x: x, y: mid - h))
                        path.addLine(to: CGPoint(x: x, y: mid + h))
                    }
                    let style = StrokeStyle(lineWidth: 2.2, lineCap: .round)
                    ctx.stroke(Path(dim), with: .color(colors.textPrimary.opacity(colors.dark ? 0.16 : 0.12)), style: style)
                    ctx.stroke(Path(lit), with: .color(colors.accent.opacity(0.55)), style: style)
                }
            }
            if showsLabel {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small).scaleEffect(0.75)
                    Text(progress.map { "Wellenform wird berechnet … \(Int(($0 * 100).rounded())) %" } ?? "Wellenform wird vorbereitet …")
                        .textStyle(Typo.labelMedium)
                        .monospacedDigit()
                        .foregroundColor(colors.textSecondary)
                }
                .padding(.horizontal, 14)
                .frame(height: 30)
                .glassSurface(Capsule(), strong: true)
            }
        }
        .frame(height: WaveformMetrics.ruler + waveHeight)
        .accessibilityElement(children: .combine)
    }
}

/// Internet-Quelle: Audiospur zum Bearbeiten laden (nur auf Knopfdruck), mit Fortschritt.
struct StudioPreparePanel: View {
    @ObservedObject var studio: StudioModel
    @Environment(\.musicColors) private var colors

    var body: some View {
        ZStack {
            StudioWaveformPlaceholder(progress: fraction, showsLabel: false, animated: isDownloading)
                .opacity(0.8)
            VStack(spacing: 10) {
                switch studio.prepare {
                case .downloading(let p):
                    Text("Audiospur wird geladen …")
                        .textStyle(Typo.titleSmall)
                        .foregroundColor(colors.textPrimary)
                    StudioProgressBar(value: p.fraction)
                        .frame(width: 260)
                    Text(detail(p))
                        .textStyle(Typo.labelMedium)
                        .monospacedDigit()
                        .foregroundColor(colors.textSecondary)
                case .failed(let message):
                    HStack(spacing: 8) {
                        Icon(Icons.error, size: 16, color: colors.danger)
                        Text("Laden fehlgeschlagen")
                            .textStyle(Typo.titleSmall)
                            .foregroundColor(colors.textPrimary)
                    }
                    Text(message)
                        .textStyle(Typo.bodySmall)
                        .foregroundColor(colors.textSecondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    PillButton(title: "Erneut versuchen", icon: Icons.refresh, style: .filled) { studio.prepareForEditing() }
                default:
                    Text("Zum Schneiden die Audiospur laden")
                        .textStyle(Typo.titleSmall)
                        .foregroundColor(colors.textPrimary)
                    Text("Für Wellenform, Vorhören und Schnitt wird die Tonspur einmal geladen. Ohne Schnitt kannst du die ganze Datei auch direkt exportieren.")
                        .textStyle(Typo.bodySmall)
                        .foregroundColor(colors.textSecondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    PillButton(title: "Zum Bearbeiten laden", icon: Icons.download, style: .filled, minWidth: 200) { studio.prepareForEditing() }
                        .padding(.top, 2)
                }
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 16)
            .frame(maxWidth: 440)
            .glassSurface(RoundedRectangle(cornerRadius: Radius.card, style: .continuous), strong: true, elevated: true)
            .animation(Motion.easeOut(), value: studio.prepare)
        }
    }

    private var isDownloading: Bool {
        if case .downloading = studio.prepare { return true }
        return false
    }

    private var fraction: Double? {
        if case .downloading(let p) = studio.prepare { return p.fraction }
        return nil
    }

    private func detail(_ p: DownloadProgress) -> String {
        let text = StudioText.download(p)
        if let f = p.fraction { return text.isEmpty ? "\(Int((f * 100).rounded())) %" : "\(Int((f * 100).rounded())) % · \(text)" }
        return text.isEmpty ? "Verbindung wird aufgebaut …" : text
    }
}

// MARK: - Zoom

struct StudioZoomControls: View {
    @ObservedObject var studio: StudioModel
    @Environment(\.musicColors) private var colors

    var body: some View {
        let maxZ = studio.maxZoom
        let level = maxZ > 1.0001 ? log(max(studio.zoom, 1)) / log(maxZ) : 0
        HStack(spacing: 2) {
            IconTap(icon: Icons.fitWidth, label: "Auf die Auswahl zoomen", tint: colors.textSecondary, iconSize: 17, touch: 30) {
                withAnimation(Motion.easeOut()) { studio.zoomToSelection() }
            }
            .disabled(studio.exportWholeFile)
            IconTap(icon: "zoom_out", label: "Verkleinern (⌘ + Mausrad, Zusammenziehen)", tint: colors.textSecondary, iconSize: 17, touch: 30) {
                studio.zoomBy(1 / 1.8)
            }
            .disabled(studio.zoom <= 1.0001)
            MusicSlider(value: Binding(get: { level }, set: { v in studio.setZoomLevel(pow(maxZ, v)) }),
                        range: 0...1, label: "Zoom", valueText: "\(Int(studio.zoom.rounded()))-fach")
                .frame(width: 104)
            IconTap(icon: "zoom_in", label: "Vergrößern (⌘ + Mausrad, Aufziehen)", tint: colors.textSecondary, iconSize: 17, touch: 30) {
                studio.zoomBy(1.8)
            }
            .disabled(studio.zoom >= maxZ - 0.001)
        }
    }
}

/// Trackpad (Zusammenziehen/Aufziehen, Wischen nach links/rechts) und ⌘-Mausrad über der Wellenform.
/// Lokaler Ereignis-Monitor, aktiv nur solange der Zeiger über der Wellenform steht; senkrechtes Scrollen
/// geht unverändert an die Seite weiter.
@MainActor
final class WaveformInputMonitor: ObservableObject {
    weak var studio: StudioModel?
    var width: CGFloat = 1
    var hoverX: CGFloat?
    private var monitor: Any?

    func install() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .magnify, .rightMouseDown]) { [weak self] event in
            guard let self, self.handle(event) else { return event }
            return nil
        }
    }

    func uninstall() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    private func handle(_ event: NSEvent) -> Bool {
        guard let x = hoverX, let studio, studio.duration > 0, width > 1 else { return false }
        let anchor = Double(x / width)
        switch event.type {
        case .rightMouseDown:
            guard let view = event.window?.contentView else { return false }
            let r = studio.visibleRange
            let span = r.upperBound - r.lowerBound
            let t = min(max(r.lowerBound + anchor * span, 0), studio.duration)
            let menu = WaveformContextMenu.make(studio: studio, at: t, pixel: span / Double(width))
            NSMenu.popUpContextMenu(menu, with: event, for: view)
            return true
        case .magnify:
            studio.zoomBy(Double(1 + event.magnification), anchor: anchor)
            return true
        case .scrollWheel:
            let precise = event.hasPreciseScrollingDeltas
            if event.modifierFlags.contains(.command) {
                let dy = Double(event.scrollingDeltaY) * (precise ? 0.012 : 0.12)
                studio.zoomBy(exp(dy), anchor: anchor)
                return true
            }
            let dx = Double(event.scrollingDeltaX)
            if abs(dx) > abs(Double(event.scrollingDeltaY)), studio.zoom > 1.0001 {
                studio.pan(by: -dx * (precise ? 1 : 8) / Double(width) * studio.visibleSpan)
                return true
            }
            return false
        default:
            return false
        }
    }
}

/// Kontextmenü der Wellenform (Rechtsklick): Schnitt setzen/entfernen, Abschnitt markieren, Bereich wiederherstellen,
/// Markierungen entfernen oder behalten, ab hier vorhören, Rückgängig/Wiederherstellen.
@MainActor
enum WaveformContextMenu {
    static func make(studio: StudioModel, at t: Double, pixel: Double) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let add = { (title: String, enabled: Bool, action: @escaping () -> Void) in
            let item = ClosureMenuItem(title: title, action: action)
            item.isEnabled = enabled
            menu.addItem(item)
        }
        add("Ab hier vorhören", true) {
            studio.seek(to: t)
            if !studio.playback.playing { studio.togglePreview() }
        }
        menu.addItem(.separator())
        let nearMarker = studio.cutMarkers.contains { abs($0 - t) <= pixel * 6 }
        if nearMarker {
            add("Schnittpunkt entfernen", true) { studio.removeCutMarker(near: t, tolerance: pixel * 6) }
        } else {
            add("Schnitt hier setzen", true) { studio.addCutMarker(at: t) }
        }
        if let i = studio.removedRanges.firstIndex(where: { t >= $0.start && t <= $0.end }) {
            add("Diesen Bereich wiederherstellen", true) { studio.restoreRemoved(at: i) }
            add("Diesen Bereich markieren", true) { studio.markPiece(at: t, additive: false) }
        } else {
            add("Abschnitt markieren", true) { studio.markPiece(at: t, additive: false) }
            add("Abschnitt zur Markierung hinzufügen", !studio.marks.isEmpty) { studio.markPiece(at: t, additive: true) }
        }
        if !studio.marks.isEmpty {
            menu.addItem(.separator())
            add(studio.marks.count == 1 ? "Markierten Bereich entfernen" : "Markierte Bereiche entfernen", true) { studio.removeMarked() }
            add("Nur Markierung behalten", true) { studio.keepMarked() }
            if studio.marksTouchRemoved { add("Entferntes in der Markierung wiederherstellen", true) { studio.restoreMarked() } }
            add("Markierung aufheben", true) { studio.clearMarks() }
        }
        menu.addItem(.separator())
        add("Rückgängig", studio.canUndoCut) { studio.undoCut() }
        add("Wiederherstellen", studio.canRedoCut) { studio.redoCut() }
        return menu
    }
}

/// Menüeintrag mit Closure (das Menü hält den Eintrag, der Eintrag ist sein eigenes Ziel).
final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(title: String, action handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(run), keyEquivalent: "")
        target = self
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("init(coder:) wird nicht verwendet") }

    @objc private func run() { handler() }
}
