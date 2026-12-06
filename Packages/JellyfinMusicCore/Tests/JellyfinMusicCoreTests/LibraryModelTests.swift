import Foundation
import Testing
@testable import JellyfinMusicCore

/// A `LibrarySource` whose scope, connectivity and server the test controls.
@MainActor
final class TestLibrarySource: LibrarySource {
    var libraryScope: LibraryScope?
    var isConnected: Bool
    var servers: [LibraryScope: FakeLibraryServer] = [:]
    var reconnectCount = 0
    var reconnectSucceeds = false

    init(scope: LibraryScope?, isConnected: Bool = true) {
        libraryScope = scope
        self.isConnected = isConnected
    }

    func libraryClient(for scope: LibraryScope) async throws -> any LibraryClient {
        guard isConnected, let server = servers[scope] else { throw ConnectionError.unreachable }
        return server
    }

    func reconnect() async {
        reconnectCount += 1
        if reconnectSucceeds { isConnected = true }
    }
}

@Suite("Library model")
@MainActor
struct LibraryModelTests {
    private let scopeA = LibraryScope(serverID: FakeLibraryServer.hex("sv", 1), userID: FakeLibraryServer.hex("us", 1))
    private let scopeB = LibraryScope(serverID: FakeLibraryServer.hex("sv", 2), userID: FakeLibraryServer.hex("us", 2))

    @Test func noSignedInAccountShowsNoLibrary() async throws {
        let directory = try TemporaryDirectory()
        let model = LibraryModel(source: TestLibrarySource(scope: nil), location: directory.location)
        await model.activate()
        #expect(model.presentation == .noLibrary)
        #expect(await model.songs(offset: 0, limit: 10).isEmpty)
    }

    @Test func activateSyncsWhenConnected() async throws {
        let directory = try TemporaryDirectory()
        let source = TestLibrarySource(scope: scopeA)
        source.servers[scopeA] = .library()
        let model = LibraryModel(source: source, location: directory.location)

        await model.activate()

        #expect(model.presentation == .content)
        #expect(model.syncStatus == .succeeded)
        #expect(model.counts.songs == 24)
        #expect(model.lastSync != nil)
        #expect(await model.songs(offset: 0, limit: 100).count == 24)
    }

    /// Offline launch: the saved library shows immediately and no request is made.
    @Test func savedLibraryBrowsesOffline() async throws {
        let directory = try TemporaryDirectory()
        let server = FakeLibraryServer.library()
        let online = TestLibrarySource(scope: scopeA)
        online.servers[scopeA] = server
        await LibraryModel(source: online, location: directory.location).activate()
        let requests = server.requests.count

        let offline = TestLibrarySource(scope: scopeA, isConnected: false)
        offline.servers[scopeA] = server
        let relaunched = LibraryModel(source: offline, location: directory.location)
        await relaunched.activate()

        #expect(relaunched.presentation == .content)
        #expect(relaunched.counts.songs == 24)
        #expect(await relaunched.albums(offset: 0, limit: 50).count == 6)
        #expect(await relaunched.search("Song 1-0").songs.isEmpty == false)
        #expect(server.requests.count == requests)
    }

    /// Phase 38: autoplay reads the open library of the account it was asked for, never another's.
    @Test func theReaderIsOnlyHandedOutForTheOpenScope() async throws {
        let directory = try TemporaryDirectory()
        let source = TestLibrarySource(scope: scopeA, isConnected: false)
        let model = LibraryModel(source: source, location: directory.location)
        #expect(model.reader(for: scopeA) == nil, "nothing is open yet")
        await model.activate()
        #expect(model.reader(for: scopeA) != nil)
        #expect(model.reader(for: scopeB) == nil)
        source.libraryScope = scopeB
        await model.activate()
        #expect(model.reader(for: scopeA) == nil, "the account changed: the old library is closed")
        #expect(model.reader(for: scopeB) != nil)
    }

