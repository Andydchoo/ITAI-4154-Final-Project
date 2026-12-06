import Foundation

/// A change made on this device that the server hasn't confirmed yet (`pending_change`).
public struct PendingChange: Identifiable, Equatable, Sendable {
    public enum Kind: String, Sendable {
        case favorite, played, playlist
    }

    public enum State: String, Sendable {
        case pending
        /// A request went out and may have reached the server: checked before sending again.
        case sent
        /// Couldn't be applied as made; shown until the user retries or discards it.
        case conflict
    }

    public enum Change: Equatable, Sendable {
        case favorite(Bool)
        /// A meaningful listen that ended at this time.
        case played(Date)
        case playlist(PlaylistEdit)
    }

    public let id: Int
    /// The song (favorite, played) or playlist.
    public let itemID: String
    public let change: Change
    public let createdAt: Date
    public var state: State
    public var attempts: Int
    public var attempt: PlaylistAttempt?
    public var failure: String?

    public var kind: Kind {
        switch change {
        case .favorite: .favorite
        case .played: .played
        case .playlist: .playlist
        }
    }

    public var conflict: PlaylistConflict? {
        state == .conflict ? failure.flatMap(PlaylistConflict.init(rawValue:)) : nil
    }

    /// Payloads are plain text for favorites ("1"/"0") and plays (seconds since 1970), so
    /// SQL can read them; playlist edits are JSON.
    static func payload(_ change: Change) throws -> String {
        switch change {
        case .favorite(let on): on ? "1" : "0"
        case .played(let date): String(date.timeIntervalSince1970)
        case .playlist(let edit): String(decoding: try JSONEncoder().encode(edit), as: UTF8.self)
        }
    }

    static func change(kind: String, payload: String) -> Change? {
        switch Kind(rawValue: kind) {
        case .favorite: .favorite(payload == "1")
        case .played: Double(payload).map { .played(Date(timeIntervalSince1970: $0)) }
        case .playlist: (try? JSONDecoder().decode(PlaylistEdit.self, from: Data(payload.utf8))).map { .playlist($0) }
        case nil: nil
        }
    }
}

enum PersonalSQL {
    /// Listening events from a date on, oldest first. Parameter: the date as Unix seconds.
    static let listenEventsSince = "SELECT track_id, kind, at, heard_all FROM listen_event WHERE at >= ? ORDER BY at, rowid"

    /// A `listenEventsSince` row; nil for a kind this version doesn't know.
    static func listenEvent(_ row: SQLiteStatement) -> ListenEvent? {
        guard let kind = ListenEvent.Kind(rawValue: row.text(1)) else { return nil }
        return ListenEvent(trackID: row.text(0), kind: kind, date: Date(timeIntervalSince1970: row.double(2)),
                           heardAll: row.int(3) != 0)
    }

    /// Favorite song IDs as shown on this device: the server's list with the latest
    /// unconfirmed change of each song on top.
    static let effectiveFavorites = """
        SELECT item_id FROM favorite WHERE item_id NOT IN
            (SELECT item_id FROM pending_change WHERE kind = 'favorite' AND state != 'conflict')
        UNION
        SELECT p.item_id FROM pending_change p WHERE p.kind = 'favorite' AND p.state != 'conflict' AND p.payload = '1'
            AND p.rowid = (SELECT max(rowid) FROM pending_change q
                           WHERE q.kind = 'favorite' AND q.item_id = p.item_id AND q.state != 'conflict')
        """

    static let pendingColumns = "rowid, kind, item_id, payload, created_at, state, attempts, attempt, failure"

    static func pending(_ row: SQLiteStatement) -> PendingChange? {
        guard let change = PendingChange.change(kind: row.text(1), payload: row.text(3)),
              let state = PendingChange.State(rawValue: row.text(5))
        else { return nil }
        return PendingChange(
            id: row.int(0), itemID: row.text(2), change: change,
            createdAt: Date(timeIntervalSince1970: row.double(4)), state: state, attempts: row.int(6),
            attempt: row.optionalText(7).flatMap { try? JSONDecoder().decode(PlaylistAttempt.self, from: Data($0.utf8)) },
            failure: row.optionalText(8)
        )
    }
}

// MARK: - Writes

