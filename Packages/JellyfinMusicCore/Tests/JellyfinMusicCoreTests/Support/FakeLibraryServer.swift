import Foundation
import Synchronization
@testable import JellyfinMusicCore

/// An in-memory library server behind the `LibraryClient` boundary, for sync tests. Items
/// can be changed between syncs (or during one, through `beforePage`), pages can fail, and
/// every request is recorded.
final class FakeLibraryServer: LibraryClient {
    enum Endpoint: Hashable, Sendable {
        case artists, albums, tracks, playlists, genres, entries
    }

    struct Request: Equatable, Sendable {
        var endpoint: Endpoint
        var page: PageRequest
        var changedSince: Date?
    }

    struct State: Sendable {
        var artists: [ArtistRecord] = []
        var albums: [AlbumRecord] = []
        var tracks: [TrackRecord] = []
        var playlists: [PlaylistRecord] = []
        var genres: [GenreRecord] = []
        var entries: [String: [PlaylistEntryRecord]] = [:]
        /// When each album/track was last saved, for `changedSince`.
        var savedAt: [String: Date] = [:]
        var clock = Date(timeIntervalSince1970: 1_800_000_000)
        /// Endpoint fails with this error once it has served this many pages.
        var failures: [Endpoint: (afterPages: Int, error: any Error & Sendable)] = [:]
        /// Items reported as undecodable on every page of this endpoint.
        var skippedPerPage: [Endpoint: Int] = [:]
        var served: [Endpoint: Int] = [:]
        var requests: [Request] = []
    }

    let state = Mutex(State())
    /// Delay before every page, to let tests overlap syncs.
    let latency = Mutex<Duration>(.zero)
    /// Runs before each page is served (e.g. to simulate a change mid-sync).
    let beforePage = Mutex<(@Sendable (Request, inout State) -> Void)?>(nil)

    func update(_ body: (inout State) -> Void) {
        state.withLock { body(&$0) }
    }

    var requests: [Request] { state.withLock { $0.requests } }

    /// Advances the server clock and stamps the given items as saved now.
    func touch(_ ids: [String]) {
        state.withLock { state in
            state.clock += 60
            for id in ids { state.savedAt[id] = state.clock }
        }
    }

    // MARK: - LibraryClient

    func artists(_ page: PageRequest) async throws -> LibraryPage<ArtistRecord> {
        try await wait()
        return try serve(.artists, page, nil) { $0.artists }
    }

    func albums(_ page: PageRequest, changedSince: Date?) async throws -> LibraryPage<AlbumRecord> {
        try await wait()
        return try serve(.albums, page, changedSince) { $0.albums }
    }

    func tracks(_ page: PageRequest, changedSince: Date?) async throws -> LibraryPage<TrackRecord> {
        try await wait()
        return try serve(.tracks, page, changedSince) { $0.tracks }
    }

    func playlists(_ page: PageRequest) async throws -> LibraryPage<PlaylistRecord> {
        try await wait()
        return try serve(.playlists, page, nil) { $0.playlists }
    }

    func genres(_ page: PageRequest) async throws -> LibraryPage<GenreRecord> {
        try await wait()
        return try serve(.genres, page, nil) { $0.genres }
    }

    func playlistEntries(playlistID: String, _ page: PageRequest) async throws -> LibraryPage<PlaylistEntryRecord> {
        try await wait()
        return try serve(.entries, page, nil) { $0.entries[playlistID] ?? [] }
    }

    private func wait() async throws {
        let delay = latency.withLock { $0 }
        if delay > .zero { try await Task.sleep(for: delay) }
    }

    private func serve<Record: Sendable & Identified>(
        _ endpoint: Endpoint, _ page: PageRequest, _ changedSince: Date?, items: (State) -> [Record]
    ) throws -> LibraryPage<Record> {
        return try serve(endpoint, page, changedSince, items: items, id: \.id)
    }

    private func serve(
        _ endpoint: Endpoint, _ page: PageRequest, _ changedSince: Date?, items: (State) -> [PlaylistEntryRecord]
    ) throws -> LibraryPage<PlaylistEntryRecord> {
        return try serve(endpoint, page, changedSince, items: items, id: \.entryID)
    }

