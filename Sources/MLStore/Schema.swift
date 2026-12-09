import Foundation

/// Datenbankschema und Migrationen. `PRAGMA user_version` enthält die Schemaversion.
///
/// Grundsätze (wie Android):
///  - Musikdateien bleiben, wo sie sind; die Datenbank ist nur ein Index.
///  - Nicht gefundene Titel werden nie automatisch gelöscht, nur als nicht verfügbar markiert.
///  - Favoriten, Playlists, Statistik, Verlauf und Wiedergabepositionen hängen an der dauerhaften `uid`.
enum Schema {
    static let currentVersion = 1

    /// - Parameter backupBeforeChanges: Pfad für eine Sicherung der vorhandenen Datenbank, bevor eine neue
    ///   Programmversion erstmals Tabellen ergänzt (2.7). `nil` = keine Sicherung (Tests, Arbeitsspeicher).
    static func migrate(_ db: SQLiteConnection, backupBeforeChanges: String? = nil) throws {
        let version = db.userVersion
        if version > currentVersion {
            throw SQLiteError(code: -1, message: "Die Datenbank stammt von einer neueren App-Version (\(version)).", sql: nil)
        }
        if version < 1 {
            try db.transaction {
                try db.execute(v1)
                try db.setUserVersion(1)
            }
        }
        try migrateAdditive(db, backupBeforeChanges: version >= 1 ? backupBeforeChanges : nil)
    }

    /// Tabellen der Version 2.7 (Ausschlüsse von der Zufallswiedergabe).
    static let v27Tables = ["shuffle_excluded_tracks", "shuffle_excluded_albums"]

    /// v2.1: nur **hinzufügende** Änderungen (neue Spalte, neue Tabelle) ohne Erhöhung von `user_version`.
    /// Version 2.0 kann die Datenbank dadurch weiterhin öffnen (sie liest die neue Spalte einfach nicht);
    /// vorhandene Daten bleiben unverändert. Mehrfaches Ausführen ist unschädlich.
    ///
    /// 2.7: zwei neue Tabellen für die Ausschlüsse von der Zufallswiedergabe. Bestehende Tabellen werden nicht
    /// verändert; Version 2.6 öffnet die Datenbank weiterhin. Vor dem ersten Anlegen wird die vorhandene Datenbank
    /// einmalig gesichert (`backupBeforeChanges`, konsistente Kopie per `VACUUM INTO`).
    static func migrateAdditive(_ db: SQLiteConnection, backupBeforeChanges: String? = nil) throws {
        let columns = Set(try db.query("PRAGMA table_info(tracks)") { $0.string(1) })
        let tables = Set(try db.query("SELECT name FROM sqlite_master WHERE type = 'table'") { $0.string(0) })
        if let backup = backupBeforeChanges, !Set(v27Tables).isSubset(of: tables),
           !FileManager.default.fileExists(atPath: backup) {
            // Sicherung ist eine Vorsichtsmaßnahme – scheitert sie (z. B. voller Datenträger), wird nichts verändert
            // außer dem Anlegen der neuen, leeren Tabellen.
            let escaped = backup.replacingOccurrences(of: "'", with: "''")
            try? db.execute("VACUUM INTO '\(escaped)'")
        }
        try db.transaction {
            if !columns.contains("dateAddedSource") {
                // 0 = noch nicht rekonstruiert (siehe `DateAddedSource`)
                try db.execute("ALTER TABLE tracks ADD COLUMN dateAddedSource INTEGER NOT NULL DEFAULT 0")
            }
            try db.execute("CREATE TABLE IF NOT EXISTS app_meta (key TEXT PRIMARY KEY, value TEXT NOT NULL)")
            try db.execute(v27)
        }
    }

    static let v27 = """
    CREATE TABLE IF NOT EXISTS shuffle_excluded_tracks (
        trackUid INTEGER PRIMARY KEY REFERENCES tracks(uid) ON DELETE CASCADE,
        addedAt INTEGER NOT NULL
    );
    CREATE TABLE IF NOT EXISTS shuffle_excluded_albums (
        albumKey TEXT PRIMARY KEY,
        title TEXT,
        artist TEXT,
        addedAt INTEGER NOT NULL
    );
    """