extension LibraryWriter {
    /// Records a finished play. A meaningful listen also queues its play report, in the
    /// same transaction, so a crash can't record one without the other.
    public func recordListen(_ event: ListenEvent, reportPlay: Bool = true) throws {
        try connection.transaction {
            try connection.run("INSERT INTO listen_event(track_id, kind, at, heard_all) VALUES(?, ?, ?, ?)",
                               [.text(event.trackID), .text(event.kind.rawValue), .double(event.date.timeIntervalSince1970),
                                .int(event.heardAll ? 1 : 0)])
            if reportPlay, event.kind == .meaningful {
                try insertPending(.played(event.date), itemID: event.trackID, at: event.date)
            }
        }
        personalContinuation.yield()
    }

    public func pruneListens(before date: Date) throws {
        try connection.run("DELETE FROM listen_event WHERE at < ?", [.double(date.timeIntervalSince1970)])
    }

    /// Replaces the server's favorites with a fresh listing (unconfirmed changes stay).
    public func replaceFavorites(_ ids: Set<String>, now: Date = .now) throws {
        let current = Set(try connection.query("SELECT item_id FROM favorite") { $0.text(0) })
        guard current != ids else { return }
        try connection.transaction {
            for id in current.subtracting(ids) {
                try connection.run("DELETE FROM favorite WHERE item_id = ?", [.text(id)])
            }
            for id in ids.subtracting(current) {
                try connection.run("INSERT INTO favorite(item_id, added_at) VALUES(?, ?)", [.text(id), .double(now.timeIntervalSince1970)])
            }
        }
        personalContinuation.yield()
    }

    /// The user (un)favorited a song: replaces any older change of it that wasn't sent yet.
    @discardableResult
    public func setFavorite(_ trackID: String, _ favorite: Bool, now: Date = .now) throws -> Int {
        let id = try connection.transaction { () throws -> Int in
            try connection.run("DELETE FROM pending_change WHERE kind = 'favorite' AND item_id = ? AND state != 'sent'", [.text(trackID)])
            return try insertPending(.favorite(favorite), itemID: trackID, at: now)
        }
        personalContinuation.yield()
        return id
    }

    /// The server confirmed a favorite change.
    public func confirmFavorite(change id: Int, trackID: String, isFavorite: Bool, now: Date = .now) throws {
        try connection.transaction {
            try connection.run("DELETE FROM pending_change WHERE rowid = ?", [.int(id)])
            if isFavorite {
                try connection.run("INSERT OR IGNORE INTO favorite(item_id, added_at) VALUES(?, ?)",
                                   [.text(trackID), .double(now.timeIntervalSince1970)])
            } else {
                try connection.run("DELETE FROM favorite WHERE item_id = ?", [.text(trackID)])
            }
        }
        personalContinuation.yield()
    }

    @discardableResult
    public func enqueue(_ edit: PlaylistEdit, playlistID: String, now: Date = .now) throws -> Int {
        let id = try insertPending(.playlist(edit), itemID: playlistID, at: now)
        personalContinuation.yield()
        return id
    }

    /// A request is about to go out: from now on its outcome is uncertain until answered.
    public func markSent(change id: Int, attempt: PlaylistAttempt?) throws {
        let json = try attempt.map { String(decoding: try JSONEncoder().encode($0), as: UTF8.self) }
        try connection.run("UPDATE pending_change SET state = 'sent', attempts = attempts + 1, attempt = ? WHERE rowid = ?",
                           [.optional(json), .int(id)])
    }

    /// Done (confirmed, or already true on the server).
    public func deletePending(change id: Int) throws {
        try connection.run("DELETE FROM pending_change WHERE rowid = ?", [.int(id)])
        personalContinuation.yield()
    }

    /// A failure that may be retried later; the change keeps its state.
    public func notePendingFailure(change id: Int, _ failure: String) throws {
        try connection.run("UPDATE pending_change SET failure = ? WHERE rowid = ?", [.text(failure), .int(id)])
    }

    public func markConflict(change id: Int, _ conflict: PlaylistConflict) throws {
        try connection.run("UPDATE pending_change SET state = 'conflict', failure = ? WHERE rowid = ?",
                           [.text(conflict.rawValue), .int(id)])
        personalContinuation.yield()
    }

    /// Retry: conflicts of the playlist become pending again. They are planned afresh, except
    /// a rebuild (its attempt is kept), which resumes from what the server shows.
    public func retryConflicts(playlistID: String) throws {
        try connection.run("""
            UPDATE pending_change SET state = 'pending', failure = NULL
            WHERE kind = 'playlist' AND item_id = ? AND state = 'conflict'
            """, [.text(playlistID)])
        personalContinuation.yield()
    }

