import Foundation

/// Entwurf eines Schnitts (2.8): wird während der Bearbeitung laufend gespeichert und beim erneuten Öffnen
/// derselben Quelle angeboten. Gehört zu genau einer Datei – hat sie sich seither geändert (Größe oder
/// Änderungsdatum), wird der Entwurf verworfen.
public struct CutDraft: Codable, Hashable, Sendable {
    public var version: Int
    /// Schlüssel der Quelle (Dateipfad bzw. Adresse, siehe `StudioModel.historyKey`).
    public var key: String
    public var fileSize: Int64?
    /// Änderungsdatum der Datei (Sekunden seit 1970).
    public var modified: Double?
    public var cuts: CutList
    public var fadeIn: Double
    public var fadeOut: Double
    public var saved: Date

    public init(key: String, fileSize: Int64?, modified: Double?, cuts: CutList, fadeIn: Double = 0, fadeOut: Double = 0,
                saved: Date = Date()) {
        self.version = 1
        self.key = key
        self.fileSize = fileSize
        self.modified = modified
        self.cuts = cuts
        self.fadeIn = fadeIn
        self.fadeOut = fadeOut
        self.saved = saved
    }

    private enum CodingKeys: String, CodingKey { case version, key, fileSize, modified, cuts, fadeIn, fadeOut, saved }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = ((try? c.decodeIfPresent(Int.self, forKey: .version)) ?? nil) ?? 1
        key = try c.decode(String.self, forKey: .key)
        fileSize = (try? c.decodeIfPresent(Int64.self, forKey: .fileSize)) ?? nil
        modified = (try? c.decodeIfPresent(Double.self, forKey: .modified)) ?? nil
        cuts = try c.decode(CutList.self, forKey: .cuts)
        fadeIn = ((try? c.decodeIfPresent(Double.self, forKey: .fadeIn)) ?? nil) ?? 0
        fadeOut = ((try? c.decodeIfPresent(Double.self, forKey: .fadeOut)) ?? nil) ?? 0
        saved = ((try? c.decodeIfPresent(Date.self, forKey: .saved)) ?? nil) ?? Date(timeIntervalSince1970: 0)
    }

    /// Passt der Entwurf (noch) zu dieser Datei?
    public func matches(fileSize size: Int64?, modified mod: Double?) -> Bool {
        if let a = fileSize, let b = size, a != b { return false }
        if let a = modified, let b = mod, abs(a - b) > 1 { return false }
        return true
    }
}

/// Ablage der Schnitt-Entwürfe: je Quelle eine JSON-Datei in einem Ordner (Application Support).
/// Schreibt atomar; unlesbare Dateien werden ignoriert und entfernt.
public final class CutDraftStore: @unchecked Sendable {
    public let directory: URL
    private let lock = NSLock()

    public init(directory: URL) {
        self.directory = directory
    }

    /// Dateiname zu einem Schlüssel (FNV-1a 64 Bit, stabil über Programmstarts).
    public static func fileName(for key: String) -> String {
        var h: UInt64 = 0xcbf2_9ce4_8422_2325
        for b in key.utf8 {
            h ^= UInt64(b)
            h = h &* 0x0000_0100_0000_01b3
        }
        return String(format: "%016llx", h) + ".json"
    }

    private func url(for key: String) -> URL { directory.appendingPathComponent(Self.fileName(for: key)) }

    /// Speichern; ein Entwurf ohne jeden Schnitt (und ohne Blenden) löscht einen vorhandenen.
    public func save(_ draft: CutDraft) throws {
        lock.lock(); defer { lock.unlock() }
        if draft.cuts.isPristine && draft.fadeIn <= 0 && draft.fadeOut <= 0 {
            try? FileManager.default.removeItem(at: url(for: draft.key))
            return
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .secondsSince1970
        try enc.encode(draft).write(to: url(for: draft.key), options: .atomic)
    }

    /// Entwurf für eine Quelle – nil, wenn keiner da ist oder er nicht mehr zur Datei passt (dann gelöscht).
    public func load(key: String, fileSize: Int64?, modified: Double?) -> CutDraft? {
        lock.lock(); defer { lock.unlock() }
        let u = url(for: key)
        guard let data = try? Data(contentsOf: u) else { return nil }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .secondsSince1970
        guard let draft = try? dec.decode(CutDraft.self, from: data), draft.key == key else {
            try? FileManager.default.removeItem(at: u)
            return nil
        }
        guard draft.matches(fileSize: fileSize, modified: modified) else {
            try? FileManager.default.removeItem(at: u)
            return nil
        }
        return draft
    }

    public func remove(key: String) {
        lock.lock(); defer { lock.unlock() }
        try? FileManager.default.removeItem(at: url(for: key))
    }

    /// Alte Entwürfe aufräumen: älter als `days` Tage oder über `keepAtMost` hinaus (die ältesten zuerst).
    public func prune(keepAtMost: Int = 300, olderThan days: Double = 120, now: Date = Date()) {
        lock.lock(); defer { lock.unlock() }
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
        var dated: [(URL, Date)] = []
        for f in files where f.pathExtension == "json" {
            let d = (try? f.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? nil
            dated.append((f, d ?? .distantPast))
        }
        dated.sort { $0.1 > $1.1 }
        for (i, item) in dated.enumerated() where i >= keepAtMost || now.timeIntervalSince(item.1) > days * 86_400 {
            try? fm.removeItem(at: item.0)
        }
    }
}