    static let v1 = """
    CREATE TABLE IF NOT EXISTS folders (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        path TEXT NOT NULL UNIQUE,
        bookmark BLOB,
        name TEXT NOT NULL,
        addedAt INTEGER NOT NULL,
        lastScanAt INTEGER,
        volumeName TEXT,
        isExternal INTEGER NOT NULL DEFAULT 0,
        enabled INTEGER NOT NULL DEFAULT 1
    );

    CREATE TABLE IF NOT EXISTS tracks (
        uid INTEGER PRIMARY KEY AUTOINCREMENT,
        folderId INTEGER NOT NULL,
        path TEXT NOT NULL,
        relativePath TEXT NOT NULL,
        fileName TEXT NOT NULL,
        fileID INTEGER NOT NULL DEFAULT 0,
        sizeBytes INTEGER NOT NULL DEFAULT 0,
        dateModified INTEGER NOT NULL DEFAULT 0,
        dateAdded INTEGER NOT NULL DEFAULT 0,
        durationMs INTEGER NOT NULL DEFAULT 0,
        codec TEXT,
        sampleRate INTEGER NOT NULL DEFAULT 0,
        bitrate INTEGER NOT NULL DEFAULT 0,
        channels INTEGER NOT NULL DEFAULT 0,
        bitsPerSample INTEGER NOT NULL DEFAULT 0,
        available INTEGER NOT NULL DEFAULT 1,
        missingSince INTEGER,
        hidden INTEGER NOT NULL DEFAULT 0,
        title TEXT,
        artists TEXT,
        album TEXT,
        albumArtists TEXT,
        genres TEXT,
        composers TEXT,
        grouping TEXT,
        year INTEGER,
        trackNumber INTEGER,
        trackTotal INTEGER,
        discNumber INTEGER,
        discTotal INTEGER,
        compilation INTEGER NOT NULL DEFAULT 0,
        bpm INTEGER,
        rating INTEGER,
        comment TEXT,
        titleSort TEXT,
        artistSort TEXT,
        albumSort TEXT,
        albumArtistSort TEXT,
        composerSort TEXT,
        hasPicture INTEGER NOT NULL DEFAULT 0,
        hasLyrics INTEGER NOT NULL DEFAULT 0,
        metaVersion INTEGER NOT NULL DEFAULT 0,
        metaReadAt INTEGER NOT NULL DEFAULT 0
    );
    CREATE UNIQUE INDEX IF NOT EXISTS tracks_path ON tracks(path);
    CREATE INDEX IF NOT EXISTS tracks_folder ON tracks(folderId);
    CREATE INDEX IF NOT EXISTS tracks_fileid ON tracks(fileID);
    CREATE INDEX IF NOT EXISTS tracks_available ON tracks(available, hidden);

    CREATE TABLE IF NOT EXISTS favorite_tracks (
        trackUid INTEGER PRIMARY KEY REFERENCES tracks(uid) ON DELETE CASCADE,
        addedAt INTEGER NOT NULL
    );

    CREATE TABLE IF NOT EXISTS favorite_albums (
        albumKey TEXT PRIMARY KEY,
        title TEXT,
        artist TEXT,
        addedAt INTEGER NOT NULL
    );

    CREATE TABLE IF NOT EXISTS playlists (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        createdAt INTEGER NOT NULL,
        updatedAt INTEGER NOT NULL
    );

    CREATE TABLE IF NOT EXISTS playlist_entries (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        playlistId INTEGER NOT NULL REFERENCES playlists(id) ON DELETE CASCADE,
        trackUid INTEGER NOT NULL REFERENCES tracks(uid) ON DELETE CASCADE,
        position INTEGER NOT NULL,
        addedAt INTEGER NOT NULL
    );
    CREATE INDEX IF NOT EXISTS playlist_entries_order ON playlist_entries(playlistId, position);
    CREATE INDEX IF NOT EXISTS playlist_entries_track ON playlist_entries(trackUid);

    CREATE TABLE IF NOT EXISTS play_stats (
        trackUid INTEGER PRIMARY KEY REFERENCES tracks(uid) ON DELETE CASCADE,
        playCount INTEGER NOT NULL DEFAULT 0,
        lastPlayedAt INTEGER,
        firstPlayedAt INTEGER,
        totalListenedMs INTEGER NOT NULL DEFAULT 0
    );

    CREATE TABLE IF NOT EXISTS play_history (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        trackUid INTEGER NOT NULL REFERENCES tracks(uid) ON DELETE CASCADE,
        playedAt INTEGER NOT NULL,
        listenedMs INTEGER NOT NULL DEFAULT 0,
        counted INTEGER NOT NULL DEFAULT 0
    );
    CREATE INDEX IF NOT EXISTS play_history_time ON play_history(playedAt);

    CREATE TABLE IF NOT EXISTS resume_points (
        trackUid INTEGER PRIMARY KEY REFERENCES tracks(uid) ON DELETE CASCADE,
        positionMs INTEGER NOT NULL,
        updatedAt INTEGER NOT NULL
    );

    CREATE TABLE IF NOT EXISTS custom_artwork (
        trackUid INTEGER PRIMARY KEY REFERENCES tracks(uid) ON DELETE CASCADE,
        imagePath TEXT NOT NULL,
        updatedAt INTEGER NOT NULL
    );

    CREATE TABLE IF NOT EXISTS app_state (
        key TEXT PRIMARY KEY,
        value TEXT
    );
    """
}
