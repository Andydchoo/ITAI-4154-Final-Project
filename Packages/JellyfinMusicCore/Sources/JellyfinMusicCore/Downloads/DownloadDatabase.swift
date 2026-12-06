import Foundation

/// The download manager's own connection to the library database (schema v3 tables, v6's
/// `smart_cache_removal`, v7's `listen_event.heard_all`).
///
/// A second write connection next to `LibraryWriter`: SQLite serializes the two writers
/// (WAL, `BEGIN IMMEDIATE`, 5 s busy timeout), and the manager can do its bookkeeping
/// synchronously inside its actor, with no suspension point between a check and a write.
/// Each method is one transaction. Files are handled by the manager, in an order that
/// leaves at worst a pinned file without a row (adopted again by reconciliation) or a Smart
/// Cache file without a row (deleted by reconciliation), never a row that claims a pinned
/// file is gone while it isn't.
final class DownloadDatabase {
    let connection: SQLiteConnection

    /// Opens the library database of a store that is already open (and migrated).
    init(url: URL) throws {
        connection = try SQLiteConnection(url: url)
        let version = try connection.userVersion
        guard version >= 7 else { throw LibrarySchema.Error.olderVersion(version) }
    }

    // MARK: - Collections and pins

    /// Adds a collection and pins its songs. Songs without a pinned file or job are queued.
    /// Returns the newly queued song IDs.
    @discardableResult
    func addDownload(
        _ collection: DownloadCollection, trackIDs: [String], quality: AudioQuality, now: Date
    ) throws -> [String] {
        try connection.transaction {
            try connection.run("""
                INSERT INTO download_collection(kind, item_id, requested_at) VALUES(?, ?, ?)
                ON CONFLICT(kind, item_id) DO NOTHING
                """, [.text(collection.kind.rawValue), .text(collection.itemID), .double(now.timeIntervalSince1970)])
            return try pin(trackIDs, in: collection, quality: quality, now: now)
        }
    }

    /// Makes a collection's pins match `trackIDs` (e.g. a downloaded playlist changed on the
    /// server). Returns the newly queued songs and the songs that lost their last pin.
    func updatePins(
        of collection: DownloadCollection, trackIDs: [String], quality: AudioQuality, now: Date
    ) throws -> (queued: [String], unpinned: [String]) {
        try connection.transaction {
            let current = Set(try pins(of: collection))
            let wanted = Set(trackIDs)
            let removed = current.subtracting(wanted)
            for id in removed {
                try connection.run("DELETE FROM download_pin WHERE track_id = ? AND kind = ? AND item_id = ?",
                                   [.text(id), .text(collection.kind.rawValue), .text(collection.itemID)])
            }
            let queued = try pin(trackIDs.filter { !current.contains($0) }, in: collection, quality: quality, now: now)
            return (queued, try unpinLeftovers(Array(removed)))
        }
    }

    /// Removes what the user chose, in one transaction: the collections with their pins, and
    /// the chosen Smart Cache songs (remembered as removed at `date`). Returns the songs no
    /// longer pinned by anything (their pinned jobs are dropped, but their file rows stay
    /// until the manager deleted the files, `deleteFileRows`) and the cache files whose rows
    /// are gone (the manager deletes those files afterwards).
    func remove(_ removal: DownloadRemoval, at date: Date) throws -> (unpinned: [String], cached: [DownloadedFile]) {
        try connection.transaction {
            var tracks: [String] = []
            for collection in removal.collections.sorted(by: { ($0.kind.rawValue, $0.itemID) < ($1.kind.rawValue, $1.itemID) }) {
                tracks += try pins(of: collection)
                try connection.run("DELETE FROM download_pin WHERE kind = ? AND item_id = ?",
                                   [.text(collection.kind.rawValue), .text(collection.itemID)])
                try connection.run("DELETE FROM download_collection WHERE kind = ? AND item_id = ?",
                                   [.text(collection.kind.rawValue), .text(collection.itemID)])
            }
            let unpinned = try unpinLeftovers(tracks)
            return (unpinned, try removeCacheRows(Array(removal.cachedSongs), at: date))
        }
    }

