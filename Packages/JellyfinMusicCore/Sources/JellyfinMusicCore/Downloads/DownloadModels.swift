import Foundation

/// Where a downloaded file lives and who owns it.
public enum DownloadPartition: String, Sendable, Codable, CaseIterable {
    /// Manual downloads: the user's, never evicted automatically.
    case pinned
    /// Smart Cache: automatic, evictable within its size limit.
    case cache

    /// Root folder name under `<Application Support>/JellyfinMusic`.
    public var directoryName: String {
        switch self {
        case .pinned: "Pinned"
        case .cache: "SmartCache"
        }
    }
}

/// Audio quality for streaming and downloads.
///
/// Verified on Jellyfin 12.1.0 (2026-10-22, `LiveDownloadProbeTests`): a transcode fetched
/// completely as `stream.m4a?audioCodec=aac&audioBitRate=…` is a single MP4 file that
/// AVFoundation opens offline with the exact duration and seeks in. Streaming transcodes
/// stay ADTS (`stream.aac`), because progressive MP4 can't be streamed (−11850).
public enum AudioQuality: String, Sendable, Codable, CaseIterable, Identifiable {
    /// The original file when it is asked for as it is (`DirectPlayPolicy`), else AAC 256 kbps.
    case original
    case aac256
    case aac128

    public var id: String { rawValue }

    /// The AAC bit rate when this quality always transcodes, nil for `original`.
    public var transcodeBitRate: Int? {
        switch self {
        case .original: nil
        case .aac256: 256_000
        case .aac128: 128_000
        }
    }

    /// The bit rate used when an original can't be played directly.
    public static let fallbackBitRate = 256_000

    /// The AAC rate in kbps a song in this quality is converted at: its own for the AAC
    /// qualities, the fallback's for `original`.
    public var transcodeKilobitsPerSecond: Int { Self.kilobitsPerSecond(transcodeBitRate) }

    /// A transcode's bit rate in kbps; the fallback rate when none is known.
    public static func kilobitsPerSecond(_ bitRate: Int?) -> Int {
        (bitRate ?? fallbackBitRate) / 1_000
    }

    public var title: String {
        switch self {
        case .original: "Original (lossless when available)"
        case .aac256: "High (AAC 256 kbps)"
        case .aac128: "Data Saver (AAC 128 kbps)"
        }
    }
}

/// What the user asked to keep offline. A song is pinned while any collection holds it.
public enum DownloadCollectionKind: String, Sendable, Codable, CaseIterable {
    case album, playlist, song
}

public struct DownloadCollection: Hashable, Sendable {
    public let kind: DownloadCollectionKind
    public let itemID: String

    public init(kind: DownloadCollectionKind, itemID: String) {
        self.kind = kind
        self.itemID = itemID
    }
}

/// What the user chose to remove from this device in one step: downloads (albums,
/// playlists, songs downloaded on their own) and songs in Smart Cache.
public struct DownloadRemoval: Equatable, Sendable {
    public var collections: Set<DownloadCollection>
    /// Smart Cache songs, by song ID.
    public var cachedSongs: Set<String>

    public init(collections: Set<DownloadCollection> = [], cachedSongs: Set<String> = []) {
        self.collections = collections
        self.cachedSongs = cachedSongs
    }

    public var isEmpty: Bool { collections.isEmpty && cachedSongs.isEmpty }
    /// How many items are chosen (an album counts once).
    public var count: Int { collections.count + cachedSongs.count }

    /// One row of the Downloads screen that can be chosen for removal.
    public enum Item: Hashable, Sendable {
        case collection(DownloadCollection)
        case cachedSong(String)
    }

    public init(_ items: some Sequence<Item>) {
        self.init()
        for item in items {
            switch item {
            case .collection(let collection): collections.insert(collection)
            case .cachedSong(let id): cachedSongs.insert(id)
            }
        }
    }

    /// What a removal consists of, for its wording.
    public enum Kind: Sendable {
        case downloads
        case cachedSongs
        case mixed
    }

