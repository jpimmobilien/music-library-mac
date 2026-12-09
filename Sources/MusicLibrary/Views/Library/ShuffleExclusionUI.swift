import SwiftUI
import MLCore

// 2.7: Ausschluss von der Zufallswiedergabe – Menüeinträge und dezente Kennzeichnung.

/// Zufallssymbol mit feinem Schrägstrich: „wird bei Zufallswiedergabe übergangen“.
struct ShuffleExcludedMark: View {
    @Environment(\.musicColors) private var colors
    var size: CGFloat = 13
    var color: Color? = nil

    var body: some View {
        let tint = color ?? colors.textTertiary
        ZStack {
            Icon(Icons.shuffle, size: size, color: tint)
            Capsule()
                .fill(tint)
                .frame(width: size * 1.25, height: max(1.2, size * 0.11))
                .rotationEffect(.degrees(-45))
        }
        .frame(width: size + 2, height: size + 2)
        .help("Von der Zufallswiedergabe ausgeschlossen")
        .accessibilityElement()
        .accessibilityLabel("Von der Zufallswiedergabe ausgeschlossen")
    }
}

/// Kennzeichnung auf Kacheln (oben rechts auf dem Cover, wie die übrigen Kachelsymbole auf dunklem Kreis).
struct ShuffleExcludedBadge: View {
    var compact = false

    var body: some View {
        let side: CGFloat = compact ? 20 : 24
        Circle()
            .fill(Color.black.opacity(0.42))
            .frame(width: side, height: side)
            .overlay(ShuffleExcludedMark(size: compact ? 10 : 12, color: Color.white.opacity(0.92)))
    }
}

/// „Von Zufallswiedergabe ausschließen“ / „In Zufallswiedergabe aufnehmen“ für einen oder mehrere Titel.
struct ShuffleTrackMenuItem: View {
    @EnvironmentObject private var model: AppModel
    let uids: [Int64]

    var body: some View {
        switch model.shuffleMenuState(forTracks: uids) {
        case .exclude:
            Button("Von Zufallswiedergabe ausschließen") { model.setShuffleExcluded(trackUids: uids, true) }
        case .include:
            Button("In Zufallswiedergabe aufnehmen") { model.setShuffleExcluded(trackUids: uids, false) }
        case .includeAlbums(let keys):
            Button(keys.count == 1 ? "Album in Zufallswiedergabe aufnehmen" : "Alben in Zufallswiedergabe aufnehmen") {
                model.setShuffleExcluded(albumKeys: keys, false)
            }
        }
    }
}

/// Dasselbe für ein oder mehrere Alben – wirkt auf alle Titel der Alben, auch auf später hinzukommende.
struct ShuffleAlbumMenuItem: View {
    @EnvironmentObject private var model: AppModel
    let keys: [String]

    var body: some View {
        let allExcluded = !keys.isEmpty && keys.allSatisfy { model.isAlbumShuffleExcluded($0) }
        if allExcluded {
            Button(keys.count == 1 ? "Album in Zufallswiedergabe aufnehmen" : "Alben in Zufallswiedergabe aufnehmen") {
                model.setShuffleExcluded(albumKeys: keys, false)
            }
        } else {
            Button(keys.count == 1 ? "Album von Zufallswiedergabe ausschließen" : "Alben von Zufallswiedergabe ausschließen") {
                model.setShuffleExcluded(albumKeys: keys, true)
            }
            .disabled(keys.isEmpty)
        }
    }
}
