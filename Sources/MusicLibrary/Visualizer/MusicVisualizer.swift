import SwiftUI
import AppKit
import MLCore
import MLVisualizer

// Music Visualizer: Ein/Aus, Theme und Darstellung. 2.8.1: genau zwei Darstellungen – das anpassbare Fenster im
// Hauptfenster (verschieben, Größe ändern, Bibliothek bleibt bedienbar) und das echte Vollbild. Renderer, Shader und
// Aufbereitung des Spektrums liegen im Modul MLVisualizer. Theme, Darstellung und Lage des Fensters stehen in den
// Einstellungen (bleiben über den Neustart erhalten); ob der Visualizer läuft, nicht – die App startet immer ohne.

/// Pegelabgriff der Wiedergabe als Quelle für den Visualizer (Spektrum hinter dem Begrenzer).
extension LevelMeter: VisualizerSpectrumSource {}

/// Zustand des Music Visualizers in der App: läuft er, in welcher Darstellung, welches Theme.
@MainActor
final class MusicVisualizer: ObservableObject {
    /// Läuft der Visualizer (Fenster im Hauptfenster oder Vollbild sichtbar)?
    @Published private(set) var isOn = false
    /// Darstellung, die gerade sichtbar ist (bei `isOn`).
    @Published private(set) var presentedMode: VisualizerMode = .window

    weak var model: AppModel?
    private var retained = false
    /// Vollbild-Steuerung (AppKit) – nur in der echten App; Tests und Vorschaubilder kommen ohne aus.
    var windows: VisualizerWindowHosting?
    /// Lage des Fensters im Hauptfenster (Fensterkoordinaten, oben links) – Ausgangspunkt der Vollbild-Animation.
    var panelRectInWindow: CGRect?

    init(model: AppModel?) {
        self.model = model
    }

    var theme: VisualizerTheme { model?.settings.visualizerTheme ?? .spectrumGlass }
    var mode: VisualizerMode { model?.settings.visualizerMode ?? .window }

    // MARK: Ein/Aus

    /// Umschalter in der Player-Leiste: an in der zuletzt verwendeten Darstellung bzw. aus.
    func toggle() {
        if isOn { turnOff() } else { turnOn() }
    }

    func turnOn(_ requested: VisualizerMode? = nil) {
        let m = requested ?? mode
        if model?.settings.visualizerMode != m { model?.settings.visualizerMode = m }
        if !retained {
            retained = true
            VisualizerFeed.shared.reset()
            model?.player.retainMusicVisualizer()
        }
        let old: VisualizerMode? = isOn ? presentedMode : nil
        isOn = true
        presentedMode = m
        present(m, from: old)
    }

    func turnOff() {
        guard isOn else { return }
        windows?.dismissAll()
        isOn = false
        release()
    }

    private func release() {
        if retained {
            retained = false
            model?.player.releaseMusicVisualizer()
        }
    }

    // MARK: Darstellung und Theme

    /// Darstellung wechseln (Wiedergabe läuft ungestört weiter).
    func setMode(_ m: VisualizerMode) {
        turnOn(m)
    }

    func setTheme(_ t: VisualizerTheme) {
        guard model?.settings.visualizerTheme != t else { return }
        model?.settings.visualizerTheme = t
    }

    /// Nächstes bzw. voriges Theme (Pfeiltasten).
    func cycleTheme(_ step: Int) {
        let all = VisualizerTheme.allCases
        let i = all.firstIndex(of: theme) ?? 0
        setTheme(all[(i + step + all.count) % all.count])
    }

    /// Vollbild verlassen (Esc, Schaltfläche): zurück ins Fenster im Hauptfenster.
    func exitFullscreen() {
        guard isOn, presentedMode == .fullscreen else { return }
        turnOn(.window)
    }

    /// Vollbild ein/aus (Doppelklick, ⇧⌥⌘V).
    func toggleFullscreen() {
        if presentedMode == .fullscreen && isOn { exitFullscreen() } else { setMode(.fullscreen) }
    }

    /// Lage und Größe des Fensters im Hauptfenster sichern (nach Verschieben oder Größe ändern).
    func savePanel(_ frame: VisualizerPanelFrame) {
        guard model?.settings.visualizerPanel != frame else { return }
        model?.settings.visualizerPanel = frame
    }

    // MARK: Rückmeldungen des Vollbilds

    /// Das Vollbild-Fenster wurde vom Nutzer geschlossen (⌘W).
    func windowDidClose() {
        guard isOn, presentedMode == .fullscreen else { return }
        isOn = false
        release()
    }

    /// Vollbild über das grüne Ampellicht, Mission Control oder Esc verlassen: zurück ins Fenster.
    func windowDidExitFullscreen() {
        guard isOn, presentedMode == .fullscreen else { return }
        if model?.settings.visualizerMode != .window { model?.settings.visualizerMode = .window }
        presentedMode = .window
    }

    /// Bestätigung von macOS: Vollbild ist da.
    func windowDidEnterFullscreen() {
        guard isOn, presentedMode != .fullscreen else { return }
        presentedMode = .fullscreen
    }

    private func present(_ m: VisualizerMode, from old: VisualizerMode?) {
        guard let windows else { return }
        switch m {
        case .window:
            if old == .fullscreen { windows.leaveFullscreen() }
        case .fullscreen:
            if old != .fullscreen { windows.showFullscreen(from: panelRectInWindow) }
        }
    }
}

/// AppKit-Seite: das echte Vollbild (siehe VisualizerWindows.swift).
@MainActor
protocol VisualizerWindowHosting: AnyObject {
    /// Vollbild öffnen – `from`: Lage des Fensters im Hauptfenster (Animation von dort).
    func showFullscreen(from rect: CGRect?)
    /// Vollbild verlassen (danach wird das Vollbild-Fenster geschlossen).
    func leaveFullscreen()
    /// Alles schließen (Ausschalten).
    func dismissAll()
}