    /// The files `removal` would delete, without changing anything: the pinned files of
    /// songs that only chosen collections pin, and the chosen songs' cache files.
    func estimate(_ removal: DownloadRemoval) throws -> RemovalEstimate {
        try connection.transaction {
            var tracks = Set<String>()
            for collection in removal.collections {
                tracks.formUnion(try pins(of: collection))
            }
            var songs = 0
            var bytes: Int64 = 0
            for id in tracks {
                let holders = try connection.query("SELECT kind, item_id FROM download_pin WHERE track_id = ?", [.text(id)]) { row in
                    DownloadCollectionKind(rawValue: row.text(0)).map { DownloadCollection(kind: $0, itemID: row.text(1)) }
                }
                // A holder this version doesn't know (nil) is something not chosen.
                guard holders.allSatisfy({ $0.map(removal.collections.contains) ?? false }),
                      let file = try file(id, .pinned) else { continue }
                songs += 1
                bytes += file.byteCount
            }
            for id in removal.cachedSongs {
                guard let file = try file(id, .cache) else { continue }
                songs += 1
                bytes += file.byteCount
            }
            return RemovalEstimate(songs: songs, bytes: bytes)
        }
    }

    private func pin(_ trackIDs: [String], in collection: DownloadCollection, quality: AudioQuality, now: Date) throws -> [String] {
        var queued: [String] = []
        for (offset, id) in trackIDs.enumerated() {
            try connection.run("INSERT OR IGNORE INTO download_pin(track_id, kind, item_id) VALUES(?, ?, ?)",
                               [.text(id), .text(collection.kind.rawValue), .text(collection.itemID)])
            try connection.run("INSERT OR IGNORE INTO retained_item(item_id) VALUES(?)", [.text(id)])
            // Downloading a song by hand ends its Smart Cache removal.
            try connection.run("DELETE FROM smart_cache_removal WHERE track_id = ?", [.text(id)])
            // Asking again for a song whose download failed retries it.
            try connection.run("""
                UPDATE download_job SET state = 'queued', attempts = 0, failure = NULL
                WHERE track_id = ? AND partition = 'pinned' AND state = 'failed'
                """, [.text(id)])
            let hasFile = try connection.scalar(
                "SELECT count(*) FROM download_file WHERE track_id = ? AND partition = 'pinned'", [.text(id)]) > 0
            let hasJob = try connection.scalar(
                "SELECT count(*) FROM download_job WHERE track_id = ? AND partition = 'pinned'", [.text(id)]) > 0
            guard !hasFile, !hasJob else { continue }
            // Keep the collection's order: later songs get later request times.
            try connection.run("""
                INSERT INTO download_job(track_id, partition, state, quality, attempts, requested_at)
                VALUES(?, 'pinned', 'queued', ?, 0, ?)
                """, [.text(id), .text(quality.rawValue), .double(now.timeIntervalSince1970 + Double(offset) / 1_000)])
            queued.append(id)
        }
        return queued
    }

    /// Of `trackIDs`, the ones without any pin left: drops their pinned jobs and releases
    /// them from `retained_item`.
    private func unpinLeftovers(_ trackIDs: [String]) throws -> [String] {
        var unpinned: [String] = []
        for id in Set(trackIDs).sorted() {
            guard try connection.scalar("SELECT count(*) FROM download_pin WHERE track_id = ?", [.text(id)]) == 0 else { continue }
            try connection.run("DELETE FROM download_job WHERE track_id = ? AND partition = 'pinned'", [.text(id)])
            try connection.run("DELETE FROM retained_item WHERE item_id = ?", [.text(id)])
            unpinned.append(id)
        }
        return unpinned
    }

    func collections() throws -> [(DownloadCollection, Date)] {
        try connection.query("SELECT kind, item_id, requested_at FROM download_collection ORDER BY requested_at") { row in
            guard let kind = DownloadCollectionKind(rawValue: row.text(0)) else { return nil }
            return (DownloadCollection(kind: kind, itemID: row.text(1)), Date(timeIntervalSince1970: row.double(2)))
        }.compactMap { $0 }
    }

    func pinnedTrackIDs() throws -> Set<String> {
        Set(try connection.query(DownloadSQL.pinnedTrackIDs) { $0.text(0) })
    }

    /// The songs a collection pins.
    func pins(of collection: DownloadCollection) throws -> [String] {
        try connection.query(DownloadSQL.collectionPins, [.text(collection.kind.rawValue), .text(collection.itemID)]) { $0.text(0) }
    }

    /// Of `trackIDs`, the songs the server removed (kept because they're retained).
    func removedTrackIDs(_ trackIDs: [String]) throws -> Set<String> {
        var result = Set<String>()
        for id in trackIDs where try connection.scalar(
            "SELECT count(*) FROM track WHERE id = ? AND removed_at IS NOT NULL", [.text(id)]) > 0 {
            result.insert(id)
        }
        return result
    }

    // MARK: - Jobs

    func jobs() throws -> [DownloadJob] {
        try connection.query("""
            SELECT track_id, partition, state, quality, attempts, failure, requested_at FROM download_job
            ORDER BY partition = 'cache', requested_at
            """, row: Self.job).compactMap { $0 }
    }

