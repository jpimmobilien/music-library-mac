import Foundation
import MLCore
import MLStore

/// 2.7: Titel und Alben von der Zufallswiedergabe ausschließen bzw. wieder aufnehmen.
///
/// Ausschlüsse wirken nur bei Zufall (zentral in der Warteschlange, `PlayQueue`). Titel bleiben sichtbar und lassen
/// sich von Hand, als Album, in Playlists und ohne Zufall wie gewohnt abspielen. Gespeichert wird in der
/// Bibliotheksdatenbank – Titel über ihre dauerhafte `uid`, Alben über den Albumschlüssel.
extension AppModel {

    /// Wie das Menü für eine Auswahl von Titeln aussieht.
    enum ShuffleTrackMenuState: Equatable {
        /// Mindestens ein Titel wird noch bei Zufall berücksichtigt → „Von Zufallswiedergabe ausschließen“.
        case exclude
        /// Alle sind ausgeschlossen, mindestens einer einzeln → „In Zufallswiedergabe aufnehmen“.
        case include
        /// Alle sind nur über ihr Album ausgeschlossen → „Album in Zufallswiedergabe aufnehmen“.
        case includeAlbums([String])
    }

    func isShuffleExcluded(_ uid: Int64) -> Bool { shuffleExcludedUids.contains(uid) }

    func isAlbumShuffleExcluded(_ key: String) -> Bool { shuffleExclusions.albumKeys.contains(key) }

    func shuffleMenuState(forTracks uids: [Int64]) -> ShuffleTrackMenuState {
        guard !uids.isEmpty, uids.allSatisfy({ shuffleExcludedUids.contains($0) }) else { return .exclude }
        if uids.contains(where: { shuffleExclusions.trackUids.contains($0) }) { return .include }
        var keys: [String] = []
        for uid in uids {
            if let key = index.albumKeyByTrack[uid], shuffleExclusions.albumKeys.contains(key), !keys.contains(key) { keys.append(key) }
        }
        return keys.isEmpty ? .include : .includeAlbums(keys)
    }

    /// Übernimmt die aus der Datenbank gelesenen Ausschlüsse.
    func setLoadedShuffleExclusions(_ loaded: (trackUids: Set<Int64>, albums: [ShuffleExcludedAlbum])) {
        let value = ShuffleExclusions(trackUids: loaded.trackUids, albumKeys: Set(loaded.albums.map(\.albumKey)))
        shuffleExcludedAlbumInfo = Dictionary(loaded.albums.map { ($0.albumKey, $0) }, uniquingKeysWith: { a, _ in a })
        if value != shuffleExclusions { shuffleExclusions = value }
    }

    /// Ausgeschlossene Titel neu bestimmen (nach Änderungen an Ausschlüssen oder Bibliothek – ein Album, das neue
    /// Titel erhalten hat, schließt diese automatisch mit aus).
    func updateShuffleExcludedUids() {
        let idx = index
        shuffleExcludedUids = shuffleExclusions.excludedTrackUids { idx.albumByKey[$0]?.trackUids }
    }

    // MARK: Titel

    func setShuffleExcluded(trackUids: [Int64], _ excluded: Bool, announce: Bool = true) {
        var seen = Set<Int64>()
        let uids = trackUids.filter { seen.insert($0).inserted }
        guard !uids.isEmpty else { return }
        let before = shuffleExclusions
        var next = before
        let changed: [Int64]
        if excluded {
            changed = uids.filter { !before.trackUids.contains($0) }
            next.trackUids.formUnion(changed)
        } else {
            changed = uids.filter { before.trackUids.contains($0) }
            next.trackUids.subtract(changed)
        }
        guard !changed.isEmpty else {
            if !excluded, announce { announceAlbumOnly(uids) }
            return
        }
        if !demo {
            do {
                try store.setShuffleExcluded(trackUids: changed, excluded)
            } catch {
                toast("Die Änderung konnte nicht gespeichert werden: \(error.localizedDescription)", isError: true)
                return
            }
        }
        applyShuffleExclusions(next)
        guard announce else { return }
        let subject = changed.count == 1 ? (track(changed[0]).map { "„\($0.displayTitle)“" } ?? "Der Titel") : Formatting.tracks(changed.count)
        var text: String
        if excluded {
            text = changed.count == 1 ? "\(subject) wird bei Zufallswiedergabe übergangen" : "\(subject) werden bei Zufallswiedergabe übergangen"
            text += runningTrackNote(changed)
        } else {
            text = changed.count == 1 ? "\(subject) ist wieder Teil der Zufallswiedergabe" : "\(subject) sind wieder Teil der Zufallswiedergabe"
            let stillExcluded = changed.filter { shuffleExcludedUids.contains($0) }.count
            if stillExcluded > 0 { text += " – \(stillExcluded == 1 ? "einer bleibt" : "\(stillExcluded) bleiben") über das Album ausgeschlossen" }
        }
        toast(text, action: "Rückgängig") { [weak self] in
            self?.setShuffleExcluded(trackUids: changed, !excluded, announce: false)
        }
    }

