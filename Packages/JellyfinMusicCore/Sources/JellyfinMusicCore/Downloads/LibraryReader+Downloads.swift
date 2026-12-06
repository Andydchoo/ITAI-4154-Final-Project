import Foundation

/// One song of the Downloads tab, with its transfer state.
public struct DownloadItem: Identifiable, Hashable, Sendable {
    public enum Status: Hashable, Sendable {
        case queued
        case failed(DownloadFailure)
        case downloaded
    }

    public var id: String { "\(partition.rawValue)/\(track.id)" }
    public let track: Track
    public let partition: DownloadPartition
    public let status: Status
    public let byteCount: Int64?
    public let quality: AudioQuality

    public init(track: Track, partition: DownloadPartition, status: Status, byteCount: Int64?, quality: AudioQuality) {
        self.track = track
        self.partition = partition
        self.status = status
        self.byteCount = byteCount
        self.quality = quality
    }
}

/// Everything the Downloads tab shows, read in one go.
public struct DownloadsSnapshot: Equatable, Sendable {
    public var albums: [Album] = []
    public var playlists: [Playlist] = []
    /// Pinned songs with a committed file, by title.
    public var songs: [Track] = []
    /// Smart Cache songs (not pinned), most useful last played first.
    public var cached: [DownloadItem] = []
    /// Transfers to do or failed, in queue order.
    public var jobs: [DownloadItem] = []
    public var collections: Set<DownloadCollection> = []
    /// Song ID → relative path of its playable file (pinned preferred over cache).
    public var files: [String: String] = [:]
    /// Album (or song) ID → relative path of artwork stored with pinned downloads.
    public var artwork: [String: String] = [:]
    public var pinnedTrackIDs: Set<String> = []
    /// Per collection: songs pinned by it and how many of them have a file.
    public var progress: [DownloadCollection: CollectionProgress] = [:]
    public var usage = StorageUsage()

    /// Nothing downloaded, cached or waiting: the Downloads screen has nothing to list.
    public var isEmpty: Bool {
        albums.isEmpty && playlists.isEmpty && songs.isEmpty && cached.isEmpty && jobs.isEmpty
    }

    public init() {}

    /// Whether the song has a download of its own. A song that only came with a downloaded
    /// album or playlist hasn't: it goes when that album or playlist is removed.
    public func isDownloadedOnItsOwn(_ trackID: String) -> Bool {
        collections.contains(DownloadCollection(kind: .song, itemID: trackID))
    }

    /// The Songs list of the Downloads screen (the user's choice in Phase 29): only songs
    /// downloaded on their own, so every row there can be removed. A song that came with a
    /// downloaded album or playlist is found in that album or playlist.
    public var songsDownloadedOnTheirOwn: [Track] {
        songs.filter { isDownloadedOnItsOwn($0.id) }
    }

    /// The songs "Shuffle Downloaded" (Home) shuffles: every song with a file on this iPhone, the
    /// user's own downloads (title order) before the Smart Cache songs (most useful first),
    /// each once, at most `limit` (the playback coordinator's `shuffleLimit`). Empty when
    /// nothing is on the device. Songs whose row is gone from the library aren't in the
    /// snapshot, so they aren't here either.
    public func songsToShuffle(limit: Int) -> [Track] {
        var seen = Set<String>()
        var result: [Track] = []
        func add(_ track: Track) {
            if result.count < limit, files[track.id] != nil, seen.insert(track.id).inserted { result.append(track) }
        }
        songs.forEach(add)
        cached.forEach { add($0.track) }
        return result
    }

    /// Whether `songsToShuffle` has a song (the same rule, stopping at the first).
    public var hasSongsToShuffle: Bool {
        songs.contains { files[$0.id] != nil } || cached.contains { files[$0.track.id] != nil }
    }

    /// Everything that can be chosen for removal right now: the downloads and the Smart
    /// Cache songs.
    public var removableItems: Set<DownloadRemoval.Item> {
        Set(collections.map(DownloadRemoval.Item.collection)).union(cached.map { .cachedSong($0.track.id) })
    }
}

public struct CollectionProgress: Hashable, Sendable {
    public let total: Int
    public let downloaded: Int
    public let failed: Int

    public init(total: Int, downloaded: Int, failed: Int) {
        self.total = total
        self.downloaded = downloaded
        self.failed = failed
    }

    public var isComplete: Bool { total > 0 && downloaded == total }
}