    /// Phase 20: the launch activation and the one when the connection appears can overlap
    /// while the file opens. The second waits for the first: two opens of the same file at
    /// once, while it is created or migrated, made one fail ("disk I/O error"), and a failed
    /// open deletes and rebuilds the database.
    @Test func overlappingActivationsOpenTheFileOnce() async throws {
        for _ in 0..<20 {
            let directory = try TemporaryDirectory()
            let model = LibraryModel(source: TestLibrarySource(scope: scopeA, isConnected: false), location: directory.location)
            let first = Task { await model.activate() }
            await Task.yield()
            await model.activate()
            #expect(model.state == .ready, "\(model.state)")
            await first.value
            #expect(model.state == .ready, "\(model.state)")
        }
    }

    /// A quick switch A → B → A while A's first open is still running. The switch to B discards
    /// that open, but it may still be creating or migrating A's file when A is opened again:
    /// the second open of A must not overlap it (one of two overlapping opens failed with
    /// "disk I/O error", which left the library unavailable).
    @Test func aQuickSwitchAwayAndBackOpensTheLibraryWhileItsFirstOpenStillRuns() async throws {
        for _ in 0..<20 {
            let directory = try TemporaryDirectory()
            let source = TestLibrarySource(scope: scopeA, isConnected: false)
            let model = LibraryModel(source: source, location: directory.location)
            let first = Task { await model.activate() }
            await Task.yield()
            source.libraryScope = scopeB
            let second = Task { await model.activate() }
            await Task.yield()
            source.libraryScope = scopeA
            await model.activate()
            #expect(model.state == .ready, "\(model.state)")
            #expect(model.scope == scopeA)
            await first.value
            await second.value
            #expect(model.state == .ready, "\(model.state)")
            #expect(model.scope == scopeA)
        }
    }

    /// The same switch with a saved library: it is still there, complete, afterwards.
    @Test func aQuickSwitchAwayAndBackKeepsTheSavedLibrary() async throws {
        let directory = try TemporaryDirectory()
        let online = TestLibrarySource(scope: scopeA)
        online.servers[scopeA] = .library()
        await LibraryModel(source: online, location: directory.location).activate()
        for _ in 0..<20 {
            let source = TestLibrarySource(scope: scopeA, isConnected: false)
            let model = LibraryModel(source: source, location: directory.location)
            let first = Task { await model.activate() }
            await Task.yield()
            source.libraryScope = scopeB
            let second = Task { await model.activate() }
            await Task.yield()
            source.libraryScope = scopeA
            await model.activate()
            await first.value
            await second.value
            #expect(model.state == .ready, "\(model.state)")
            #expect(model.scope == scopeA)
            #expect(model.counts.songs == 24)
        }
    }

    /// A close while the opened store's first read runs (a sign-out during launch) must leave
    /// no change observer on the closed store: that observer kept the store, and its two
    /// SQLite connections, alive until the next open.
    @Test func aCloseDuringTheFirstReadKeepsNoObserverOnTheClosedStore() async throws {
        let directory = try TemporaryDirectory()
        let source = TestLibrarySource(scope: scopeA, isConnected: false)
        let model = LibraryModel(source: source, location: directory.location)
        weak var opened: LibraryStore?
        var closing: Task<Void, Never>?
        model.onStoreChange = { store in
            guard let store else { return }
            opened = store
            // Runs when the store is open and about to be read: a sign-out queued here lands
            // while that first read is in flight.
            source.libraryScope = nil
            closing = Task { await model.activate() }
        }

        await model.activate()
        await closing?.value
        #expect(closing != nil, "the store opened")
        #expect(model.presentation == .noLibrary)

        for _ in 0..<200 where opened != nil {
            try? await Task.sleep(for: .milliseconds(5))
        }
        #expect(opened == nil, "the closed store is still retained")
    }