    /// Nil when nothing is chosen.
    public var kind: Kind? {
        switch (collections.isEmpty, cachedSongs.isEmpty) {
        case (true, true): nil
        case (false, true): .downloads
        case (true, false): .cachedSongs
        case (false, false): .mixed
        }
    }
}

/// What a removal would delete: the files that really go. A song that something not chosen
/// still pins keeps its file and isn't counted. Artwork isn't counted.
public struct RemovalEstimate: Equatable, Sendable {
    public let songs: Int
    public let bytes: Int64

    public init(songs: Int, bytes: Int64) {
        self.songs = songs
        self.bytes = bytes
    }
}

/// Why a download failed, in words the UI can show.
public enum DownloadFailure: String, Error, Sendable, Codable, Equatable {
    case network
    case server
    case notFound
    case sessionExpired
    /// The server sent an HLS playlist instead of one file.
    case hlsResponse
    /// The file isn't playable audio, or its length doesn't match the song.
    case verification
    case redirected
    case storage
    /// The song is no longer in the library.
    case unavailable
    case other

    /// Retried automatically (with backoff) before the job counts as failed.
    public var isTransient: Bool {
        switch self {
        case .network, .server, .storage, .other: true
        case .notFound, .sessionExpired, .hlsResponse, .verification, .redirected, .unavailable: false
        }
    }

    public var message: String {
        switch self {
        case .network: "Network error"
        case .server: "Server error"
        case .notFound: "Not on the server anymore"
        case .sessionExpired: "Sign in again to download"
        case .hlsResponse: "The server sent a stream instead of a file"
        case .verification: "The downloaded file didn't play correctly"
        case .redirected: "The server redirected the download"
        case .storage: "Not enough storage"
        case .unavailable: "Song not in the library"
        case .other: "Download failed"
        }
    }
}

/// A transfer still to do, or one that failed for good. Running transfers are `queued` in
/// the database: a relaunch simply starts them again.
struct DownloadJob: Hashable, Sendable {
    enum State: String, Sendable, Codable {
        case queued, failed
    }

    let trackID: String
    let partition: DownloadPartition
    var state: State
    var quality: AudioQuality
    var attempts: Int
    var failure: DownloadFailure?
    let requestedAt: Date

    init(
        trackID: String, partition: DownloadPartition, state: State = .queued, quality: AudioQuality,
        attempts: Int = 0, failure: DownloadFailure? = nil, requestedAt: Date
    ) {
        self.trackID = trackID
        self.partition = partition
        self.state = state
        self.quality = quality
        self.attempts = attempts
        self.failure = failure
        self.requestedAt = requestedAt
    }
}

/// A committed file. `relativePath` is relative to `DownloadLocation.baseDirectory`.
struct DownloadedFile: Hashable, Sendable {
    let trackID: String
    let partition: DownloadPartition
    let relativePath: String
    let byteCount: Int64
    let quality: AudioQuality
    let duration: Double?
    let completedAt: Date
    let lastPlayedAt: Date?

    init(
        trackID: String, partition: DownloadPartition, relativePath: String, byteCount: Int64, quality: AudioQuality,
        duration: Double?, completedAt: Date, lastPlayedAt: Date? = nil
    ) {
        self.trackID = trackID
        self.partition = partition
        self.relativePath = relativePath
        self.byteCount = byteCount
        self.quality = quality
        self.duration = duration
        self.completedAt = completedAt
        self.lastPlayedAt = lastPlayedAt
    }
}

/// Bytes on disk, kept apart per kind (audio pinned / audio cache / artwork).
public struct StorageUsage: Equatable, Sendable {
    public var pinnedAudio: Int64 = 0
    public var cachedAudio: Int64 = 0
    /// Artwork stored with pinned downloads.
    public var pinnedArtwork: Int64 = 0
    public var pinnedSongs = 0
    public var cachedSongs = 0

    public init() {}
}

/// A song's local listening history entry, used by Smart Cache scoring.
public struct ListenEvent: Equatable, Sendable {
    public enum Kind: String, Sendable, Codable {
        /// Played long enough to count (see `ListenTracker`).
        case meaningful
        /// Skipped early by the user.
        case skip
    }