    // MARK: Alben

    func setShuffleExcluded(albumKeys: [String], _ excluded: Bool, announce: Bool = true) {
        var seen = Set<String>()
        let keys = albumKeys.filter { seen.insert($0).inserted }
        guard !keys.isEmpty else { return }
        let before = shuffleExclusions
        let changed = keys.filter { before.albumKeys.contains($0) != excluded }
        guard !changed.isEmpty else { return }
        var next = before
        if excluded { next.albumKeys.formUnion(changed) } else { next.albumKeys.subtract(changed) }
        let records = changed.map { key -> ShuffleExcludedAlbum in
            let album = index.albumByKey[key]
            let known = shuffleExcludedAlbumInfo[key]
            return ShuffleExcludedAlbum(albumKey: key, title: album?.title ?? known?.title,
                                        artist: album.map { $0.isVarious ? "Verschiedene Interpreten" : ($0.artist ?? "") } ?? known?.artist)
        }
        if !demo {
            do {
                try store.setShuffleExcluded(albums: records, excluded)
            } catch {
                toast("Die Änderung konnte nicht gespeichert werden: \(error.localizedDescription)", isError: true)
                return
            }
        }
        for r in records {
            if excluded { shuffleExcludedAlbumInfo[r.albumKey] = r } else { shuffleExcludedAlbumInfo[r.albumKey] = nil }
        }
        applyShuffleExclusions(next)
        guard announce else { return }
        let subject: String
        if changed.count == 1 {
            let title = records[0].title ?? "Unbekanntes Album"
            subject = "Album „\(title)“"
        } else {
            subject = Formatting.albums(changed.count)
        }
        var text: String
        if excluded {
            text = changed.count == 1 ? "\(subject) wird bei Zufallswiedergabe übergangen" : "\(subject) werden bei Zufallswiedergabe übergangen"
            let uids = changed.flatMap { index.albumByKey[$0]?.trackUids ?? [] }
            text += runningTrackNote(uids)
        } else {
            text = changed.count == 1 ? "\(subject) ist wieder Teil der Zufallswiedergabe" : "\(subject) sind wieder Teil der Zufallswiedergabe"
        }
        toast(text, action: "Rückgängig") { [weak self] in
            self?.setShuffleExcluded(albumKeys: changed, !excluded, announce: false)
        }
    }

    // MARK: Intern

    private func applyShuffleExclusions(_ value: ShuffleExclusions) {
        shuffleExclusions = value
        updateShuffleExcludedUids()
        player.shuffleExclusionsChanged()
    }

    /// Betrifft der Ausschluss den laufenden Titel bei aktiver Zufallswiedergabe, spielt er zu Ende.
    private func runningTrackNote(_ uids: [Int64]) -> String {
        guard let cur = player.current?.uid, player.queue.shuffleEnabled, uids.contains(cur) else { return "" }
        return " – der laufende Titel spielt zu Ende"
    }

    /// „In Zufallswiedergabe aufnehmen“ für Titel, die nur über ihr Album ausgeschlossen sind.
    private func announceAlbumOnly(_ uids: [Int64]) {
        let viaAlbum = uids.filter { shuffleExcludedUids.contains($0) }.count
        guard viaAlbum > 0 else { return }
        toast(viaAlbum == 1 ? "Der Titel ist über sein Album ausgeschlossen" : "\(viaAlbum) Titel sind über ihr Album ausgeschlossen")
    }
}