    /// Launch, before `activate()` ran: a signed-in account's library is loading, not "Signed Out".
    @Test func aSignedInAccountsLibraryIsLoadingBeforeItOpens() async throws {
        let directory = try TemporaryDirectory()
        #expect(LibraryModel(source: TestLibrarySource(scope: scopeA), location: directory.location).presentation == .loading)
        #expect(LibraryModel(source: TestLibrarySource(scope: nil), location: directory.location).presentation == .noLibrary)
    }

    /// Offline launch with a saved library: while the opened store's counts are read, the
    /// screens show loading, never "Couldn't Load Library" (user report, 2026-10-26).
    @Test func anOfflineLaunchNeverShowsAFailureBeforeTheSavedLibrary() async throws {
        let directory = try TemporaryDirectory()
        let online = TestLibrarySource(scope: scopeA)
        online.servers[scopeA] = .library()
        await LibraryModel(source: online, location: directory.location).activate()

        let relaunched = LibraryModel(source: TestLibrarySource(scope: scopeA, isConnected: false), location: directory.location)
        var whileOpening: [LibraryModel.Presentation] = []
        relaunched.onStoreChange = { [relaunched] store in
            if store != nil { whileOpening.append(relaunched.presentation) }
        }
        await relaunched.activate()

        #expect(whileOpening == [.loading])
        #expect(relaunched.presentation == .content)
    }

    @Test func aLinkedPlaylistIsFoundHoweverItsIDIsCased() async throws {
        let directory = try TemporaryDirectory()
        let source = TestLibrarySource(scope: scopeA)
        source.servers[scopeA] = .library(artists: 3)
        let model = LibraryModel(source: source, location: directory.location)
        await model.activate()
        let playlist = try #require(await model.playlists().last)
        #expect(playlist.id != playlist.id.uppercased(), "the ID has letters")

        #expect(await model.playlist(linkedAs: playlist.id) == playlist)
        #expect(await model.playlist(linkedAs: playlist.id.uppercased()) == playlist)
        #expect(await model.playlist(linkedAs: FakeLibraryServer.hex("pl", 999)) == nil)
        #expect(await model.playlist(linkedAs: "") == nil)
    }

    @Test func offlineWithNothingSavedShowsAFailure() async throws {
        let directory = try TemporaryDirectory()
        let model = LibraryModel(source: TestLibrarySource(scope: scopeA, isConnected: false), location: directory.location)
        await model.activate()
        #expect(model.presentation == .failed(.connection(.unreachable)))
    }

    @Test func switchingAccountsShowsOnlyThatAccountsLibrary() async throws {
        let directory = try TemporaryDirectory()
        let source = TestLibrarySource(scope: scopeA)
        source.servers[scopeA] = .library(artists: 3)
        source.servers[scopeB] = .library(artists: 1)
        let model = LibraryModel(source: source, location: directory.location)
        await model.activate()
        #expect(model.counts.songs == 24)

        source.libraryScope = scopeB
        await model.activate()
        #expect(model.scope == scopeB)
        #expect(model.counts.songs == 8)
        #expect(await model.songs(offset: 0, limit: 100).count == 8)

        source.libraryScope = scopeA
        source.isConnected = false
        await model.activate()
        #expect(model.counts.songs == 24)

        source.libraryScope = nil
        await model.activate()
        #expect(model.presentation == .noLibrary)
        #expect(model.counts == LibraryCounts())
    }

    @Test func pullToRefreshRunsAFullSync() async throws {
        let directory = try TemporaryDirectory()
        let source = TestLibrarySource(scope: scopeA)
        let server = FakeLibraryServer.library()
        source.servers[scopeA] = server
        let model = LibraryModel(source: source, location: directory.location)
        await model.activate()
        server.update { $0.tracks.removeLast(4) }

        await model.refresh()

        #expect(model.lastReport?.mode == .full)
        #expect(model.lastReport?.removed == 4)
        #expect(model.counts.songs == 20)
    }

