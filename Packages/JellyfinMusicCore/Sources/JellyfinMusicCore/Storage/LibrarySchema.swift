import Foundation

/// Versioned schema of a library database (`PRAGMA user_version`). Each migration runs in
/// one transaction. A database from a newer app version is not migrated down: the store
/// treats it like a corrupt cache and rebuilds it by syncing again.
enum LibrarySchema {
    static let currentVersion = 8

    enum Error: Swift.Error, Equatable {
        /// Written by a newer app; the store is rebuilt.
        case newerVersion(Int)
        /// Not migrated yet; the library store migrates before anyone else opens the file.
        case olderVersion(Int)
    }

    /// Migrations by target version. Append; never edit a shipped one.
    static let migrations: [(version: Int, sql: String)] = [
        (1, version1),
        (2, version2),
        (3, version3),
        (4, version4),
        (5, version5),
        (6, version6),
        (7, version7),
        (8, version8),
    ]

    static func migrate(_ connection: SQLiteConnection) throws {
        let version = try connection.userVersion
        guard version <= currentVersion else { throw Error.newerVersion(version) }
        for migration in migrations where migration.version > version {
            try connection.transaction {
                try connection.execute(migration.sql)
                // v8's other names are made in Swift (Apple's text conversion), in the same transaction.
                if migration.version == 8 { try fillOtherNames(connection) }
                try connection.setUserVersion(migration.version)
            }
        }
    }

    private static let version1 = """
        CREATE TABLE meta(key TEXT PRIMARY KEY, value TEXT NOT NULL) WITHOUT ROWID;

        CREATE TABLE artist(
            rowid INTEGER PRIMARY KEY, id TEXT NOT NULL UNIQUE, name TEXT NOT NULL, sort_name TEXT NOT NULL,
            image_tag TEXT);
        CREATE INDEX artist_sort ON artist(sort_name COLLATE NOCASE, id);

        CREATE TABLE album(
            rowid INTEGER PRIMARY KEY, id TEXT NOT NULL UNIQUE, title TEXT NOT NULL, sort_name TEXT NOT NULL,
            artist_name TEXT NOT NULL, artist_ids TEXT NOT NULL, genre_ids TEXT NOT NULL, year INTEGER,
            track_count INTEGER, date_added REAL, image_tag TEXT);
        CREATE INDEX album_sort ON album(sort_name COLLATE NOCASE, id);
        CREATE INDEX album_added ON album(date_added DESC);

        -- Rewritten whenever an album's artist_ids/genre_ids change.
        CREATE TABLE album_artist(
            album_id TEXT NOT NULL, artist_id TEXT NOT NULL, position INTEGER NOT NULL,
            PRIMARY KEY(album_id, artist_id)) WITHOUT ROWID;
        CREATE INDEX album_artist_artist ON album_artist(artist_id);
        CREATE TABLE album_genre(album_id TEXT NOT NULL, genre_id TEXT NOT NULL, PRIMARY KEY(album_id, genre_id)) WITHOUT ROWID;
        CREATE INDEX album_genre_genre ON album_genre(genre_id);

        -- removed_at: gone from the server but kept because the user retained it (pinned
        -- downloads). Such rows are hidden from browsing and search.
        CREATE TABLE track(
            rowid INTEGER PRIMARY KEY, id TEXT NOT NULL UNIQUE, title TEXT NOT NULL, sort_name TEXT NOT NULL,
            artist_name TEXT NOT NULL, album_id TEXT, album_title TEXT, track_number INTEGER, disc_number INTEGER,
            duration REAL, year INTEGER, date_added REAL, image_tag TEXT, removed_at REAL);
        -- Partial: browsing filters on removed_at, and deep pages then skip rows in the index alone.
        CREATE INDEX track_sort ON track(sort_name COLLATE NOCASE, id) WHERE removed_at IS NULL;
        CREATE INDEX track_album ON track(album_id, disc_number, track_number);

        CREATE TABLE playlist(
            rowid INTEGER PRIMARY KEY, id TEXT NOT NULL UNIQUE, name TEXT NOT NULL, sort_name TEXT NOT NULL,
            track_count INTEGER, date_added REAL, image_tag TEXT);
        CREATE INDEX playlist_sort ON playlist(sort_name COLLATE NOCASE, id);
        CREATE TABLE playlist_entry(
            playlist_id TEXT NOT NULL, position INTEGER NOT NULL, entry_id TEXT NOT NULL, track_id TEXT NOT NULL,
            PRIMARY KEY(playlist_id, position)) WITHOUT ROWID;

        CREATE TABLE genre(
            rowid INTEGER PRIMARY KEY, id TEXT NOT NULL UNIQUE, name TEXT NOT NULL, sort_name TEXT NOT NULL);
        CREATE INDEX genre_sort ON genre(sort_name COLLATE NOCASE, id);

        -- key: case- and diacritic-folded text, so "Beatles" and "beatles" are one entry.
        CREATE TABLE recent_search(key TEXT PRIMARY KEY, text TEXT NOT NULL, used_at REAL NOT NULL) WITHOUT ROWID;

        -- Items the user keeps even if the server removes them (pinned downloads).
        CREATE TABLE retained_item(item_id TEXT PRIMARY KEY) WITHOUT ROWID;

        \(fts("artist", ["name"]))
        \(fts("album", ["title", "artist_name"]))
        \(fts("track", ["title", "artist_name", "album_title"]))
        \(fts("playlist", ["name"]))
        """