    private func serve<Record: Sendable>(
        _ endpoint: Endpoint, _ page: PageRequest, _ changedSince: Date?, items: (State) -> [Record], id: KeyPath<Record, String>
    ) throws -> LibraryPage<Record> {
        let request = Request(endpoint: endpoint, page: page, changedSince: changedSince)
        let hook = beforePage.withLock { $0 }
        return try state.withLock { state in
            hook?(request, &state)
            state.requests.append(request)
            if let failure = state.failures[endpoint], state.served[endpoint, default: 0] >= failure.afterPages {
                throw failure.error
            }
            state.served[endpoint, default: 0] += 1
            var all = items(state)
            if let changedSince {
                all = all.filter { (state.savedAt[$0[keyPath: id]] ?? .distantPast) >= changedSince }
            }
            let start = min(page.startIndex, all.count)
            let end = min(start + page.limit, all.count)
            let skipped = min(state.skippedPerPage[endpoint] ?? 0, end - start)
            return LibraryPage(
                items: Array(all[start..<end].dropLast(skipped)), totalCount: all.count,
                skippedCount: skipped, serverDate: state.clock
            )
        }
    }
}

extension FakeLibraryServer {
    /// A small consistent library: `artists` artists, two albums each with `tracksPerAlbum`
    /// songs, one genre per album artist, and one playlist of the first three songs.
    static func library(artists: Int = 3, tracksPerAlbum: Int = 4) -> FakeLibraryServer {
        let server = FakeLibraryServer()
        server.update { state in
            for a in 0..<artists {
                let artistID = hex("ar", a)
                let genreID = hex("ge", a)
                state.artists.append(ArtistRecord(id: artistID, name: "Artist \(a)"))
                state.genres.append(GenreRecord(id: genreID, name: "Genre \(a)"))
                for b in 0..<2 {
                    let albumID = hex("al", a * 10 + b)
                    state.albums.append(AlbumRecord(
                        id: albumID, title: "Album \(a)-\(b)", artistName: "Artist \(a)", artistIDs: [artistID],
                        genreIDs: [genreID], year: 2000 + b, trackCount: tracksPerAlbum,
                        dateAdded: Date(timeIntervalSince1970: Double(1_700_000_000 + a * 100 + b))
                    ))
                    for t in 0..<tracksPerAlbum {
                        state.tracks.append(TrackRecord(
                            id: hex("tr", (a * 10 + b) * 100 + t), title: "Song \(a)-\(b)-\(t)", artistName: "Artist \(a)",
                            albumID: albumID, albumTitle: "Album \(a)-\(b)", trackNumber: t + 1, discNumber: 1, duration: 180
                        ))
                    }
                }
            }
            let playlistID = hex("pl", 0)
            state.playlists.append(PlaylistRecord(id: playlistID, name: "Mix", trackCount: 3))
            state.entries[playlistID] = state.tracks.prefix(3).enumerated().map {
                PlaylistEntryRecord(entryID: hex("en", $0.offset), trackID: $0.element.id)
            }
        }
        return server
    }

    /// 32 hex characters, like a Jellyfin ID.
    static func hex(_ prefix: String, _ index: Int) -> String {
        let tag = prefix.unicodeScalars.map { String(format: "%02x", $0.value) }.joined()
        return tag + String(format: "%028x", index)
    }
}

/// A temporary directory per test, removed afterwards.
struct TemporaryDirectory: ~Copyable {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory.appending(path: "JellyfinMusicCoreTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: url)
    }

    var location: LibraryLocation { LibraryLocation(baseDirectory: url.appending(path: "Library")) }
}

/// Records with a server item ID, for the generic page fakes above.
protocol Identified {
    var id: String { get }
}

extension ArtistRecord: Identified {}
extension AlbumRecord: Identified {}
extension TrackRecord: Identified {}
extension PlaylistRecord: Identified {}
extension GenreRecord: Identified {}