    func job(_ trackID: String, _ partition: DownloadPartition) throws -> DownloadJob? {
        try connection.query("""
            SELECT track_id, partition, state, quality, attempts, failure, requested_at FROM download_job
            WHERE track_id = ? AND partition = ?
            """, [.text(trackID), .text(partition.rawValue)], row: Self.job).compactMap { $0 }.first
    }

    func saveJob(_ job: DownloadJob) throws {
        try connection.run("""
            INSERT INTO download_job(track_id, partition, state, quality, attempts, failure, requested_at)
            VALUES(?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(track_id, partition) DO UPDATE SET state = excluded.state, quality = excluded.quality,
                attempts = excluded.attempts, failure = excluded.failure
            """, [.text(job.trackID), .text(job.partition.rawValue), .text(job.state.rawValue), .text(job.quality.rawValue),
                  .int(job.attempts), .optional(job.failure?.rawValue), .double(job.requestedAt.timeIntervalSince1970)])
    }

    func deleteJob(_ trackID: String, _ partition: DownloadPartition) throws {
        try connection.run("DELETE FROM download_job WHERE track_id = ? AND partition = ?",
                           [.text(trackID), .text(partition.rawValue)])
    }

    /// Queues Smart Cache downloads for songs that have no file or job yet.
    @discardableResult
    func enqueueCache(_ trackIDs: [String], quality: AudioQuality, now: Date) throws -> [String] {
        try connection.transaction {
            var queued: [String] = []
            for (offset, id) in trackIDs.enumerated() {
                try connection.run("""
                    INSERT INTO download_job(track_id, partition, state, quality, attempts, requested_at)
                    SELECT ?, 'cache', 'queued', ?, 0, ?
                    WHERE NOT EXISTS (SELECT 1 FROM download_file WHERE track_id = ?)
                      AND NOT EXISTS (SELECT 1 FROM download_job WHERE track_id = ?)
                    """, [.text(id), .text(quality.rawValue), .double(now.timeIntervalSince1970 + Double(offset) / 1_000),
                          .text(id), .text(id)])
                if connection.changes > 0 { queued.append(id) }
            }
            return queued
        }
    }

    /// Drops every queued or failed job of a partition (Smart Cache turned off). Files stay.
    func deleteJobs(_ partition: DownloadPartition) throws -> [String] {
        try connection.transaction {
            let ids = try connection.query("SELECT track_id FROM download_job WHERE partition = ?",
                                           [.text(partition.rawValue)]) { $0.text(0) }
            try connection.run("DELETE FROM download_job WHERE partition = ?", [.text(partition.rawValue)])
            return ids
        }
    }

    /// Puts failed jobs back in the queue with fresh attempts.
    func retryFailedJobs() throws -> Int {
        try connection.run("UPDATE download_job SET state = 'queued', attempts = 0, failure = NULL WHERE state = 'failed'")
        return connection.changes
    }

    // MARK: - Files

    func files() throws -> [DownloadedFile] {
        try connection.query("""
            SELECT track_id, partition, relative_path, byte_count, quality, duration, completed_at, last_played_at
            FROM download_file
            """, row: Self.file).compactMap { $0 }
    }

    func file(_ trackID: String, _ partition: DownloadPartition) throws -> DownloadedFile? {
        try connection.query("""
            SELECT track_id, partition, relative_path, byte_count, quality, duration, completed_at, last_played_at
            FROM download_file WHERE track_id = ? AND partition = ?
            """, [.text(trackID), .text(partition.rawValue)], row: Self.file).compactMap { $0 }.first
    }

    /// Records a committed file and drops its job. A pinned file supersedes a Smart Cache
    /// copy of the same song: that row is deleted here and returned, so the caller deletes
    /// the file (an orphan in SmartCache is safe: reconciliation removes it).
    @discardableResult
    func commitFile(_ file: DownloadedFile) throws -> DownloadedFile? {
        try connection.transaction {
            try connection.run("""
                INSERT OR REPLACE INTO download_file(track_id, partition, relative_path, byte_count, quality, duration,
                    completed_at, last_played_at)
                VALUES(?, ?, ?, ?, ?, ?, ?, ?)
                """, [.text(file.trackID), .text(file.partition.rawValue), .text(file.relativePath), .int(Int(file.byteCount)),
                      .text(file.quality.rawValue), .optional(file.duration), .double(file.completedAt.timeIntervalSince1970),
                      .optional(file.lastPlayedAt?.timeIntervalSince1970)])
            try connection.run("DELETE FROM download_job WHERE track_id = ? AND partition = ?",
                               [.text(file.trackID), .text(file.partition.rawValue)])
            guard file.partition == .pinned, let cached = try self.file(file.trackID, .cache) else { return nil }
            try connection.run("DELETE FROM download_file WHERE track_id = ? AND partition = 'cache'", [.text(file.trackID)])
            try connection.run("DELETE FROM download_job WHERE track_id = ? AND partition = 'cache'", [.text(file.trackID)])
            return cached
        }
    }