    /// Playback fields. They come with the default song listing, so sync requests
    /// don't change. Songs stored before v2 lack them: dropping the watermark makes the next
    /// sync a full listing, which fills them.
    private static let version2 = """
        ALTER TABLE track ADD COLUMN container TEXT;
        ALTER TABLE track ADD COLUMN normalization_gain REAL;
        ALTER TABLE track ADD COLUMN album_normalization_gain REAL;
        DELETE FROM meta WHERE key = 'watermark';
        """

    /// Downloads, Smart Cache and local listening events. Paths are relative to
    /// `DownloadLocation.baseDirectory`; nothing here holds a URL, host or token.
    private static let version3 = """
        -- What the user asked to keep offline (album, playlist or single song).
        CREATE TABLE download_collection(
            kind TEXT NOT NULL, item_id TEXT NOT NULL, requested_at REAL NOT NULL,
            PRIMARY KEY(kind, item_id)) WITHOUT ROWID;
        -- Which collections hold a song. A song is pinned while it has at least one row here.
        CREATE TABLE download_pin(
            track_id TEXT NOT NULL, kind TEXT NOT NULL, item_id TEXT NOT NULL,
            PRIMARY KEY(track_id, kind, item_id)) WITHOUT ROWID;
        CREATE INDEX download_pin_collection ON download_pin(kind, item_id);
        -- Committed files, one per song and partition ('pinned' or 'cache').
        CREATE TABLE download_file(
            track_id TEXT NOT NULL, partition TEXT NOT NULL, relative_path TEXT NOT NULL,
            byte_count INTEGER NOT NULL, quality TEXT NOT NULL, duration REAL, completed_at REAL NOT NULL,
            last_played_at REAL,
            PRIMARY KEY(track_id, partition)) WITHOUT ROWID;
        -- Transfers still to do ('queued') or given up on ('failed', retryable by the user).
        CREATE TABLE download_job(
            track_id TEXT NOT NULL, partition TEXT NOT NULL, state TEXT NOT NULL, quality TEXT NOT NULL,
            attempts INTEGER NOT NULL DEFAULT 0, failure TEXT, requested_at REAL NOT NULL,
            PRIMARY KEY(track_id, partition)) WITHOUT ROWID;
        CREATE INDEX download_job_order ON download_job(state, partition, requested_at);
        -- Artwork stored with pinned downloads, per album (or song without an album).
        CREATE TABLE download_artwork(
            item_id TEXT PRIMARY KEY, relative_path TEXT NOT NULL, byte_count INTEGER NOT NULL) WITHOUT ROWID;
        -- Local listening events ('meaningful' or 'skip') for Smart Cache scoring.
        CREATE TABLE listen_event(rowid INTEGER PRIMARY KEY, track_id TEXT NOT NULL, kind TEXT NOT NULL, at REAL NOT NULL);
        CREATE INDEX listen_event_track ON listen_event(track_id, at);
        CREATE INDEX listen_event_at ON listen_event(at);
        """

