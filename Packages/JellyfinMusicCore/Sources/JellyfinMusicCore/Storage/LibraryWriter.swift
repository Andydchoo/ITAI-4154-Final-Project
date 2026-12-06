import Foundation

/// The kinds of items sync lists and the store keeps.
public enum LibraryItemKind: String, Sendable {
    case artist, album, track, playlist, genre
}

/// Sync bookkeeping kept in the database.
public struct LibrarySyncState: Equatable, Sendable {
    /// Server time of the last successful sync of songs and albums; the next incremental
    /// sync asks for items saved since then (minus a safety margin).
    public var watermark: Date?
    public var lastSync: Date?
    public var lastFullSync: Date?

    public init(watermark: Date? = nil, lastSync: Date? = nil, lastFullSync: Date? = nil) {
        self.watermark = watermark
        self.lastSync = lastSync
        self.lastFullSync = lastFullSync
    }
}

/// The library database's write connection for sync and personal data; those writes happen
/// here in batched transactions, off the main actor. Only records (value types) come in.
/// (`DownloadDatabase` opens a second write connection of its own, so the download manager
/// can check and write without a suspension point.)
///
/// Upserts skip rows whose content didn't change, so re-syncing an unchanged library writes
/// almost nothing. After every committed library change, `changes` yields once so the UI can
/// re-query.
public actor LibraryWriter {
    /// Internal so the personal writes (`Personal/PersonalStore.swift`) share it.
    let connection: SQLiteConnection
    public nonisolated let changes: AsyncStream<Void>
    let continuation: AsyncStream<Void>.Continuation
    /// After every committed personal change (favorites, history, unsent playlist edits),
    /// which library screens don't show: those re-query on `changes` only.
    public nonisolated let personalChanges: AsyncStream<Void>
    let personalContinuation: AsyncStream<Void>.Continuation
    /// Makes the other names of every write (v8). Kept by this actor, used only on it, so its
    /// tokenizer is made once and an artist or album read in one sync page isn't read again.
    let latinReader = LatinReader()

    init(url: URL) throws {
        connection = try SQLiteConnection(url: url)
        try connection.execute("PRAGMA journal_mode = WAL; PRAGMA synchronous = NORMAL;")
        try LibrarySchema.migrate(connection)
        // IDs seen during the current full listing, per kind; lives only on this connection.
        try connection.execute("""
            CREATE TEMP TABLE IF NOT EXISTS seen(kind TEXT NOT NULL, id TEXT NOT NULL, PRIMARY KEY(kind, id)) WITHOUT ROWID
            """)
        (changes, continuation) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(1))
        (personalChanges, personalContinuation) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(1))
    }

    deinit {
        continuation.finish()
        personalContinuation.finish()
    }

    // MARK: - Upserts (one transaction per call, i.e. per sync page)

    /// Returns the number of rows inserted or changed.
    @discardableResult
    public func upsert(_ records: [ArtistRecord], markSeen: Bool = false) throws -> Int {
        try write(.artist, ids: records.map(\.id), markSeen: markSeen) {
            let otherNames = try OtherNamesBatch(connection, reader: latinReader)
            return try records.reduce(0) { changed, record in
                try connection.run("""
                    INSERT INTO artist(id, name, sort_name, image_tag, other_names) VALUES(?, ?, ?, ?, ?)
                    ON CONFLICT(id) DO UPDATE SET name = excluded.name, sort_name = excluded.sort_name,
                        image_tag = excluded.image_tag, other_names = excluded.other_names
                    WHERE name IS NOT excluded.name OR sort_name IS NOT excluded.sort_name
                        OR image_tag IS NOT excluded.image_tag OR other_names IS NOT excluded.other_names
                    """, [.text(record.id), .text(record.name), .text(record.sortName), .optional(record.imageTag),
                          try otherNames.value(id: record.id, names: [record.name], sortName: record.sortName)])
                return changed + connection.changes
            }
        }
    }

    @discardableResult
    public func upsert(_ records: [AlbumRecord], markSeen: Bool = false) throws -> Int {
        try write(.album, ids: records.map(\.id), markSeen: markSeen) {
            let otherNames = try OtherNamesBatch(connection, reader: latinReader)
            return try records.reduce(0) { changed, record in
                let artistIDs = record.artistIDs.joined(separator: ",")
                let genreIDs = record.genreIDs.joined(separator: ",")
                try connection.run("""
                    INSERT INTO album(id, title, sort_name, artist_name, artist_ids, genre_ids, year, track_count,
                        date_added, image_tag, other_names)
                    VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    ON CONFLICT(id) DO UPDATE SET title = excluded.title, sort_name = excluded.sort_name,
                        artist_name = excluded.artist_name, artist_ids = excluded.artist_ids,
                        genre_ids = excluded.genre_ids, year = excluded.year, track_count = excluded.track_count,
                        date_added = excluded.date_added, image_tag = excluded.image_tag,
                        other_names = excluded.other_names
                    WHERE title IS NOT excluded.title OR sort_name IS NOT excluded.sort_name
                        OR artist_name IS NOT excluded.artist_name OR artist_ids IS NOT excluded.artist_ids
                        OR genre_ids IS NOT excluded.genre_ids OR year IS NOT excluded.year
                        OR track_count IS NOT excluded.track_count OR date_added IS NOT excluded.date_added
                        OR image_tag IS NOT excluded.image_tag OR other_names IS NOT excluded.other_names
                    """, [.text(record.id), .text(record.title), .text(record.sortName), .text(record.artistName),
                          .text(artistIDs), .text(genreIDs), .optional(record.year), .optional(record.trackCount),
                          .optional(record.dateAdded?.timeIntervalSince1970), .optional(record.imageTag),
                          try otherNames.value(id: record.id, names: [record.title, record.artistName], sortName: record.sortName)])
                guard connection.changes > 0 else { return changed }
                try relink(album: record)
                return changed + 1
            }
        }
    }

    @discardableResult
    public func upsert(_ records: [TrackRecord], markSeen: Bool = false) throws -> Int {
        try write(.track, ids: records.map(\.id), markSeen: markSeen) {
            let otherNames = try OtherNamesBatch(connection, reader: latinReader)
            return try records.reduce(0) { changed, record in
                try connection.run("""
                    INSERT INTO track(id, title, sort_name, artist_name, album_id, album_title, track_number,
                        disc_number, duration, year, date_added, image_tag, container, normalization_gain,
                        album_normalization_gain, album_artist, composer, other_names)
                    VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    ON CONFLICT(id) DO UPDATE SET title = excluded.title, sort_name = excluded.sort_name,
                        artist_name = excluded.artist_name, album_id = excluded.album_id,
                        album_title = excluded.album_title, track_number = excluded.track_number,
                        disc_number = excluded.disc_number, duration = excluded.duration, year = excluded.year,
                        date_added = excluded.date_added, image_tag = excluded.image_tag,
                        container = excluded.container, normalization_gain = excluded.normalization_gain,
                        album_normalization_gain = excluded.album_normalization_gain,
                        album_artist = excluded.album_artist, composer = excluded.composer,
                        other_names = excluded.other_names, removed_at = NULL
                    WHERE title IS NOT excluded.title OR sort_name IS NOT excluded.sort_name
                        OR artist_name IS NOT excluded.artist_name OR album_id IS NOT excluded.album_id
                        OR album_title IS NOT excluded.album_title OR track_number IS NOT excluded.track_number
                        OR disc_number IS NOT excluded.disc_number OR duration IS NOT excluded.duration
                        OR year IS NOT excluded.year OR date_added IS NOT excluded.date_added
                        OR image_tag IS NOT excluded.image_tag OR container IS NOT excluded.container
                        OR normalization_gain IS NOT excluded.normalization_gain
                        OR album_normalization_gain IS NOT excluded.album_normalization_gain
                        OR album_artist IS NOT excluded.album_artist OR composer IS NOT excluded.composer
                        OR other_names IS NOT excluded.other_names OR removed_at IS NOT NULL
                    """, [.text(record.id), .text(record.title), .text(record.sortName), .text(record.artistName),
                          .optional(record.albumID), .optional(record.albumTitle), .optional(record.trackNumber),
                          .optional(record.discNumber), .optional(record.duration), .optional(record.year),
                          .optional(record.dateAdded?.timeIntervalSince1970), .optional(record.imageTag),
                          .optional(record.container), .optional(record.normalizationGain),
                          .optional(record.albumNormalizationGain), .optional(record.albumArtist),
                          .optional(record.composer),
                          try otherNames.value(id: record.id, names: [record.title, record.artistName, record.albumTitle,
                                                                     record.albumArtist, record.composer], sortName: record.sortName)])
                return changed + connection.changes
            }
        }
    }

    @discardableResult
    public func upsert(_ records: [PlaylistRecord], markSeen: Bool = false) throws -> Int {
        try write(.playlist, ids: records.map(\.id), markSeen: markSeen) {
            let otherNames = try OtherNamesBatch(connection, reader: latinReader)
            return try records.reduce(0) { changed, record in
                try connection.run("""
                    INSERT INTO playlist(id, name, sort_name, track_count, date_added, image_tag, other_names)
                    VALUES(?, ?, ?, ?, ?, ?, ?)
                    ON CONFLICT(id) DO UPDATE SET name = excluded.name, sort_name = excluded.sort_name,
                        track_count = excluded.track_count, date_added = excluded.date_added,
                        image_tag = excluded.image_tag, other_names = excluded.other_names
                    WHERE name IS NOT excluded.name OR sort_name IS NOT excluded.sort_name
                        OR track_count IS NOT excluded.track_count OR date_added IS NOT excluded.date_added
                        OR image_tag IS NOT excluded.image_tag OR other_names IS NOT excluded.other_names
                    """, [.text(record.id), .text(record.name), .text(record.sortName), .optional(record.trackCount),
                          .optional(record.dateAdded?.timeIntervalSince1970), .optional(record.imageTag),
                          try otherNames.value(id: record.id, names: [record.name], sortName: record.sortName)])
                return changed + connection.changes
            }
        }
    }

    @discardableResult
    public func upsert(_ records: [GenreRecord], markSeen: Bool = false) throws -> Int {
        try write(.genre, ids: records.map(\.id), markSeen: markSeen) {
            try records.reduce(0) { changed, record in
                try connection.run("""
                    INSERT INTO genre(id, name, sort_name) VALUES(?, ?, ?)
                    ON CONFLICT(id) DO UPDATE SET name = excluded.name, sort_name = excluded.sort_name
                    WHERE name IS NOT excluded.name OR sort_name IS NOT excluded.sort_name
                    """, [.text(record.id), .text(record.name), .text(record.sortName)])
                return changed + connection.changes
            }
        }
    }

    /// Replaces a playlist's songs with a complete, ordered list. Returns true if it changed.
    @discardableResult
    public func replaceEntries(ofPlaylist playlistID: String, with entries: [PlaylistEntryRecord]) throws -> Bool {
        let current = try connection.query(
            "SELECT entry_id, track_id FROM playlist_entry WHERE playlist_id = ? ORDER BY position", [.text(playlistID)]
        ) { PlaylistEntryRecord(entryID: $0.text(0), trackID: $0.text(1)) }
        guard current != entries else { return false }
        try connection.transaction {
            try connection.run("DELETE FROM playlist_entry WHERE playlist_id = ?", [.text(playlistID)])
            for (position, entry) in entries.enumerated() {
                try connection.run(
                    "INSERT INTO playlist_entry(playlist_id, position, entry_id, track_id) VALUES(?, ?, ?, ?)",
                    [.text(playlistID), .int(position), .text(entry.entryID), .text(entry.trackID)]
                )
            }
        }
        continuation.yield()
        return true
    }

    // MARK: - Full listings and removal

    /// Starts a full listing of `kind`: forgets which IDs were seen.
    public func beginListing(_ kind: LibraryItemKind) throws {
        try connection.run("DELETE FROM seen WHERE kind = ?", [.text(kind.rawValue)])
    }

    /// Number of distinct IDs seen since `beginListing(kind)`.
    public func seenCount(_ kind: LibraryItemKind) throws -> Int {
        try connection.scalar("SELECT count(*) FROM seen WHERE kind = ?", [.text(kind.rawValue)])
    }

    /// Deletes every item of `kind` that the just-completed full listing didn't contain.
    /// Only call it after a *complete and consistent* listing; otherwise items that merely
    /// weren't fetched would be lost. Retained songs (pinned downloads) are kept and marked
    /// removed instead. Never touches files. Returns the number of items removed.
    @discardableResult
    public func removeUnseen(_ kind: LibraryItemKind) throws -> Int {
        let now = Date.now
        let table = kind.rawValue
        let unseen = "id NOT IN (SELECT id FROM seen WHERE kind = '\(table)')"
        let removed = try connection.transaction { () throws -> Int in
            switch kind {
            case .album:
                try connection.run("DELETE FROM album_artist WHERE album_id IN (SELECT id FROM album WHERE \(unseen))")
                try connection.run("DELETE FROM album_genre WHERE album_id IN (SELECT id FROM album WHERE \(unseen))")
            case .playlist:
                try connection.run("DELETE FROM playlist_entry WHERE playlist_id IN (SELECT id FROM playlist WHERE \(unseen))")
            case .track:
                try connection.run("""
                    UPDATE track SET removed_at = ? WHERE \(unseen) AND removed_at IS NULL
                        AND id IN (SELECT item_id FROM retained_item)
                    """, [.double(now.timeIntervalSince1970)])
                let marked = connection.changes
                try connection.run("DELETE FROM track WHERE \(unseen) AND id NOT IN (SELECT item_id FROM retained_item)")
                return marked + connection.changes
            case .artist, .genre:
                break
            }
            try connection.run("DELETE FROM \(table) WHERE \(unseen)")
            return connection.changes
        }
        if removed > 0 { try noteSearchWordsChanged() }
        try connection.run("DELETE FROM seen WHERE kind = ?", [.text(table)])
        if removed > 0 { continuation.yield() }
        return removed
    }

    /// Local number of items of `kind`, as the server would count them (retained songs the
    /// server removed are excluded).
    public func count(_ kind: LibraryItemKind) throws -> Int {
        kind == .track
            ? try connection.scalar("SELECT count(*) FROM track WHERE removed_at IS NULL")
            : try connection.scalar("SELECT count(*) FROM \(kind.rawValue)")
    }

    /// Marks items the user keeps even if the server removes them (pinned downloads).
    public func retain(_ itemIDs: [String]) throws {
        try connection.transaction {
            for id in itemIDs {
                try connection.run("INSERT OR IGNORE INTO retained_item(item_id) VALUES(?)", [.text(id)])
            }
        }
    }

    // MARK: - Sync state

    public func syncState() throws -> LibrarySyncState {
        let values = Dictionary(uniqueKeysWithValues: try connection.query("SELECT key, value FROM meta") {
            ($0.text(0), $0.text(1))
        })
        func date(_ key: String) -> Date? { values[key].flatMap(Double.init).map(Date.init(timeIntervalSince1970:)) }
        return LibrarySyncState(watermark: date("watermark"), lastSync: date("lastSync"), lastFullSync: date("lastFullSync"))
    }

    public func setSyncState(_ state: LibrarySyncState) throws {
        try connection.transaction {
            for (key, date) in [("watermark", state.watermark), ("lastSync", state.lastSync), ("lastFullSync", state.lastFullSync)] {
                if let date {
                    try connection.run("INSERT OR REPLACE INTO meta(key, value) VALUES(?, ?)",
                                       [.text(key), .text(String(date.timeIntervalSince1970))])
                } else {
                    try connection.run("DELETE FROM meta WHERE key = ?", [.text(key)])
                }
            }
        }
    }

    // MARK: - Recent searches

    public static let recentSearchLimit = 20

    /// Records a search the user made. Repeating one moves it to the top.
    public func addRecentSearch(_ text: String, at date: Date = .now) throws {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        try connection.transaction {
            try connection.run("INSERT OR REPLACE INTO recent_search(key, text, used_at) VALUES(?, ?, ?)",
                               [.text(RecentSearch.key(for: trimmed)), .text(trimmed), .double(date.timeIntervalSince1970)])
            try connection.run("""
                DELETE FROM recent_search WHERE key NOT IN
                    (SELECT key FROM recent_search ORDER BY used_at DESC LIMIT \(Self.recentSearchLimit))
                """)
        }
    }

    public func deleteRecentSearch(_ search: RecentSearch) throws {
        try connection.run("DELETE FROM recent_search WHERE key = ?", [.text(search.id)])
    }

    public func clearRecentSearches() throws {
        try connection.run("DELETE FROM recent_search")
    }

    // MARK: - Saved lyrics for search

    /// Indexes the text of lyrics saved on this device, or removes a song's entry when its
    /// source says it has none (`lyrics` nil). Songs not in this library are ignored. Server
    /// lyrics are never replaced by provider lyrics. Library screens don't show lyrics, so
    /// this doesn't signal `changes`. Returns the number of rows changed.
    @discardableResult
    public func indexLyrics(_ entries: [LyricsIndexEntry]) throws -> Int {
        try connection.transaction {
            try entries.reduce(0) { changed, entry in
                if let text = entry.text {
                    try connection.run("""
                        INSERT INTO lyrics(track_id, source, text) SELECT ?, ?, ? WHERE EXISTS (SELECT 1 FROM track WHERE id = ?)
                        ON CONFLICT(track_id) DO UPDATE SET source = excluded.source, text = excluded.text
                        WHERE (lyrics.source IS NOT excluded.source OR lyrics.text IS NOT excluded.text)
                            AND NOT (lyrics.source = 'server' AND excluded.source <> 'server')
                        """, [.text(entry.trackID), .text(entry.source.rawValue), .text(text), .text(entry.trackID)])
                } else {
                    try connection.run("DELETE FROM lyrics WHERE track_id = ? AND source = ?",
                                       [.text(entry.trackID), .text(entry.source.rawValue)])
                }
                return changed + connection.changes
            }
        }
    }

    /// Whether lyrics saved before this library was opened were indexed once already.
    public func hasIndexedSavedLyrics() throws -> Bool {
        try connection.scalar("SELECT count(*) FROM meta WHERE key = 'lyricsIndexed'") > 0
    }

    public func setIndexedSavedLyrics() throws {
        try connection.run("INSERT OR REPLACE INTO meta(key, value) VALUES('lyricsIndexed', '1')")
    }

    // MARK: - Internals

    /// Counts changes to searchable names (`meta.searchRevision`), so the reader rebuilds its
    /// typo-correction words only then, not after saved lyrics, history or recent searches.
    func noteSearchWordsChanged() throws {
        try connection.run("""
            INSERT INTO meta(key, value) VALUES('searchRevision', '1')
            ON CONFLICT(key) DO UPDATE SET value = CAST(value AS INTEGER) + 1
            """)
    }

    /// Makes the `other_names` values of one write (schema v8, `OtherNames`) with the writer's
    /// reader, adding the names other sources stored in `search_alias` (looked up only if it
    /// has any). Lives within one actor call: its reader isn't Sendable.
    struct OtherNamesBatch {
        let connection: SQLiteConnection
        let reader: LatinReader
        let hasAliases: Bool

        init(_ connection: SQLiteConnection, reader: LatinReader) throws {
            self.connection = connection
            self.reader = reader
            hasAliases = try connection.scalar("SELECT EXISTS(SELECT 1 FROM search_alias)") > 0
        }

        func value(id: String, names: [String?], sortName: String) throws -> SQLiteValue {
            let aliases = hasAliases
                ? try connection.query("SELECT name FROM search_alias WHERE item_id = ? ORDER BY source, name", [.text(id)]) { $0.text(0) }
                : []
            return .optional(OtherNames.text(names: names, sortName: sortName, aliases: aliases, reader: reader))
        }
    }

    private func write(_ kind: LibraryItemKind, ids: [String], markSeen: Bool, _ body: () throws -> Int) throws -> Int {
        let changed = try connection.transaction { () throws -> Int in
            let changed = try body()
            if changed > 0 { try noteSearchWordsChanged() }
            if markSeen {
                for id in ids {
                    try connection.run("INSERT OR IGNORE INTO seen(kind, id) VALUES(?, ?)", [.text(kind.rawValue), .text(id)])
                }
            }
            return changed
        }
        if changed > 0 { continuation.yield() }
        return changed
    }

    private func relink(album record: AlbumRecord) throws {
        try connection.run("DELETE FROM album_artist WHERE album_id = ?", [.text(record.id)])
        for (position, artistID) in record.artistIDs.enumerated() {
            try connection.run("INSERT OR IGNORE INTO album_artist(album_id, artist_id, position) VALUES(?, ?, ?)",
                               [.text(record.id), .text(artistID), .int(position)])
        }
        try connection.run("DELETE FROM album_genre WHERE album_id = ?", [.text(record.id)])
        for genreID in record.genreIDs {
            try connection.run("INSERT OR IGNORE INTO album_genre(album_id, genre_id) VALUES(?, ?)",
                               [.text(record.id), .text(genreID)])
        }
    }
}
