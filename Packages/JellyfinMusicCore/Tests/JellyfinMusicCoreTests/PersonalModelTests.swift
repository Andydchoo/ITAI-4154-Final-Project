import Foundation
import Testing
@testable import JellyfinMusicCore

@MainActor
final class FakePersonalProvider: PersonalClientProvider {
    let server: FakePersonalServer
    var unavailable = false
    /// How long the next client fetch takes (a slow connection check).
    var delay: Duration?

    init(server: FakePersonalServer) {
        self.server = server
    }

    func personalClient(for scope: LibraryScope) async throws -> any PersonalClient {
        if let delay { try? await Task.sleep(for: delay) }
        if unavailable { throw ConnectionError.unreachable }
        return server.client(for: scope)
    }
}

/// A store with songs 1…8 on albums 1…4 (two each) by two artists, and a personal model.
@MainActor
final class PersonalModelHarness {
    static let scope = PersonalHarness.scope
    static let playlist = PersonalHarness.playlist
    let directory: TemporaryDirectory
    let store: LibraryStore
    let server: FakePersonalServer
    let provider: FakePersonalProvider
    let model: PersonalModel

    init(entryIDs: FakePersonalServer.EntryIDs = .songID, scope: LibraryScope = PersonalModelHarness.scope,
         server: FakePersonalServer? = nil) async throws {
        let directory = try TemporaryDirectory()
        store = try LibraryStore.open(scope, in: directory.location)
        self.directory = directory
        self.server = server ?? FakePersonalServer(entryIDs: entryIDs)
        provider = FakePersonalProvider(server: self.server)
        model = PersonalModel(clients: provider)
        try await store.writer.upsert([1, 2].map { ArtistRecord(id: FakeLibraryServer.hex("ar", $0), name: "Artist \($0)") })
        try await store.writer.upsert((1...4).map { n in
            AlbumRecord(id: FakeLibraryServer.hex("al", n), title: "Album \(n)", artistName: "Artist \(n <= 2 ? 1 : 2)",
                        artistIDs: [FakeLibraryServer.hex("ar", n <= 2 ? 1 : 2)], dateAdded: Date(timeIntervalSince1970: Double(n)))
        })
        try await store.writer.upsert((1...8).map { n in
            TrackRecord(id: Self.song(n), title: "Song \(n)", artistName: "Artist \(n <= 4 ? 1 : 2)",
                        albumID: FakeLibraryServer.hex("al", (n + 1) / 2), albumTitle: "Album \((n + 1) / 2)", trackNumber: n, duration: 200)
        })
    }

    static func song(_ n: Int) -> String { FakeLibraryServer.hex("tr", n) }

    func open(connected: Bool) async {
        model.attach(store)
        model.setConnected(connected)
        await settle()
    }