    /// Favorites, changes waiting for the server, and playlist permissions. Listening
    /// history stays in `listen_event` (v3), now kept longer (`ListeningHistory.retention`).
    private static let version4 = """
        -- Favorite songs as the server last listed them. added_at: when this device first saw
        -- the song as a favorite (for ordering). Unsent changes are in pending_change and
        -- shown on top of this.
        CREATE TABLE favorite(item_id TEXT PRIMARY KEY, added_at REAL NOT NULL) WITHOUT ROWID;
        -- Changes the server hasn't confirmed yet, replayed oldest first. kind: 'favorite'
        -- (payload: the wanted state), 'played' (payload: when the meaningful listen ended),
        -- 'playlist' (payload: one edit, item_id = playlist). state: 'pending'; 'sent' once a
        -- request may have reached the server (it is checked against the server before it is
        -- sent again); 'conflict' when it can't be applied as made (shown, never forced).
        -- attempt: what the playlist looked like when the request went out (JSON).
        CREATE TABLE pending_change(
            rowid INTEGER PRIMARY KEY, kind TEXT NOT NULL, item_id TEXT NOT NULL, payload TEXT NOT NULL,
            created_at REAL NOT NULL, state TEXT NOT NULL, attempts INTEGER NOT NULL DEFAULT 0,
            attempt TEXT, failure TEXT);
        CREATE INDEX pending_change_item ON pending_change(kind, item_id);
        -- What this account may do with a playlist (the server's owner and share checks).
        CREATE TABLE playlist_access(
            playlist_id TEXT PRIMARY KEY, can_edit INTEGER NOT NULL, can_delete INTEGER NOT NULL,
            checked_at REAL NOT NULL) WITHOUT ROWID;
        """

    /// Search fields and cached lyrics.
    /// - Album artist is filled here from the synced albums, so songs are searchable by it at
    ///   once. Composer comes only from the server (`Fields=People`): dropping the watermark
    ///   makes the next sync a full listing, which fills both from the songs themselves.
    /// - The song index gets the two columns. FTS5 can't add columns, so it is rebuilt from
    ///   the table (no server request).
    /// - `lyrics`: text of lyrics already saved on this device (`LyricsCache`), one row per
    ///   song, with its source (`server` or `lrclib`) so provider lyrics can be left out.
    private static let version5 = """
        ALTER TABLE track ADD COLUMN album_artist TEXT;
        ALTER TABLE track ADD COLUMN composer TEXT;
        UPDATE track SET album_artist = (SELECT artist_name FROM album WHERE album.id = track.album_id)
            WHERE album_id IS NOT NULL;
        DELETE FROM meta WHERE key = 'watermark';

        DROP TRIGGER track_ai;
        DROP TRIGGER track_ad;
        DROP TRIGGER track_au;
        DROP TABLE track_fts;
        \(fts("track", trackSearchColumns))
        INSERT INTO track_fts(track_fts) VALUES('rebuild');

        CREATE TABLE lyrics(rowid INTEGER PRIMARY KEY, track_id TEXT NOT NULL UNIQUE, source TEXT NOT NULL, text TEXT NOT NULL);
        \(fts("lyrics", ["text"]))
        CREATE TRIGGER track_lyrics_ad AFTER DELETE ON track BEGIN DELETE FROM lyrics WHERE track_id = old.id; END;
        """

    /// Songs the user took out of Smart Cache (Phase 29), each with the time of the removal:
    /// that song's listening history up to then no longer counts for Smart Cache. Nothing
    /// else changes; the watermark stays, so no sync is forced.
    private static let version6 = """
        CREATE TABLE smart_cache_removal(track_id TEXT PRIMARY KEY, removed_at REAL NOT NULL) WITHOUT ROWID;
        """

    /// Whether a listen was of the whole song (Phase 29, round 1): Smart Cache counts only
    /// those. Listens recorded before this are 0: nobody knows how much of the song was
    /// heard, and the user chose to count only new ones.
    private static let version7 = """
        ALTER TABLE listen_event ADD COLUMN heard_all INTEGER NOT NULL DEFAULT 0;
        """

