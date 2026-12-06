import Foundation

/// Serves a fictional sample library from bundled JSON fixtures shaped like real
/// Jellyfin responses, so the decoding, mapping, paging and sync paths are exercised too.
/// Used by SwiftUI previews and UI tests (`-FinMusicMockLibrary`).
public struct MockLibraryClient: LibraryClient {
    public enum Behavior: Sendable, Equatable {
        case sampleLibrary
        case empty
        case failure(LibraryClientError)
    }

    public let behavior: Behavior
    public let latency: Duration

    public init(behavior: Behavior = .sampleLibrary, latency: Duration = .zero) {
        self.behavior = behavior
        self.latency = latency
    }

    public func artists(_ page: PageRequest) async throws -> LibraryPage<ArtistRecord> {
        try await serve("MockArtists", page) { $0.artistRecord }
    }

    public func albums(_ page: PageRequest, changedSince: Date?) async throws -> LibraryPage<AlbumRecord> {
        try await serve("MockAlbums", page) { $0.albumRecord }
    }

    public func tracks(_ page: PageRequest, changedSince: Date?) async throws -> LibraryPage<TrackRecord> {
        try await serve("MockTracks", page) { $0.trackRecord }
    }

    public func playlists(_ page: PageRequest) async throws -> LibraryPage<PlaylistRecord> {
        try await serve("MockPlaylists", page) { $0.playlistRecord }
    }

    public func genres(_ page: PageRequest) async throws -> LibraryPage<GenreRecord> {
        try await serve("MockGenres", page) { $0.genreRecord }
    }

    public func playlistEntries(playlistID: String, _ page: PageRequest) async throws -> LibraryPage<PlaylistEntryRecord> {
        try await prepare()
        guard behavior == .sampleLibrary else { return LibraryPage(items: [], totalCount: 0) }
        let all = try Self.fixture("MockPlaylistEntries", as: [String: ItemsResponseDTO].self)[playlistID]?.items ?? []
        return Self.slice(all.compactMap(\.playlistEntryRecord), page)
    }

    private func serve<Record: Sendable>(
        _ fixture: String, _ page: PageRequest, map: (BaseItemDTO) -> Record
    ) async throws -> LibraryPage<Record> {
        try await prepare()
        guard behavior == .sampleLibrary else { return LibraryPage(items: [], totalCount: 0) }
        return Self.slice(try Self.fixture(fixture, as: ItemsResponseDTO.self).items.map(map), page)
    }

    private func prepare() async throws {
        if latency > .zero {
            try await Task.sleep(for: latency)
        }
        if case .failure(let error) = behavior {
            throw error
        }
    }

    /// Listens for the sample library's first songs, as if each had just been played through
    /// three times: enough for Smart Cache to keep them. For the `-FinMusicSampleListens` launch option,
    /// so UI tests have cached songs without playing anything.
    public static func sampleListens(songs: Int = 3, now: Date = Date()) throws -> [ListenEvent] {
        try fixture("MockTracks", as: ItemsResponseDTO.self).items.prefix(songs).map(\.trackRecord).flatMap { track in
            [180.0, 120.0, 60.0].map {
                ListenEvent(trackID: track.id, kind: .meaningful, date: now.addingTimeInterval(-$0), heardAll: true)
            }
        }
    }

    private static func slice<Record>(_ all: [Record], _ page: PageRequest) -> LibraryPage<Record> {
        let start = min(max(page.startIndex, 0), all.count)
        let end = min(start + max(page.limit, 0), all.count)
        return LibraryPage(items: Array(all[start..<end]), totalCount: all.count)
    }

    private static func fixture<T: Decodable>(_ name: String, as type: T.Type) throws -> T {
        guard let url = Bundle.module.url(forResource: name, withExtension: "json") else {
            throw LibraryClientError.invalidResponse
        }
        return try JellyfinDecoding.makeDecoder().decode(T.self, from: Data(contentsOf: url))
    }
}