    /// Lets the model's tasks and the sync finish.
    func settle() async {
        for _ in 0..<5 {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    /// A playlist this account owns, on the server and synced here.
    func makePlaylist(_ songs: [String]) async throws {
        server.addPlaylist(Self.playlist, name: "Mix", trackIDs: songs, owner: store.scope.userID)
        try await store.writer.storePlaylist(Self.playlist, try await server.client(for: store.scope).playlist(Self.playlist))
        try await store.writer.setAccess(PlaylistAccess(canEdit: true, canDelete: true), playlistID: Self.playlist)
    }

    func contents() async throws -> PlaylistContents {
        try #require(await model.contents(of: Self.playlist))
    }

    func eventually(_ condition: () async -> Bool) async {
        for _ in 0..<200 {
            if await condition() { return }
            try? await Task.sleep(for: .milliseconds(5))
        }
        #expect(await condition(), "timed out")
    }
}

@MainActor
@Suite("Personal model", .serialized)
struct PersonalModelTests {
    typealias H = PersonalModelHarness

    /// Two quick connection changes: the slower, older check must not override the newer one.
    @Test func anOlderConnectionCheckCannotOverrideANewerOne() async throws {
        let h = try await H()
        h.model.attach(h.store)
        h.provider.delay = .milliseconds(50)
        h.model.setConnected(true)
        await Task.yield() // the connected refresh starts its slow fetch
        h.provider.delay = nil
        h.model.setConnected(false)
        try? await Task.sleep(for: .milliseconds(200))
        #expect(!h.model.isConnected, "the slow fetch for the earlier connected state won")
    }

    @Test func aHeartShowsAtOnceOfflineAndReachesTheServerWhenConnected() async throws {
        let h = try await H()
        await h.open(connected: false)
        let track = try #require(try await h.store.reader.tracks(ids: [H.song(1)])[H.song(1)])
        var changes = 0
        h.model.onFavoritesChanged = { changes += 1 }
        h.model.toggleFavorite(track)
        #expect(h.model.isFavorite(H.song(1)))
        #expect(changes == 1)
        await h.settle()
        #expect(try await h.store.reader.favoriteTrackIDs() == [H.song(1)])
        #expect(h.server.writes.isEmpty)

        h.model.setConnected(true)
        await h.eventually { h.server.writes == ["favorite \(H.song(1)) true"] }
        #expect(h.model.isFavorite(H.song(1)))
    }

    @Test func offlinePlaylistEditsShowBeforeTheServerHasThem() async throws {
        let h = try await H()
        try await h.makePlaylist([1, 2, 3].map(H.song))
        await h.open(connected: false)
        let tracks = try await h.store.reader.tracks(ids: [H.song(4)])
        await h.model.add([tracks[H.song(4)]!], to: H.playlist)
        var contents = try await h.contents()
        h.model.remove(contents.rows[1], in: contents)
        await h.model.editsSaved()
        contents = try await h.contents()
        h.model.move(from: 2, to: 0, in: contents)
        await h.model.editsSaved()
        contents = try await h.contents()
        await h.model.rename(contents, to: "Road Trip")
        contents = try await h.contents()
        #expect(contents.tracks.map(\.id) == [4, 1, 3].map(H.song))
        #expect(contents.rows.map(\.isPending) == [true, false, false])
        #expect(contents.playlist.name == "Road Trip")
        #expect(contents.pendingCount == 4)
        #expect(h.server.trackIDs(H.playlist) == [1, 2, 3].map(H.song))

        h.model.setConnected(true)
        await h.eventually { h.server.trackIDs(H.playlist) == [4, 1, 3].map(H.song) }
        await h.eventually { (try? await h.contents().pendingCount) == 0 }
        contents = try await h.contents()
        #expect(contents.tracks.map(\.id) == [4, 1, 3].map(H.song))
        #expect(contents.rows.allSatisfy { !$0.isPending })
        #expect(h.server.state.withLock { $0.playlists[H.playlist]?.name } == "Road Trip")
    }

    /// F06-4: the account stays "connected" in Airplane Mode; the network path decides.
    @Test func withoutANetworkPathEditsWaitAsOfflineChanges() async throws {
        let h = try await H()
        try await h.makePlaylist([1, 2, 3].map(H.song))
        await h.open(connected: true)
        #expect(h.model.isConnected)
        h.model.setNetworkAvailable(false)
        await h.eventually { !h.model.isConnected }
        let contents = try await h.contents()
        h.model.move(from: 2, to: 0, in: contents)
        await h.model.editsSaved()
        await h.settle()
        #expect(try await h.contents().pendingCount == 1)
        #expect(h.server.trackIDs(H.playlist) == [1, 2, 3].map(H.song), "nothing sent without a path")

        h.model.setNetworkAvailable(true)
        await h.eventually { h.model.isConnected }
        await h.eventually { h.server.trackIDs(H.playlist) == [3, 1, 2].map(H.song) }
        await h.eventually { (try? await h.contents().pendingCount) == 0 }
    }

    @Test func movesAreRightEvenWithSongsThatAreNotInTheLibrary() async throws {
        let h = try await H()
        let missing = FakeLibraryServer.hex("tr", 99)
        // The server lists a song this library doesn't have (not shown) between 1 and 2.
        try await h.makePlaylist([H.song(1), missing, H.song(2), H.song(3)])
        await h.open(connected: true)
        var contents = try await h.contents()
        #expect(contents.tracks.map(\.id) == [1, 2, 3].map(H.song))
        // Drag song 1 below song 2.
        h.model.move(from: 0, to: 1, in: contents)
        await h.eventually { h.server.trackIDs(H.playlist) == [missing, H.song(2), H.song(1), H.song(3)] }
        contents = try await h.contents()
        #expect(contents.tracks.map(\.id) == [2, 1, 3].map(H.song))
        // Drag song 3 to the top.
        h.model.move(from: 2, to: 0, in: contents)
        await h.eventually { h.server.trackIDs(H.playlist) == [H.song(3), missing, H.song(2), H.song(1)] }
    }

    @Test func anyCopyCanBeMovedOrRemovedWhenCopiesShareAnEntryID() async throws {
        // Jellyfin 12.1: both copies of song 1 have the entry ID of song 1.
        let h = try await H(entryIDs: .songID)
        try await h.makePlaylist([1, 2, 1, 3].map(H.song))
        await h.open(connected: true)
        var contents = try await h.contents()
        #expect(contents.rows[2].copies == 2 && contents.rows[2].occurrence == 1)

        // Drag the second copy to the top.
        let moved = try #require(h.model.move(from: 2, to: 0, in: contents))
        #expect(moved.tracks.map(\.id) == [1, 1, 2, 3].map(H.song))
        await h.eventually { h.server.trackIDs(H.playlist) == [1, 1, 2, 3].map(H.song) }
        await h.eventually { (try? await h.contents().pendingCount) == 0 }
        contents = try await h.contents()

        // Delete the second copy (now at index 1): exactly one copy goes.
        let removed = try #require(h.model.remove(contents.rows[1], in: contents))
        #expect(removed.tracks.map(\.id) == [1, 2, 3].map(H.song))
        await h.eventually { h.server.trackIDs(H.playlist) == [1, 2, 3].map(H.song) }
        await h.eventually { (try? await h.contents().pendingCount) == 0 }
        #expect(try await h.contents().tracks.map(\.id) == [1, 2, 3].map(H.song))
    }

    @Test func rowsKeepTheirIdentityFromTheDropUntilTheServerConfirmsIt() async throws {
        let h = try await H(entryIDs: .songID)
        try await h.makePlaylist([1, 2, 3, 1].map(H.song))
        await h.open(connected: false)
        let contents = try await h.contents()
        #expect(contents.rows.map(\.id) == ["\(H.song(1))#0", "\(H.song(2))#0", "\(H.song(3))#0", "\(H.song(1))#1"])

        // The result shown at the drop is what the store gives back, offline and once sent.
        let shown = try #require(h.model.move(from: 2, to: 0, in: contents))
        #expect(shown.tracks.map(\.id) == [3, 1, 2, 1].map(H.song))
        await h.model.editsSaved()
        let saved = try await h.contents()
        #expect(saved.rows.map(\.id) == shown.rows.map(\.id))
        #expect(saved.tracks == shown.tracks)
        #expect(saved.pendingCount == shown.pendingCount)
        // Unmoved rows keep their IDs (song 3's row moved; the others only shifted).
        #expect(Set(shown.rows.map(\.id)) == Set(contents.rows.map(\.id)))

        h.model.setConnected(true)
        await h.eventually { (try? await h.contents().pendingCount) == 0 }
        let confirmed = try await h.contents()
        #expect(confirmed.rows.map(\.id) == shown.rows.map(\.id))
        #expect(confirmed.tracks == shown.tracks)
    }

    @Test func addingOneSongThePlaylistAlreadyHoldsAsksFirst() async throws {
        let h = try await H()
        try await h.makePlaylist([1, 2, 2].map(H.song))
        await h.open(connected: false)
        let contents = try await h.contents()
        let tracks = try await h.store.reader.tracks(ids: [1, 2, 3].map(H.song))
        let inIt = try #require(tracks[H.song(1)])
        let twiceInIt = try #require(tracks[H.song(2)])
        let notInIt = try #require(tracks[H.song(3)])
        #expect(contents.alreadyHolds([inIt]))
        #expect(contents.alreadyHolds([twiceInIt]))
        #expect(!contents.alreadyHolds([notInIt]))
        #expect(!contents.alreadyHolds([inIt, twiceInIt]), "several songs at once are added without asking")
        #expect(!contents.alreadyHolds([]))
    }

    @Test func quickEditsAreSavedInTheOrderTheyWereMade() async throws {
        let h = try await H()
        try await h.makePlaylist([1, 2, 3, 4].map(H.song))
        await h.open(connected: false)
        var contents = try await h.contents()
        // Three drags in a row, each on the list the previous one showed.
        for (from, to) in [(3, 0), (3, 1), (0, 3)] {
            contents = try #require(h.model.move(from: from, to: to, in: contents))
        }
        await h.model.editsSaved()
        #expect(try await h.contents().tracks == contents.tracks)
        h.model.setConnected(true)
        await h.eventually { h.server.trackIDs(H.playlist) == contents.tracks.map(\.id) }
    }

    @Test func playlistContentsAreLinearInTheirLength() async throws {
        let h = try await H()
        // 8 songs × 1,000 copies each, as one long playlist.
        let songs = (0..<8_000).map { H.song($0 % 8 + 1) }
        try await h.makePlaylist(songs)
        await h.open(connected: false)
        let clock = ContinuousClock()
        let elapsed = try await clock.measure { _ = try await h.contents() }
        let contents = try await h.contents()
        #expect(contents.rows.count == 8_000)
        #expect(contents.rows.last?.copies == 1_000 && contents.rows.last?.occurrence == 999)
        #expect(elapsed < .seconds(2), "was quadratic (8,000² comparisons) before")
    }

    @Test func conflictsAreShownAndCanBeDiscarded() async throws {
        let h = try await H(entryIDs: .unique)
        try await h.makePlaylist([1, 2, 1].map(H.song))
        await h.open(connected: false)
        let contents = try await h.contents()
        h.model.remove(contents.rows[2], in: contents)
        await h.model.editsSaved()
        // Elsewhere, one copy of song 1 is removed meanwhile.
        let firstEntry = h.server.state.withLock { $0.playlists[H.playlist]!.entries[0].entryID }
        try await h.server.client(for: H.scope).perform(.remove(entryIDs: [firstEntry]), onPlaylist: H.playlist)
        h.model.setConnected(true)
        await h.eventually { (try? await h.contents().conflicts) == [.changedOnServer] }
        #expect(h.server.trackIDs(H.playlist) == [2, 1].map(H.song), "nothing removed blindly")
        await h.model.discardChanges(playlistID: H.playlist)
        let after = try await h.contents()
        #expect(after.conflicts.isEmpty && after.pendingCount == 0)
        #expect(after.tracks.map(\.id) == [2, 1].map(H.song))
    }

    @Test func creatingAndDeletingNeedAConnection() async throws {
        let h = try await H()
        await h.open(connected: false)
        await #expect(throws: PlaylistActionError.offline) { _ = try await h.model.createPlaylist(name: "New") }
        h.model.setConnected(true)
        await h.settle()
        var changed = 0
        h.model.onPlaylistsChanged = { changed += 1 }
        let playlist = try await h.model.createPlaylist(name: "  New  ")
        #expect(playlist.name == "New")
        #expect(await h.model.editablePlaylists().map(\.id) == [playlist.id])
        try await h.model.deletePlaylist(playlist.id)
        #expect(changed == 2)
        #expect(await h.model.editablePlaylists().isEmpty)
    }

    @Test func eachAccountHasItsOwnFavoritesAndHistory() async throws {
        let a = try await H()
        let other = LibraryScope(serverID: H.scope.serverID, userID: FakeLibraryServer.hex("us", 2))
        let b = try await H(scope: other, server: a.server)
        await a.open(connected: false)
        a.model.setFavorite(H.song(1), true)
        a.model.record(ListenEvent(trackID: H.song(2), kind: .meaningful, date: .now))
        await a.settle()
        #expect(a.model.recentTrackIDs == [H.song(2)])

        // The same model switches to the other account's store.
        a.model.attach(b.store)
        await a.settle()
        #expect(a.model.scope == other)
        #expect(a.model.favorites.isEmpty)
        #expect(a.model.recentTrackIDs.isEmpty)
        a.model.attach(a.store)
        await a.settle()
        #expect(a.model.favorites == [H.song(1)])
    }

    @Test func homeShowsHistoryShelvesAndSmartPlaylists() async throws {
        let h = try await H()
        await h.open(connected: false)
        #expect(await h.model.home().hasHistory == false)
        let now = Date.now
        for (song, times) in [(1, 3), (2, 1), (5, 2)] {
            for i in 0..<times {
                h.model.record(ListenEvent(trackID: H.song(song), kind: .meaningful, date: now.addingTimeInterval(Double(-3_600 * (song * 10 + i)))))
            }
        }
        h.model.setFavorite(H.song(7), true)
        await h.settle()
        let home = await h.model.home()
        #expect(home.hasHistory)
        // Songs, as the Smart Playlist of the same name lists them (song 1 was heard last).
        #expect(home.recentlyPlayed.map(\.id) == [1, 2, 5].map(H.song))
        #expect(home.heavyRotation.map(\.title) == ["Album 1"])
        #expect(home.favorites.map(\.id) == [H.song(7)])
        let counts = Dictionary(uniqueKeysWithValues: home.smartPlaylists.map { ($0.kind, $0.count) })
        #expect(counts[.recentlyPlayed] == 3)
        #expect(counts[.mostPlayed] == 2)
        #expect(counts[.onRepeat] == 1)
        #expect(counts[.favorites] == 1)
        // Albums 2 and 4 weren't heard (artists 1 and 2 were): their songs are recommended, one of
        // each album first. Songs of albums heard lately aren't.
        #expect(home.recommended.map(\.albumTitle).prefix(2) == ["Album 2", "Album 4"])
        #expect(Set(home.recommended.map(\.id)) == Set([3, 4, 7, 8].map(H.song)))
        #expect(await h.model.smartPlaylist(.mostPlayed).map(\.id) == [H.song(1), H.song(5)])
        // Smart Shuffle gets the songs heard lately, oldest first.
        #expect(h.model.recentTrackIDs == [5, 2, 1].map(H.song))
    }

    /// Meaningful listens of songs, each at the given number of hours ago.
    private func listen(_ h: H, _ plays: [(song: Int, hoursAgo: Double)]) {
        for play in plays {
            h.model.record(ListenEvent(trackID: H.song(play.song), kind: .meaningful, date: Date.now.addingTimeInterval(-3_600 * play.hoursAgo)))
        }
    }

    @Test func recentlyPlayedOnHomeIsTheSmartPlaylistCutToTheShelf() async throws {
        let h = try await H()
        await h.open(connected: false)
        listen(h, [(3, 1), (1, 2), (8, 3), (6, 4), (2, 5)])
        await h.settle()
        let home = await h.model.home()
        let list = await h.model.smartPlaylist(.recentlyPlayed)
        #expect(home.recentlyPlayed == Array(list.prefix(ListeningInsights.Rules().shelfLimit)))
        #expect(home.recentlyPlayed.map(\.id) == [3, 1, 8, 6, 2].map(H.song))
    }

    @Test func aSongGoneFromTheLibraryIsLeftOutOfBothSongShelves() async throws {
        let h = try await H()
        await h.open(connected: false)
        listen(h, [(1, 1), (2, 2), (5, 3)])
        await h.settle()
        // Songs 1 and 4 go from the library (the server removed them).
        try await h.store.writer.upsert((1...8).filter { $0 != 1 && $0 != 4 }.map { n in
            TrackRecord(id: H.song(n), title: "Song \(n)", artistName: "Artist \(n <= 4 ? 1 : 2)",
                        albumID: FakeLibraryServer.hex("al", (n + 1) / 2), albumTitle: "Album \((n + 1) / 2)", trackNumber: n, duration: 200)
        }, markSeen: true)
        try await h.store.writer.removeUnseen(.track)
        let home = await h.model.home()
        #expect(home.recentlyPlayed.map(\.id) == [2, 5].map(H.song))
        #expect(!home.recommended.map(\.id).contains(H.song(4)))
        #expect(Set(home.recommended.map(\.id)) == Set([3, 7, 8].map(H.song)))
    }

    @Test func homeWithoutHistoryHasNoSongShelves() async throws {
        let h = try await H()
        await h.open(connected: false)
        let home = await h.model.home()
        #expect(home.recentlyPlayed.isEmpty && home.recommended.isEmpty && !home.hasHistory)
    }

    @Test func recommendedSongsAreTheSameAllDayAndPassOverSongsHeardLately() async throws {
        let h = try await H()
        await h.open(connected: false)
        listen(h, [(1, 1), (5, 2)])
        await h.settle()
        let first = await h.model.home().recommended
        let second = await h.model.home().recommended
        #expect(first == second)
        // Album 3 (song 5) was heard, so its songs aren't recommended at all.
        #expect(Set(first.map(\.id)) == Set([3, 4, 7, 8].map(H.song)))
    }

    /// Songs on Recently Played whose last listen is older than a month: the album-level
    /// rule doesn't see them as heard lately, so only the shelf's own songs keep them back.
    @Test func aSongOnRecentlyPlayedComesAfterItsAlbumsOtherSongsEvenWhenItsListenIsOld() async throws {
        let h = try await H()
        func albumSongs(_ n: Int) -> [String] { [H.song(2 * n - 1), H.song(2 * n)] }
        // A day on which the day seed puts each album's heard song (the first of its two) first.
        let base = Date(timeIntervalSince1970: 1_800_000_000)
        let now = try #require((0..<400).lazy.map { base.addingTimeInterval(Double($0) * 86_400) }.first { date in
            let shelf = ListeningInsights.recommendedSongs(
                albums: (1...4).map { FakeLibraryServer.hex("al", $0) },
                songs: Dictionary(uniqueKeysWithValues: (1...4).map { (FakeLibraryServer.hex("al", $0), albumSongs($0)) }),
                playedLately: [], day: ListeningInsights.dayNumber(of: date))
            return Set(shelf.prefix(4)) == Set([1, 3, 5, 7].map(H.song))
        })
        let model = PersonalModel(clients: h.provider, now: { now })
        model.attach(h.store)
        model.setConnected(false)
        for song in [1, 3, 5, 7] {
            model.record(ListenEvent(trackID: H.song(song), kind: .meaningful, date: now.addingTimeInterval(-40 * 86_400)))
        }
        await h.settle()
        let home = await model.home()
        #expect(Set(home.recentlyPlayed.map(\.id)) == Set([1, 3, 5, 7].map(H.song)))
        // No album was heard in the last month, so all four are recommended: the songs not on
        // Recently Played come first.
        #expect(Set(home.recommended.prefix(4).map(\.id)) == Set([2, 4, 6, 8].map(H.song)))
    }

    @Test func manyAlbumsSongsInOneReadAreThoseOfTheSingleReads() async throws {
        let h = try await H()
        // Song 3 goes from the library; album 9 has no songs.
        try await h.store.writer.upsert((1...8).filter { $0 != 3 }.map { n in
            TrackRecord(id: H.song(n), title: "Song \(n)", artistName: "Artist", albumID: FakeLibraryServer.hex("al", (n + 1) / 2),
                        albumTitle: "Album", trackNumber: 9 - n, duration: 200)
        }, markSeen: true)
        try await h.store.writer.removeUnseen(.track)
        let ids = [4, 2, 9, 1].map { FakeLibraryServer.hex("al", $0) }
        let together = try await h.store.reader.songs(inAlbums: ids)
        var single: [String: [Track]] = [:]
        for id in ids {
            let songs = try await h.store.reader.songs(inAlbum: id)
            if !songs.isEmpty { single[id] = songs }
        }
        #expect(together == single)
        #expect(together[FakeLibraryServer.hex("al", 2)]?.map(\.id) == [H.song(4)])
        #expect(together[FakeLibraryServer.hex("al", 9)] == nil)
        let none = try await h.store.reader.songs(inAlbums: [])
        #expect(none.isEmpty)
    }
}