    /// Discards every unconfirmed edit of a playlist (the server's version wins).
    public func discardEdits(playlistID: String) throws {
        try connection.run("DELETE FROM pending_change WHERE kind = 'playlist' AND item_id = ?", [.text(playlistID)])
        personalContinuation.yield()
    }

    /// Stores a playlist as just read from the server (after an edit or creation). With
    /// `completing`, that change is deleted in the same transaction, so no reader ever sees
    /// the server's new version with the change still applied on top (an add shown twice).
    public func storePlaylist(_ id: String, _ snapshot: PlaylistSnapshot, completing change: Int? = nil) throws {
        try connection.transaction {
            if let change {
                try connection.run("DELETE FROM pending_change WHERE rowid = ?", [.int(change)])
            }
            // other_names: schema v8 (`OtherNames`); the sort name is the name here.
            try connection.run("""
                INSERT INTO playlist(id, name, sort_name, track_count, date_added, other_names) VALUES(?, ?, ?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET name = excluded.name, sort_name = excluded.sort_name,
                    track_count = excluded.track_count, other_names = excluded.other_names
                WHERE name != excluded.name OR track_count IS NOT excluded.track_count
                    OR other_names IS NOT excluded.other_names
                """, [.text(id), .text(snapshot.name), .text(snapshot.name), .int(snapshot.entries.count),
                      .double(Date.now.timeIntervalSince1970),
                      try OtherNamesBatch(connection, reader: latinReader).value(id: id, names: [snapshot.name], sortName: snapshot.name)])
            if connection.changes > 0 { try noteSearchWordsChanged() }
            try connection.run("DELETE FROM playlist_entry WHERE playlist_id = ?", [.text(id)])
            for (position, entry) in snapshot.entries.enumerated() {
                try connection.run("INSERT INTO playlist_entry(playlist_id, position, entry_id, track_id) VALUES(?, ?, ?, ?)",
                                   [.text(id), .int(position), .text(entry.entryID), .text(entry.trackID)])
            }
        }
        // The playlist itself (name, songs) is library data too.
        continuation.yield()
        personalContinuation.yield()
    }

    /// Forgets a playlist the server deleted.
    public func deletePlaylistLocally(_ id: String) throws {
        try connection.transaction {
            try connection.run("DELETE FROM playlist_entry WHERE playlist_id = ?", [.text(id)])
            try connection.run("DELETE FROM playlist WHERE id = ?", [.text(id)])
            try connection.run("DELETE FROM pending_change WHERE kind = 'playlist' AND item_id = ?", [.text(id)])
            try connection.run("DELETE FROM playlist_access WHERE playlist_id = ?", [.text(id)])
            try noteSearchWordsChanged()
        }
        // The playlist itself (name, songs) is library data too.
        continuation.yield()
        personalContinuation.yield()
    }

    public func setAccess(_ access: PlaylistAccess, playlistID: String, now: Date = .now) throws {
        try connection.run("""
            INSERT INTO playlist_access(playlist_id, can_edit, can_delete, checked_at) VALUES(?, ?, ?, ?)
            ON CONFLICT(playlist_id) DO UPDATE SET can_edit = excluded.can_edit, can_delete = excluded.can_delete,
                checked_at = excluded.checked_at
            """, [.text(playlistID), .int(access.canEdit ? 1 : 0), .int(access.canDelete ? 1 : 0), .double(now.timeIntervalSince1970)])
        personalContinuation.yield()
    }

    @discardableResult
    private func insertPending(_ change: PendingChange.Change, itemID: String, at date: Date) throws -> Int {
        let kind: PendingChange.Kind = switch change {
        case .favorite: .favorite
        case .played: .played
        case .playlist: .playlist
        }
        try connection.run("INSERT INTO pending_change(kind, item_id, payload, created_at, state) VALUES(?, ?, ?, ?, 'pending')",
                           [.text(kind.rawValue), .text(itemID), .text(try PendingChange.payload(change)), .double(date.timeIntervalSince1970)])
        return connection.lastInsertRowID
    }