    @Test func pullToRefreshWhileOfflineTriesToReconnect() async throws {
        let directory = try TemporaryDirectory()
        let source = TestLibrarySource(scope: scopeA)
        source.servers[scopeA] = .library()
        let model = LibraryModel(source: source, location: directory.location)
        await model.activate()
        source.isConnected = false

        await model.refresh()
        #expect(source.reconnectCount == 1)
        #expect(model.syncStatus == .failed(.connection(.unreachable)))
        #expect(model.presentation == .content, "the saved library stays visible")

        source.reconnectSucceeds = true
        await model.refresh()
        #expect(model.syncStatus == .succeeded)
    }

    @Test func deletingARemovedServersDataClosesAndDeletesIt() async throws {
        let directory = try TemporaryDirectory()
        let source = TestLibrarySource(scope: scopeA)
        source.servers[scopeA] = .library()
        let model = LibraryModel(source: source, location: directory.location)
        await model.activate()
        // As in `AccountsModel.remove`: the registry no longer has the server when its data goes.
        source.libraryScope = nil

        await model.deleteData(forServer: scopeA.serverID)

        #expect(model.presentation == .noLibrary)
        #expect(!FileManager.default.fileExists(atPath: directory.location.databaseURL(for: scopeA).path(percentEncoded: false)))
    }

    @Test func recentSearchOperations() async throws {
        let directory = try TemporaryDirectory()
        let model = LibraryModel(source: SampleLibrarySource(), location: directory.location)
        await model.activate()

        await model.addRecentSearch("harbor")
        await model.addRecentSearch("Copper")
        await model.addRecentSearch("HARBOR")
        #expect(model.recentSearches.map(\.text) == ["HARBOR", "Copper"])

        await model.deleteRecentSearch(try #require(model.recentSearches.last))
        #expect(model.recentSearches.map(\.text) == ["HARBOR"])
        await model.clearRecentSearches()
        #expect(model.recentSearches.isEmpty)
    }

    // MARK: - Sample library (previews and UI tests)

    @Test func sampleLibraryBrowsesLikeAServer() async throws {
        let directory = try TemporaryDirectory()
        let model = LibraryModel(source: SampleLibrarySource(), location: directory.location)
        await model.activate()

        #expect(model.counts == LibraryCounts(artists: 5, albums: 6, songs: 22, playlists: 3, genres: 4))
        let recent = await model.recentlyAdded()
        #expect(recent.first?.title == "Maps Without Borders")
        let coordinates = try #require(await model.albums(offset: 0, limit: 50).first { $0.title == "Coordinates" })
        #expect(await model.songs(inAlbum: coordinates.id).map(\.trackNumber) == [1, 2, 3, 4])
        let artist = try #require(await model.artists(offset: 0, limit: 50).first { $0.name == "Aurora Field" })
        #expect(await model.albums(byArtist: artist.id).count == 2)
        #expect(await model.artists(offset: 0, limit: 50).map(\.name).last == "Velvet Cartography")
        let genres = await model.genres()
        #expect(genres.first { $0.name == "Electronic" }?.albumCount == 3)
        let nightDrive = try #require(await model.playlists().first { $0.name == "Night Drive" })
        #expect(await model.entries(inPlaylist: nightDrive.id).count == 6)

        let results = await model.search("cop")
        #expect(results.artists.map(\.name) == ["The Copper Lanterns"])
        #expect(results.songs.count == 4, "the title, or the artist The Copper Lanterns")
        #expect(results.songs.contains { $0.title == "Copper Rain" })
    }

    @Test func sampleFailureWithNothingSavedShowsFailed() async throws {
        let directory = try TemporaryDirectory()
        let model = LibraryModel(source: SampleLibrarySource(behavior: .failure(.unavailable)), location: directory.location)
        await model.activate()
        #expect(model.presentation == .failed(.library(.unavailable)))
    }

    @Test func emptyLibraryShowsEmpty() async throws {
        let directory = try TemporaryDirectory()
        let model = LibraryModel(source: SampleLibrarySource(behavior: .empty), location: directory.location)
        await model.activate()
        #expect(model.presentation == .empty)
    }
}