    /// Other names (Phase 32, R27-5): Latin readings of names written in another script and
    /// sort-name words the names lack (`OtherNames`), so they are found by Latin typing.
    /// - Each searched table gets `other_names` (NULL when there are none, as for most names),
    ///   and its index gets it as the last column. FTS5 can't add columns, so the four indexes
    ///   are rebuilt from their tables (no server request); the watermark stays.
    /// - `migrate` then fills `other_names` of the stored rows in the same transaction (the
    ///   triggers update the indexes), so they are found before the next sync.
    /// - `search_alias`: names of an item from other sources (a later phase), one row per name;
    ///   the writer adds them to the item's `other_names`. A new source needs neither a schema
    ///   change nor an index rebuild.
    private static let version8 = otherNamesIndexes.map { table, columns in
        """
        ALTER TABLE \(table) ADD COLUMN other_names TEXT;
        DROP TRIGGER \(table)_ai;
        DROP TRIGGER \(table)_ad;
        DROP TRIGGER \(table)_au;
        DROP TABLE \(table)_fts;
        \(fts(table, columns + ["other_names"]))
        INSERT INTO \(table)_fts(\(table)_fts) VALUES('rebuild');
        """
    }.joined(separator: "\n") + """

        CREATE TABLE search_alias(
            item_id TEXT NOT NULL, source TEXT NOT NULL, name TEXT NOT NULL,
            PRIMARY KEY(item_id, source, name)) WITHOUT ROWID;
        """

    /// Song index columns since v5, in the order of `LibraryReader`'s `bm25` weights.
    static let trackSearchColumns = ["title", "artist_name", "album_title", "album_artist", "composer"]

    /// The searched tables and their name columns as v8 indexes them (then `other_names`).
    /// v8's SQL is made from this: never change it.
    static let otherNamesIndexes: [(table: String, columns: [String])] = [
        ("artist", ["name"]), ("album", ["title", "artist_name"]), ("track", trackSearchColumns), ("playlist", ["name"]),
    ]

    static let fillPageSize = 2_000

    /// v8: the other names of every stored row, with one reader for the whole library.
    private static func fillOtherNames(_ connection: SQLiteConnection) throws {
        let reader = LatinReader()
        var filled = 0
        for (table, columns) in otherNamesIndexes {
            // A page at a time, so a large library isn't held in memory at once.
            var last = Int.min
            while true {
                let rows = try connection.query("""
                    SELECT rowid, sort_name, \(columns.joined(separator: ", ")) FROM \(table)
                    WHERE rowid > ? ORDER BY rowid LIMIT \(fillPageSize)
                    """, [.int(last)]) { row in
                    (row.int(0), row.text(1), columns.indices.map { row.optionalText(Int32($0) + 2) })
                }
                guard let end = rows.last?.0 else { break }
                last = end
                // Rows without other names (most) aren't written, so no trigger fires for them.
                for (rowid, sortName, names) in rows {
                    guard let text = OtherNames.text(names: names, sortName: sortName, reader: reader) else { continue }
                    try connection.run("UPDATE \(table) SET other_names = ? WHERE rowid = ?", [.text(text), .int(rowid)])
                    filled += 1
                }
            }
        }
        if filled > 0 {
            try connection.run("""
                INSERT INTO meta(key, value) VALUES('searchRevision', '1')
                ON CONFLICT(key) DO UPDATE SET value = CAST(value AS INTEGER) + 1
                """)
        }
    }

    /// External-content FTS5 index over `table`, kept in sync by triggers. `unicode61` with
    /// `remove_diacritics 2` makes matching case- and accent-insensitive; prefix indexes keep
    /// the first keystrokes fast (measured in the data-store benchmark).
    private static func fts(_ table: String, _ columns: [String]) -> String {
        let list = columns.joined(separator: ", ")
        let new = columns.map { "new.\($0)" }.joined(separator: ", ")
        let old = columns.map { "old.\($0)" }.joined(separator: ", ")
        return """
            CREATE VIRTUAL TABLE \(table)_fts USING fts5(\(list), content='\(table)', content_rowid='rowid',
                tokenize = 'unicode61 remove_diacritics 2', prefix = '1 2 3');
            CREATE TRIGGER \(table)_ai AFTER INSERT ON \(table) BEGIN
                INSERT INTO \(table)_fts(rowid, \(list)) VALUES (new.rowid, \(new)); END;
            CREATE TRIGGER \(table)_ad AFTER DELETE ON \(table) BEGIN
                INSERT INTO \(table)_fts(\(table)_fts, rowid, \(list)) VALUES ('delete', old.rowid, \(old)); END;
            CREATE TRIGGER \(table)_au AFTER UPDATE OF \(list) ON \(table) BEGIN
                INSERT INTO \(table)_fts(\(table)_fts, rowid, \(list)) VALUES ('delete', old.rowid, \(old));
                INSERT INTO \(table)_fts(rowid, \(list)) VALUES (new.rowid, \(new)); END;
            """
    }
}