    /// Unconfirmed changes, oldest first (the flush's view; the reader may lag a commit).
    public func pendingChanges() throws -> [PendingChange] {
        try connection.query("SELECT \(PersonalSQL.pendingColumns) FROM pending_change ORDER BY rowid", row: PersonalSQL.pending)
            .compactMap { $0 }
    }

    public func pendingChange(_ id: Int) throws -> PendingChange? {
        try connection.query("SELECT \(PersonalSQL.pendingColumns) FROM pending_change WHERE rowid = ?", [.int(id)],
                             row: PersonalSQL.pending).first ?? nil
    }
}

// MARK: - Reads

extension LibraryReader {
    /// Listening events since `date`, oldest first.
    public func listenEvents(since date: Date) throws -> [ListenEvent] {
        try connection.query(PersonalSQL.listenEventsSince, [.double(date.timeIntervalSince1970)], row: PersonalSQL.listenEvent).compactMap { $0 }
    }

    /// Favorite song IDs as shown on this device (server list plus unconfirmed changes).
    public func favoriteTrackIDs() throws -> Set<String> {
        Set(try connection.query(PersonalSQL.effectiveFavorites) { $0.text(0) })
    }

    /// When each favorite was first seen here (unconfirmed new favorites: when made).
    public func favoriteDates() throws -> [String: Date] {
        var dates: [String: Date] = [:]
        for (id, at) in try connection.query("SELECT item_id, added_at FROM favorite", row: { ($0.text(0), $0.double(1)) }) {
            dates[id] = Date(timeIntervalSince1970: at)
        }
        for (id, at) in try connection.query(
            "SELECT item_id, max(created_at) FROM pending_change WHERE kind = 'favorite' AND payload = '1' GROUP BY item_id",
            row: { ($0.text(0), $0.double(1)) }
        ) {
            dates[id] = dates[id] ?? Date(timeIntervalSince1970: at)
        }
        return dates
    }

    public func pendingChanges(kind: PendingChange.Kind? = nil) throws -> [PendingChange] {
        if let kind {
            return try connection.query("SELECT \(PersonalSQL.pendingColumns) FROM pending_change WHERE kind = ? ORDER BY rowid",
                                        [.text(kind.rawValue)], row: PersonalSQL.pending).compactMap { $0 }
        }
        return try connection.query("SELECT \(PersonalSQL.pendingColumns) FROM pending_change ORDER BY rowid",
                                    row: PersonalSQL.pending).compactMap { $0 }
    }

    public func playlistAccess(_ id: String) throws -> PlaylistAccess? {
        try connection.query("SELECT can_edit, can_delete FROM playlist_access WHERE playlist_id = ?", [.text(id)]) {
            PlaylistAccess(canEdit: $0.int(0) != 0, canDelete: $0.int(1) != 0)
        }.first
    }

    public func playlist(id: String) throws -> Playlist? {
        try connection.query("SELECT id, name, track_count, image_tag FROM playlist WHERE id = ?", [.text(id)], row: Self.playlist).first
    }

    /// Every entry of a playlist in order, including songs missing from the local library
    /// (edits count copies over the whole playlist, as the server does).
    public func entryRecords(inPlaylist id: String) throws -> [PlaylistEntryRecord] {
        try connection.query("SELECT entry_id, track_id FROM playlist_entry WHERE playlist_id = ? ORDER BY position", [.text(id)]) {
            PlaylistEntryRecord(entryID: $0.text(0), trackID: $0.text(1))
        }
    }

    /// Songs by ID (those in the library and not removed).
    public func tracks(ids: [String]) throws -> [String: Track] {
        var result: [String: Track] = [:]
        for chunk in stride(from: 0, to: ids.count, by: 500).map({ Array(ids[$0..<min($0 + 500, ids.count)]) }) {
            let marks = Array(repeating: "?", count: chunk.count).joined(separator: ",")
            for track in try connection.query(
                "SELECT \(Self.trackColumns) FROM track WHERE id IN (\(marks)) AND removed_at IS NULL", chunk.map(SQLiteValue.text), row: Self.track
            ) {
                result[track.id] = track
            }
        }
        return result
    }