extension LibraryReader {
    /// The Downloads tab's data. Songs the server removed but the user pinned are included.
    public func downloadsSnapshot() throws -> DownloadsSnapshot {
        var snapshot = DownloadsSnapshot()
        let collections = try connection.query("SELECT kind, item_id FROM download_collection") { row in
            DownloadCollectionKind(rawValue: row.text(0)).map { DownloadCollection(kind: $0, itemID: row.text(1)) }
        }.compactMap { $0 }
        snapshot.collections = Set(collections)

        snapshot.albums = try connection.query("""
            SELECT \(Self.albumColumns) FROM album JOIN download_collection c ON c.kind = 'album' AND c.item_id = album.id
            ORDER BY album.sort_name COLLATE NOCASE, album.id
            """, row: Self.album)
        snapshot.playlists = try connection.query("""
            SELECT p.id, p.name, p.track_count, p.image_tag FROM playlist p
            JOIN download_collection c ON c.kind = 'playlist' AND c.item_id = p.id
            ORDER BY p.sort_name COLLATE NOCASE, p.id
            """, row: Self.playlist)
        snapshot.songs = try connection.query("""
            SELECT \(Self.trackColumns(prefix: "t.")) FROM track t JOIN download_file f ON f.track_id = t.id AND f.partition = 'pinned'
            WHERE EXISTS (SELECT 1 FROM download_pin p WHERE p.track_id = t.id)
            ORDER BY t.sort_name COLLATE NOCASE, t.id
            """) { Self.track($0, from: 0) }
        snapshot.cached = try connection.query("""
            SELECT \(Self.trackColumns(prefix: "t.")), f.byte_count, f.quality FROM track t
            JOIN download_file f ON f.track_id = t.id AND f.partition = 'cache'
            ORDER BY coalesce(f.last_played_at, f.completed_at) DESC, t.id
            """) { row in
            DownloadItem(track: Self.track(row, from: 0), partition: .cache, status: .downloaded,
                         byteCount: Int64(row.int(12)), quality: AudioQuality(rawValue: row.text(13)) ?? .aac256)
        }
        snapshot.jobs = try connection.query("""
            SELECT \(Self.trackColumns(prefix: "t.")), j.partition, j.state, j.failure, j.quality FROM download_job j
            JOIN track t ON t.id = j.track_id
            ORDER BY j.state = 'failed', j.partition = 'cache', j.requested_at
            """) { row -> DownloadItem? in
            guard let partition = DownloadPartition(rawValue: row.text(12)) else { return nil }
            let status: DownloadItem.Status = row.text(13) == DownloadJob.State.failed.rawValue
                ? .failed(row.optionalText(14).flatMap(DownloadFailure.init(rawValue:)) ?? .other) : .queued
            return DownloadItem(track: Self.track(row, from: 0), partition: partition, status: status, byteCount: nil,
                                quality: AudioQuality(rawValue: row.text(15)) ?? .original)
        }.compactMap { $0 }

        for (track, partition, path) in try connection.query("SELECT track_id, partition, relative_path FROM download_file", row: {
            ($0.text(0), $0.text(1), $0.text(2))
        }) where snapshot.files[track] == nil || partition == DownloadPartition.pinned.rawValue {
            snapshot.files[track] = path
        }
        for (item, path) in try connection.query("SELECT item_id, relative_path FROM download_artwork", row: { ($0.text(0), $0.text(1)) }) {
            snapshot.artwork[item] = path
        }
        snapshot.pinnedTrackIDs = Set(try connection.query(DownloadSQL.pinnedTrackIDs) { $0.text(0) })

        for (kind, item, total, downloaded, failed) in try connection.query("""
            SELECT p.kind, p.item_id, count(*),
                sum(EXISTS (SELECT 1 FROM download_file f WHERE f.track_id = p.track_id AND f.partition = 'pinned')),
                sum(EXISTS (SELECT 1 FROM download_job j WHERE j.track_id = p.track_id AND j.partition = 'pinned' AND j.state = 'failed'))
            FROM download_pin p GROUP BY p.kind, p.item_id
            """, row: { ($0.text(0), $0.text(1), $0.int(2), $0.int(3), $0.int(4)) }) {
            guard let kind = DownloadCollectionKind(rawValue: kind) else { continue }
            snapshot.progress[DownloadCollection(kind: kind, itemID: item)] = CollectionProgress(total: total, downloaded: downloaded, failed: failed)
        }

        var usage = StorageUsage()
        for (partition, count, bytes) in try connection.query(
            "SELECT partition, count(*), coalesce(sum(byte_count), 0) FROM download_file GROUP BY partition",
            row: { ($0.text(0), $0.int(1), Int64($0.int(2))) }
        ) {
            switch DownloadPartition(rawValue: partition) {
            case .pinned: usage.pinnedAudio = bytes; usage.pinnedSongs = count
            case .cache: usage.cachedAudio = bytes; usage.cachedSongs = count
            case nil: break
            }
        }
        usage.pinnedArtwork = Int64(try connection.scalar("SELECT coalesce(sum(byte_count), 0) FROM download_artwork"))
        snapshot.usage = usage
        return snapshot
    }
}
