import Foundation

/// Ausschlüsse von der Zufallswiedergabe (2.7): einzelne Titel und ganze Alben.
///
/// - Titel werden über ihre dauerhafte `uid` zugeordnet – sie bleibt beim erneuten Einlesen, bei geänderten
///   Metadaten und beim Verschieben der Datei erhalten.
/// - Alben über ihren Albumschlüssel (wie Lieblingsalben). Titel, die das Album später hinzubekommt, sind damit
///   automatisch ausgeschlossen.
/// - Ausschlüsse wirken **nur** bei Zufall: Titel bleiben in der Bibliothek sichtbar und lassen sich von Hand,
///   als Album, in Playlists und ohne Zufall wie gewohnt abspielen.
public struct ShuffleExclusions: Hashable, Sendable {
    public var trackUids: Set<Int64>
    public var albumKeys: Set<String>

    public init(trackUids: Set<Int64> = [], albumKeys: Set<String> = []) {
        self.trackUids = trackUids
        self.albumKeys = albumKeys
    }

    public static let none = ShuffleExclusions()

    public var isEmpty: Bool { trackUids.isEmpty && albumKeys.isEmpty }

    /// Ist der Titel ausgeschlossen – einzeln oder über sein Album?
    public func excludes(trackUid: Int64, albumKey: String?) -> Bool {
        if trackUids.contains(trackUid) { return true }
        if let albumKey, albumKeys.contains(albumKey) { return true }
        return false
    }

    /// Ist der Titel **einzeln** ausgeschlossen (nicht nur über sein Album)?
    public func excludesTrackItself(_ uid: Int64) -> Bool { trackUids.contains(uid) }

    public func excludesAlbum(_ key: String) -> Bool { albumKeys.contains(key) }

    /// Alle ausgeschlossenen Titel (für die Warteschlange): einzeln ausgeschlossene plus alle Titel
    /// ausgeschlossener Alben (`tracksOfAlbum` liefert die Titel eines Albums der aktuellen Bibliothek).
    public func excludedTrackUids(tracksOfAlbum: (String) -> [Int64]?) -> Set<Int64> {
        guard !albumKeys.isEmpty else { return trackUids }
        var result = trackUids
        for key in albumKeys {
            if let uids = tracksOfAlbum(key) { result.formUnion(uids) }
        }
        return result
    }
}

extension ShuffleLogic {
    /// Mischt wieder zugelassene Einträge (`revived`, Listenpositionen) in die kommende Zufallsfolge `keep`.
    ///
    /// - Ohne Alben: jeder an eine zufällige Stelle.
    /// - Zufall nach Alben (`groups[i]` = Album der Listenposition `i`): ein Titel kommt zu seinem Album (in
    ///   Titelreihenfolge); ein ganzes Album, das noch nicht in der Folge ist, an eine zufällige Grenze zwischen
    ///   zwei Alben – nie vor die restlichen Titel des laufenden Albums (`currentGroup`).
    static func mixIn<R: RandomNumberGenerator>(_ revived: [Int], into keep: [Int], groups: [Int]?, currentGroup: Int?,
                                                using random: inout R) -> [Int] {
        var result = keep
        guard let groups else {
            for i in revived {
                result.insert(i, at: Int.random(in: 0...result.count, using: &random))
            }
            return result
        }
        var orphanKeys: [Int] = []
        var orphans: [Int: [Int]] = [:]
        for i in revived.sorted() {
            let g = groups[i]
            if let pos = result.firstIndex(where: { groups[$0] == g && $0 > i }) {
                result.insert(i, at: pos)
            } else if let pos = result.lastIndex(where: { groups[$0] == g }) {
                result.insert(i, at: pos + 1)
            } else {
                if orphans[g] == nil {
                    orphanKeys.append(g)
                    orphans[g] = []
                }
                orphans[g]!.append(i)
            }
        }
        orphanKeys.shuffle(using: &random)
        for g in orphanKeys {
            var boundaries: [Int] = []
            // vor die erste Gruppe nur, wenn sie nicht der Rest des laufenden Albums ist
            if result.isEmpty || currentGroup == nil || groups[result[0]] != currentGroup { boundaries.append(0) }
            if result.count > 1 {
                for k in 1..<result.count where groups[result[k]] != groups[result[k - 1]] { boundaries.append(k) }
            }
            if !result.isEmpty { boundaries.append(result.count) }
            let at = boundaries.isEmpty ? result.count : boundaries[Int.random(in: 0..<boundaries.count, using: &random)]
            result.insert(contentsOf: orphans[g] ?? [], at: at)
        }
        return result
    }
}

/// Ein von der Zufallswiedergabe ausgeschlossenes Album (gespeichert mit Titel und Interpret zur Anzeige).
public struct ShuffleExcludedAlbum: Hashable, Sendable {
    public var albumKey: String
    public var title: String?
    public var artist: String?
    public var addedAt: Int64

    public init(albumKey: String, title: String?, artist: String?, addedAt: Int64 = 0) {
        self.albumKey = albumKey
        self.title = title
        self.artist = artist
        self.addedAt = addedAt
    }
}