    func deleteFileRows(_ trackIDs: [String], partition: DownloadPartition) throws {
        try connection.transaction {
            for id in trackIDs {
                try connection.run("DELETE FROM download_file WHERE track_id = ? AND partition = ?",
                                   [.text(id), .text(partition.rawValue)])
            }
        }
    }

    /// Remembers when a downloaded song was last played (Smart Cache LRU).
    func touchFiles(_ trackID: String, at date: Date) throws {
        try connection.run("UPDATE download_file SET last_played_at = ? WHERE track_id = ?",
                           [.double(date.timeIntervalSince1970), .text(trackID)])
    }

    func trackExists(_ trackID: String) throws -> Bool {
        try connection.scalar("SELECT count(*) FROM track WHERE id = ?", [.text(trackID)]) > 0
    }

    /// Songs by ID, including ones the server removed but the user kept.
    func tracks(_ ids: [String]) throws -> [String: Track] {
        var result: [String: Track] = [:]
        for id in ids {
            if let track = try connection.query(
                "SELECT \(LibraryReader.trackColumns) FROM track WHERE id = ?", [.text(id)], row: LibraryReader.track
            ).first {
                result[id] = track
            }
        }
        return result
    }

    func trackIDs(inAlbum albumID: String) throws -> [String] {
        try connection.query("""
            SELECT id FROM track WHERE album_id = ? AND removed_at IS NULL
            ORDER BY coalesce(disc_number, 1), track_number IS NULL, track_number, sort_name COLLATE NOCASE
            """, [.text(albumID)]) { $0.text(0) }
    }

    func trackIDs(inPlaylist playlistID: String) throws -> [String] {
        var seen = Set<String>()
        return try connection.query("""
            SELECT e.track_id FROM playlist_entry e JOIN track t ON t.id = e.track_id
            WHERE e.playlist_id = ? AND t.removed_at IS NULL ORDER BY e.position
            """, [.text(playlistID)]) { $0.text(0) }.filter { seen.insert($0).inserted }
    }

    // MARK: - Artwork of pinned downloads

    func artworkRows() throws -> [(itemID: String, relativePath: String, bytes: Int64)] {
        try connection.query("SELECT item_id, relative_path, byte_count FROM download_artwork") {
            ($0.text(0), $0.text(1), Int64($0.int(2)))
        }
    }

    func setArtwork(itemID: String, relativePath: String, bytes: Int64) throws {
        try connection.run("INSERT OR REPLACE INTO download_artwork(item_id, relative_path, byte_count) VALUES(?, ?, ?)",
                           [.text(itemID), .text(relativePath), .int(Int(bytes))])
    }

    func deleteArtworkRows(_ itemIDs: [String]) throws {
        try connection.transaction {
            for id in itemIDs {
                try connection.run("DELETE FROM download_artwork WHERE item_id = ?", [.text(id)])
            }
        }
    }

    /// The artwork pinned songs need: album (or song) ID → image tag, for songs that have one.
    func artworkOfPinnedSongs() throws -> [String: String] {
        var result: [String: String] = [:]
        for (item, tag) in try connection.query("""
            SELECT DISTINCT coalesce(t.album_id, t.id), t.image_tag FROM download_pin p JOIN track t ON t.id = p.track_id
            WHERE t.image_tag IS NOT NULL
            """, row: { ($0.text(0), $0.text(1)) }) where result[item] == nil {
            result[item] = tag
        }
        return result
    }

    // MARK: - Listening history (written by `PersonalSync` through the library writer)

    func listenEvents(since date: Date) throws -> [ListenEvent] {
        try connection.query(PersonalSQL.listenEventsSince, [.double(date.timeIntervalSince1970)], row: PersonalSQL.listenEvent).compactMap { $0 }
    }

    /// Favorites as shown on this device, including changes not sent yet.
    func favoriteTrackIDs() throws -> Set<String> {
        Set(try connection.query(PersonalSQL.effectiveFavorites) { $0.text(0) })
    }

    // MARK: - Songs the user took out of Smart Cache

