import Foundation

/// Domain models used by the UI. They are independent of the Jellyfin wire format,
/// so the API adapter (SDK or hand-written) can change without touching views.
/// The library store returns them; the sync engine writes `…Record` types.

public struct Artist: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let imageTag: String?

    public init(id: String, name: String, imageTag: String? = nil) {
        self.id = id
        self.name = name
        self.imageTag = imageTag
    }
}

public struct Album: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let artistName: String
    /// The first album artist, when the server linked one.
    public let artistID: String?
    public let year: Int?
    public let trackCount: Int?
    public let dateAdded: Date?
    public let imageTag: String?

    public init(
        id: String, title: String, artistName: String, artistID: String? = nil, year: Int?, trackCount: Int?,
        dateAdded: Date?, imageTag: String? = nil
    ) {
        self.id = id
        self.title = title
        self.artistName = artistName
        self.artistID = artistID
        self.year = year
        self.trackCount = trackCount
        self.dateAdded = dateAdded
        self.imageTag = imageTag
    }
}

/// Codable because the playback queue persists the songs it holds.
public struct Track: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let title: String
    public let artistName: String
    public let albumID: String?
    public let albumTitle: String?
    public let trackNumber: Int?
    public let discNumber: Int?
    /// `nil` when the server did not report a runtime.
    public let duration: Duration?
    public let imageTag: String?
    /// Lowercased file container (e.g. `flac`), nil if the server didn't say.
    public let container: String?
    /// Server loudness analysis in dB, nil when the server has none.
    public let normalizationGain: Double?
    public let albumNormalizationGain: Double?

    public init(
        id: String,
        title: String,
        artistName: String,
        albumID: String?,
        albumTitle: String?,
        trackNumber: Int?,
        discNumber: Int?,
        duration: Duration?,
        imageTag: String? = nil,
        container: String? = nil,
        normalizationGain: Double? = nil,
        albumNormalizationGain: Double? = nil
    ) {
        self.id = id
        self.title = title
        self.artistName = artistName
        self.albumID = albumID
        self.albumTitle = albumTitle
        self.trackNumber = trackNumber
        self.discNumber = discNumber
        self.duration = duration
        self.imageTag = imageTag
        self.container = container
        self.normalizationGain = normalizationGain
        self.albumNormalizationGain = albumNormalizationGain
    }
}

public struct Playlist: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let trackCount: Int?
    public let imageTag: String?

    public init(id: String, name: String, trackCount: Int?, imageTag: String? = nil) {
        self.id = id
        self.name = name
        self.trackCount = trackCount
        self.imageTag = imageTag
    }
}

public struct Genre: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    /// Number of albums in this genre in the local library.
    public let albumCount: Int

    public init(id: String, name: String, albumCount: Int) {
        self.id = id
        self.name = name
        self.albumCount = albumCount
    }
}

/// One song in a playlist. `id` is the playlist entry, so a song can appear twice.
public struct PlaylistEntry: Identifiable, Hashable, Sendable {
    public let id: String
    public let track: Track

    public init(id: String, track: Track) {
        self.id = id
        self.track = track
    }
}