    public let trackID: String
    public let kind: Kind
    public let date: Date
    /// The song played through to its end and nearly all of it was heard (`ListenTracker`).
    /// Smart Cache counts only these listens; everything else counts every meaningful one.
    public let heardAll: Bool

    public init(trackID: String, kind: Kind, date: Date, heardAll: Bool = false) {
        self.trackID = trackID
        self.kind = kind
        self.date = date
        self.heardAll = heardAll
    }
}

/// Download, Smart Cache and quality settings. One set per device (the requirements give each
/// iPhone user one set of preferences); the downloaded data itself is per server + account.
public struct DownloadSettings: Codable, Equatable, Sendable {
    public static let gigabyte: Int64 = 1_000_000_000
    public static let megabyte: Int64 = 1_000_000
    public static let smartCacheLimits: [Int64] = [1, 2, 5, 10, 20].map { $0 * gigabyte }
    public static let artworkCacheLimits: [Int64] = [250, 500, 1_000].map { $0 * megabyte }

    public var smartCacheEnabled = true
    public var smartCacheLimit: Int64 = 2 * gigabyte
    /// Automatic (Smart Cache) downloads only on Wi-Fi (non-expensive, unconstrained networks).
    public var smartCacheWiFiOnly = true
    /// Manual downloads may use cellular data.
    public var downloadsUseCellular = true
    public var wifiStreamingQuality: AudioQuality = .original
    public var cellularStreamingQuality: AudioQuality = .aac128
    public var downloadQuality: AudioQuality = .original
    public var smartCacheQuality: AudioQuality = .aac256
    /// Budget of the artwork disk cache, stored with the download settings so it has one home.
    public var artworkCacheLimit: Int64 = 500 * megabyte

    public init() {}

    public func quality(for partition: DownloadPartition) -> AudioQuality {
        partition == .pinned ? downloadQuality : smartCacheQuality
    }

    public func streamingQuality(onExpensiveNetwork expensive: Bool) -> AudioQuality {
        expensive ? cellularStreamingQuality : wifiStreamingQuality
    }

    // Tolerant decoding: settings saved by an older version keep working when fields are added.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = DownloadSettings()
        smartCacheEnabled = try container.decodeIfPresent(Bool.self, forKey: .smartCacheEnabled) ?? defaults.smartCacheEnabled
        smartCacheLimit = try container.decodeIfPresent(Int64.self, forKey: .smartCacheLimit) ?? defaults.smartCacheLimit
        smartCacheWiFiOnly = try container.decodeIfPresent(Bool.self, forKey: .smartCacheWiFiOnly) ?? defaults.smartCacheWiFiOnly
        downloadsUseCellular = try container.decodeIfPresent(Bool.self, forKey: .downloadsUseCellular) ?? defaults.downloadsUseCellular
        wifiStreamingQuality = (try? container.decodeIfPresent(AudioQuality.self, forKey: .wifiStreamingQuality)) ?? defaults.wifiStreamingQuality
        cellularStreamingQuality = (try? container.decodeIfPresent(AudioQuality.self, forKey: .cellularStreamingQuality)) ?? defaults.cellularStreamingQuality
        downloadQuality = (try? container.decodeIfPresent(AudioQuality.self, forKey: .downloadQuality)) ?? defaults.downloadQuality
        smartCacheQuality = (try? container.decodeIfPresent(AudioQuality.self, forKey: .smartCacheQuality)) ?? defaults.smartCacheQuality
        artworkCacheLimit = try container.decodeIfPresent(Int64.self, forKey: .artworkCacheLimit) ?? defaults.artworkCacheLimit
    }
}

/// What the device's network allows right now.
public enum NetworkAccess: Equatable, Sendable {
    case offline
    /// Wi-Fi or Ethernet: neither expensive nor constrained.
    case unmetered
    /// Cellular, a personal hotspot, or Low Data Mode.
    case metered
}
