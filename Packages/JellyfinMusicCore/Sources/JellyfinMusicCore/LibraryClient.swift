import Foundation

/// Read-only, paged access to one account's music library on one server.
///
/// This is the adapter boundary: the sync engine depends on this protocol and these record
/// types, never on Jellyfin wire types. `JellyfinLibraryClient` is the live implementation,
/// `MockLibraryClient` serves fixtures for previews and UI tests.
public protocol LibraryClient: Sendable {
    /// Album artists, the artists the library browses by.
    func artists(_ page: PageRequest) async throws -> LibraryPage<ArtistRecord>
    /// Albums, optionally only those saved on the server at or after `changedSince`.
    func albums(_ page: PageRequest, changedSince: Date?) async throws -> LibraryPage<AlbumRecord>
    /// Songs, optionally only those saved on the server at or after `changedSince`.
    func tracks(_ page: PageRequest, changedSince: Date?) async throws -> LibraryPage<TrackRecord>
    /// Audio playlists.
    func playlists(_ page: PageRequest) async throws -> LibraryPage<PlaylistRecord>
    func genres(_ page: PageRequest) async throws -> LibraryPage<GenreRecord>
    /// The songs of one playlist, in playlist order.
    func playlistEntries(playlistID: String, _ page: PageRequest) async throws -> LibraryPage<PlaylistEntryRecord>
}

public struct PageRequest: Sendable, Equatable {
    public var startIndex: Int
    public var limit: Int

    public init(startIndex: Int, limit: Int) {
        self.startIndex = startIndex
        self.limit = limit
    }
}

public struct LibraryPage<Item: Sendable>: Sendable {
    public var items: [Item]
    /// The server's total for the whole query (not just this page).
    public var totalCount: Int
    /// Items the server sent that couldn't be decoded and were skipped.
    public var skippedCount: Int
    /// The server's clock when it answered (HTTP `Date`), if known.
    public var serverDate: Date?

    public init(items: [Item], totalCount: Int, skippedCount: Int = 0, serverDate: Date? = nil) {
        self.items = items
        self.totalCount = totalCount
        self.skippedCount = skippedCount
        self.serverDate = serverDate
    }
}

public enum LibraryClientError: Error, Equatable, Sendable {
    case unavailable
    case invalidResponse
}

// MARK: - Records: what sync stores, independent of the wire format

public struct ArtistRecord: Sendable, Equatable {
    public var id: String
    public var name: String
    public var sortName: String
    public var imageTag: String?

    public init(id: String, name: String, sortName: String? = nil, imageTag: String? = nil) {
        self.id = id
        self.name = name
        self.sortName = sortName ?? name
        self.imageTag = imageTag
    }
}

public struct AlbumRecord: Sendable, Equatable {
    public var id: String
    public var title: String
    public var sortName: String
    public var artistName: String
    /// Album artist IDs in credit order.
    public var artistIDs: [String]
    public var genreIDs: [String]
    public var year: Int?
    public var trackCount: Int?
    public var dateAdded: Date?
    public var imageTag: String?

    public init(
        id: String, title: String, sortName: String? = nil, artistName: String, artistIDs: [String] = [],
        genreIDs: [String] = [], year: Int? = nil, trackCount: Int? = nil, dateAdded: Date? = nil, imageTag: String? = nil
    ) {
        self.id = id
        self.title = title
        self.sortName = sortName ?? title
        self.artistName = artistName
        self.artistIDs = artistIDs
        self.genreIDs = genreIDs
        self.year = year
        self.trackCount = trackCount
        self.dateAdded = dateAdded
        self.imageTag = imageTag
    }
}

public struct TrackRecord: Sendable, Equatable {
    public var id: String
    public var title: String
    public var sortName: String
    public var artistName: String
    public var albumID: String?
    public var albumTitle: String?
    public var trackNumber: Int?
    public var discNumber: Int?
    /// Seconds; nil when the server reported no runtime.
    public var duration: Double?
    public var year: Int?
    public var dateAdded: Date?
    /// The album's primary image tag (songs rarely have their own artwork).
    public var imageTag: String?
    /// Lowercased file container, e.g. `flac`; decides direct play vs transcoding.
    public var container: String?
    /// Server loudness analysis in dB (track and album), for volume normalization.
    public var normalizationGain: Double?
    public var albumNormalizationGain: Double?
    /// Search fields: the album's artist (may differ from the song's artists) and the
    /// composers (`People` of type Composer), joined with ", ".
    public var albumArtist: String?
    public var composer: String?

    public init(
        id: String, title: String, sortName: String? = nil, artistName: String, albumID: String? = nil,
        albumTitle: String? = nil, trackNumber: Int? = nil, discNumber: Int? = nil, duration: Double? = nil,
        year: Int? = nil, dateAdded: Date? = nil, imageTag: String? = nil, container: String? = nil,
        normalizationGain: Double? = nil, albumNormalizationGain: Double? = nil, albumArtist: String? = nil,
        composer: String? = nil
    ) {
        self.id = id
        self.title = title
        self.sortName = sortName ?? title
        self.artistName = artistName
        self.albumID = albumID
        self.albumTitle = albumTitle
        self.trackNumber = trackNumber
        self.discNumber = discNumber
        self.duration = duration
        self.year = year
        self.dateAdded = dateAdded
        self.imageTag = imageTag
        self.container = container
        self.normalizationGain = normalizationGain
        self.albumNormalizationGain = albumNormalizationGain
        self.albumArtist = albumArtist
        self.composer = composer
    }
}

public struct PlaylistRecord: Sendable, Equatable {
    public var id: String
    public var name: String
    public var sortName: String
    public var trackCount: Int?
    public var dateAdded: Date?
    public var imageTag: String?

    public init(id: String, name: String, sortName: String? = nil, trackCount: Int? = nil, dateAdded: Date? = nil, imageTag: String? = nil) {
        self.id = id
        self.name = name
        self.sortName = sortName ?? name
        self.trackCount = trackCount
        self.dateAdded = dateAdded
        self.imageTag = imageTag
    }
}

public struct GenreRecord: Sendable, Equatable {
    public var id: String
    public var name: String
    public var sortName: String

    public init(id: String, name: String, sortName: String? = nil) {
        self.id = id
        self.name = name
        self.sortName = sortName ?? name
    }
}

public struct PlaylistEntryRecord: Sendable, Equatable {
    /// Jellyfin's `PlaylistItemId`: identifies this occurrence (a song can appear twice).
    public var entryID: String
    public var trackID: String

    public init(entryID: String, trackID: String) {
        self.entryID = entryID
        self.trackID = trackID
    }
}