    /// Albums by ID, in the order given (missing ones left out).
    public func albums(ids: [String]) throws -> [Album] {
        var byID: [String: Album] = [:]
        for chunk in stride(from: 0, to: ids.count, by: 500).map({ Array(ids[$0..<min($0 + 500, ids.count)]) }) {
            let marks = Array(repeating: "?", count: chunk.count).joined(separator: ",")
            for album in try connection.query(
                "SELECT \(Self.albumColumns) FROM album WHERE id IN (\(marks))", chunk.map(SQLiteValue.text), row: Self.album
            ) {
                byID[album.id] = album
            }
        }
        return ids.compactMap { byID[$0] }
    }

    /// The songs of several albums in one read, each album's in the order of `songs(inAlbum:)`
    /// (removed songs left out). An album without songs has no entry.
    public func songs(inAlbums ids: [String]) throws -> [String: [Track]] {
        var result: [String: [Track]] = [:]
        for chunk in stride(from: 0, to: ids.count, by: 500).map({ Array(ids[$0..<min($0 + 500, ids.count)]) }) {
            let marks = Array(repeating: "?", count: chunk.count).joined(separator: ",")
            for track in try connection.query("""
                SELECT \(Self.trackColumns) FROM track WHERE album_id IN (\(marks)) AND removed_at IS NULL
                ORDER BY album_id, coalesce(disc_number, 1), track_number IS NULL, track_number, sort_name COLLATE NOCASE
                """, chunk.map(SQLiteValue.text), row: Self.track) {
                if let album = track.albumID { result[album, default: []].append(track) }
            }
        }
        return result
    }

    /// For the songs in the listening history: album and first album artist.
    public func listenedSongFacts() throws -> [String: SongFacts] {
        var result: [String: SongFacts] = [:]
        for facts in try connection.query("""
            SELECT t.id, t.album_id, (SELECT artist_id FROM album_artist WHERE album_id = t.album_id ORDER BY position LIMIT 1)
            FROM track t WHERE t.removed_at IS NULL AND t.id IN (SELECT DISTINCT track_id FROM listen_event)
            """, row: { SongFacts(trackID: $0.text(0), albumID: $0.optionalText(1), artistID: $0.optionalText(2)) }) {
            result[facts.trackID] = facts
        }
        return result
    }

    /// Every album with its first album artist and genres, for recommendations.
    public func albumFacts() throws -> [AlbumFacts] {
        var genres: [String: [String]] = [:]
        for (album, genre) in try connection.query("SELECT album_id, genre_id FROM album_genre", row: { ($0.text(0), $0.text(1)) }) {
            genres[album, default: []].append(genre)
        }
        return try connection.query("""
            SELECT a.id, (SELECT artist_id FROM album_artist WHERE album_id = a.id ORDER BY position LIMIT 1), a.date_added
            FROM album a
            """) { row in
            AlbumFacts(albumID: row.text(0), artistID: row.optionalText(1), genreIDs: genres[row.text(0)] ?? [],
                       dateAdded: row.optionalDouble(2).map(Date.init(timeIntervalSince1970:)))
        }
    }

    /// The first album artist of an album, or else an artist with the song's artist name.
    public func artist(for track: Track) throws -> Artist? {
        if let albumID = track.albumID, let artist = try connection.query("""
            SELECT a.id, a.name, a.image_tag FROM artist a
            WHERE a.id = (SELECT artist_id FROM album_artist WHERE album_id = ? ORDER BY position LIMIT 1)
            """, [.text(albumID)], row: { Artist(id: $0.text(0), name: $0.text(1), imageTag: $0.optionalText(2)) }).first {
            return artist
        }
        return try connection.query("SELECT id, name, image_tag FROM artist WHERE name = ? COLLATE NOCASE LIMIT 1",
                                    [.text(track.artistName)]) { Artist(id: $0.text(0), name: $0.text(1), imageTag: $0.optionalText(2)) }.first
    }
}

/// What the insights need to know about a listened song.
public struct SongFacts: Equatable, Sendable {
    public let trackID: String
    public let albumID: String?
    public let artistID: String?

    public init(trackID: String, albumID: String?, artistID: String?) {
        self.trackID = trackID
        self.albumID = albumID
        self.artistID = artistID
    }
}

public struct AlbumFacts: Equatable, Sendable {
    public let albumID: String
    public let artistID: String?
    public let genreIDs: [String]
    public let dateAdded: Date?

    public init(albumID: String, artistID: String?, genreIDs: [String] = [], dateAdded: Date? = nil) {
        self.albumID = albumID
        self.artistID = artistID
        self.genreIDs = genreIDs
        self.dateAdded = dateAdded
    }
}