    /// Takes cached songs out of Smart Cache at the user's request: remembers when (their
    /// history up to now no longer counts) and drops their file rows. Songs without a cache
    /// file are left alone. Returns the removed files, for the manager to delete (rows
    /// first, then files: an orphan in SmartCache is safe).
    func removeFromSmartCache(_ trackIDs: [String], at date: Date) throws -> [DownloadedFile] {
        try connection.transaction { try removeCacheRows(trackIDs, at: date) }
    }

    /// Inside a transaction.
    private func removeCacheRows(_ trackIDs: [String], at date: Date) throws -> [DownloadedFile] {
        var removed: [DownloadedFile] = []
        for id in Set(trackIDs).sorted() {
            guard let cached = try file(id, .cache) else { continue }
            try markRemoved(id, at: date)
            try connection.run("DELETE FROM download_file WHERE track_id = ? AND partition = 'cache'", [.text(id)])
            removed.append(cached)
        }
        return removed
    }

    /// Empties Smart Cache at the user's request: every cache file row and every cache job.
    /// Each of those songs, and every other unpinned song with history since `historySince`,
    /// is remembered as removed now, so the cache fills again only from what is played
    /// afterwards. Returns the removed files and the songs whose jobs were dropped.
    func clearSmartCache(at date: Date, historySince: Date) throws -> (files: [DownloadedFile], jobs: [String]) {
        try connection.transaction {
            let cached = try files().filter { $0.partition == .cache }
            let queued = try connection.query("SELECT track_id FROM download_job WHERE partition = 'cache'") { $0.text(0) }
            let listened = try connection.query("""
                SELECT DISTINCT track_id FROM listen_event
                WHERE at >= ? AND track_id NOT IN (SELECT track_id FROM download_pin)
                """, [.double(historySince.timeIntervalSince1970)]) { $0.text(0) }
            for id in Set(cached.map(\.trackID) + queued + listened) {
                try markRemoved(id, at: date)
            }
            try connection.run("DELETE FROM download_file WHERE partition = 'cache'")
            try connection.run("DELETE FROM download_job WHERE partition = 'cache'")
            return (cached, queued)
        }
    }

    private func markRemoved(_ trackID: String, at date: Date) throws {
        try connection.run("INSERT OR REPLACE INTO smart_cache_removal(track_id, removed_at) VALUES(?, ?)",
                           [.text(trackID), .double(date.timeIntervalSince1970)])
    }

    /// When each removed song was taken out of Smart Cache.
    func smartCacheRemovals() throws -> [String: Date] {
        var result: [String: Date] = [:]
        for (id, at) in try connection.query("SELECT track_id, removed_at FROM smart_cache_removal", row: { ($0.text(0), $0.double(1)) }) {
            result[id] = Date(timeIntervalSince1970: at)
        }
        return result
    }

    /// Forgets removals older than the history Smart Cache reads: they change nothing any more.
    func forgetSmartCacheRemovals(before date: Date) throws {
        try connection.run("DELETE FROM smart_cache_removal WHERE removed_at < ?", [.double(date.timeIntervalSince1970)])
    }

    // MARK: - Row mapping

    static func job(_ row: SQLiteStatement) -> DownloadJob? {
        guard let partition = DownloadPartition(rawValue: row.text(1)), let state = DownloadJob.State(rawValue: row.text(2))
        else { return nil }
        return DownloadJob(
            trackID: row.text(0), partition: partition, state: state,
            quality: AudioQuality(rawValue: row.text(3)) ?? .original, attempts: row.int(4),
            failure: row.optionalText(5).flatMap(DownloadFailure.init(rawValue:)),
            requestedAt: Date(timeIntervalSince1970: row.double(6))
        )
    }

    static func file(_ row: SQLiteStatement) -> DownloadedFile? {
        guard let partition = DownloadPartition(rawValue: row.text(1)) else { return nil }
        return DownloadedFile(
            trackID: row.text(0), partition: partition, relativePath: row.text(2), byteCount: Int64(row.int(3)),
            quality: AudioQuality(rawValue: row.text(4)) ?? .original, duration: row.optionalDouble(5),
            completedAt: Date(timeIntervalSince1970: row.double(6)),
            lastPlayedAt: row.optionalDouble(7).map(Date.init(timeIntervalSince1970:))
        )
    }
}

/// SQL shared by the download database and the library reader (two connections, one schema).
enum DownloadSQL {
    static let pinnedTrackIDs = "SELECT DISTINCT track_id FROM download_pin"
    /// Parameters: the collection's kind and item ID.
    static let collectionPins = "SELECT track_id FROM download_pin WHERE kind = ? AND item_id = ?"
}
