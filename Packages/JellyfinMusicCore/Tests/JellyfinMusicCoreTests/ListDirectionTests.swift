import Foundation
import Testing
@testable import JellyfinMusicCore

/// Phase 32 increment 3 (R27-6): Artists, Albums and "On Your Server" playlists come in A to Z
/// or Z to A. Z to A is the exact reverse of A to Z, ties included, so pages never overlap or
/// skip a row, and it still reads through the same index.
@Suite("List direction")
struct ListDirectionTests {
    private let scope = LibraryScope(serverID: FakeLibraryServer.hex("sv", 1), userID: FakeLibraryServer.hex("us", 1))
    private func id(_ prefix: String, _ index: Int) -> String { FakeLibraryServer.hex(prefix, index) }

    private func addArtists(to store: LibraryStore) async throws {
        // Two ties that differ in case, and a name sorted by another spelling.
        try await store.writer.upsert([
            ArtistRecord(id: id("ar", 1), name: "mango Drift"),
            ArtistRecord(id: id("ar", 2), name: "Mango drift"),
            ArtistRecord(id: id("ar", 3), name: "Alder Row"),
            ArtistRecord(id: id("ar", 4), name: "zephyr Hall"),
            ArtistRecord(id: id("ar", 5), name: "Birch Lane"),
            ArtistRecord(id: id("ar", 6), name: "birch lane"),
            ArtistRecord(id: id("ar", 7), name: "The Quiet Hours", sortName: "Quiet Hours"),
        ])
    }

    @Test func artistsComeInEitherDirectionWithTiesAndCaseDifferences() async throws {
        let directory = try TemporaryDirectory()
        let store = try LibraryStore.open(scope, in: directory.location)
        try await addArtists(to: store)
        let up = try await store.reader.artists(offset: 0, limit: 20, direction: .ascending).map(\.name)
        let down = try await store.reader.artists(offset: 0, limit: 20, direction: .descending).map(\.name)
        let standard = try await store.reader.artists(offset: 0, limit: 20).map(\.name)
        #expect(up == ["Alder Row", "Birch Lane", "birch lane", "mango Drift", "Mango drift", "The Quiet Hours", "zephyr Hall"])
        #expect(down == ["zephyr Hall", "The Quiet Hours", "Mango drift", "mango Drift", "birch lane", "Birch Lane", "Alder Row"])
        #expect(down == up.reversed(), "ties included")
        #expect(standard == up, "A to Z is the default")
    }

    @Test func albumsComeInEitherDirectionWithTiesAndCaseDifferences() async throws {
        let directory = try TemporaryDirectory()
        let store = try LibraryStore.open(scope, in: directory.location)
        try await store.writer.upsert([
            AlbumRecord(id: id("al", 1), title: "Tide Pool", artistName: "Fern Quay"),
            AlbumRecord(id: id("al", 2), title: "tide pool", artistName: "Fern Quay"),
            AlbumRecord(id: id("al", 3), title: "Amber Hours", artistName: "Fern Quay"),
            AlbumRecord(id: id("al", 4), title: "Zinc", artistName: "Fern Quay"),
            AlbumRecord(id: id("al", 5), title: "mist", artistName: "Fern Quay"),
        ])
        let up = try await store.reader.albums(offset: 0, limit: 20, direction: .ascending).map(\.title)
        let down = try await store.reader.albums(offset: 0, limit: 20, direction: .descending).map(\.title)
        let standard = try await store.reader.albums(offset: 0, limit: 20).map(\.title)
        #expect(up == ["Amber Hours", "mist", "Tide Pool", "tide pool", "Zinc"])
        #expect(down == ["Zinc", "tide pool", "Tide Pool", "mist", "Amber Hours"])
        #expect(standard == up)
    }

    @Test func playlistsComeInEitherDirectionWithTiesAndCaseDifferences() async throws {
        let directory = try TemporaryDirectory()
        let store = try LibraryStore.open(scope, in: directory.location)
        try await store.writer.upsert([
            PlaylistRecord(id: id("pl", 1), name: "Rain Walk"),
            PlaylistRecord(id: id("pl", 2), name: "rain walk"),
            PlaylistRecord(id: id("pl", 3), name: "Cooking"),
            PlaylistRecord(id: id("pl", 4), name: "zen"),
        ])
        let up = try await store.reader.playlists(direction: .ascending).map(\.name)
        let down = try await store.reader.playlists(direction: .descending).map(\.name)
        let standard = try await store.reader.playlists().map(\.name)
        #expect(up == ["Cooking", "Rain Walk", "rain walk", "zen"])
        #expect(down == ["zen", "rain walk", "Rain Walk", "Cooking"])
        #expect(standard == up)
    }

    @Test func pagingZToAAcrossSeveralPagesIsTheReversedFullList() async throws {
        let directory = try TemporaryDirectory()
        let store = try LibraryStore.open(scope, in: directory.location)
        // 130 rows over nine names in two spellings each: most rows tie on the name.
        func name(_ i: Int) -> String { i % 2 == 0 ? "NAME \(i % 9)" : "Name \(i % 9)" }
        try await store.writer.upsert((0..<130).map { ArtistRecord(id: id("ar", $0), name: name($0)) })
        try await store.writer.upsert((0..<130).map { AlbumRecord(id: id("al", $0), title: name($0), artistName: "Fern Quay") })

        let expected = (0..<130).sorted { (name($0).lowercased(), id("x", $0)) < (name($1).lowercased(), id("x", $1)) }
        let expectedArtists = expected.map { id("ar", $0) }
        let expectedAlbums = expected.map { id("al", $0) }

        var artists: [String] = []
        while true {
            let page = try await store.reader.artists(offset: artists.count, limit: 17, direction: .descending)
            artists += page.map(\.id)
            if page.count < 17 { break }
        }
        var albums: [String] = []
        while true {
            let page = try await store.reader.albums(offset: albums.count, limit: 17, direction: .descending)
            albums += page.map(\.id)
            if page.count < 17 { break }
        }
        let fullArtists = try await store.reader.artists(offset: 0, limit: 500, direction: .ascending).map(\.id)
        let fullAlbums = try await store.reader.albums(offset: 0, limit: 500, direction: .ascending).map(\.id)
        #expect(artists.count == 130 && Set(artists).count == 130, "no artist twice, none missed")
        #expect(albums.count == 130 && Set(albums).count == 130, "no album twice, none missed")
        #expect(artists == fullArtists.reversed())
        #expect(albums == fullAlbums.reversed())
        #expect(fullArtists == expectedArtists)
        #expect(fullAlbums == expectedAlbums)
    }

    @Test func zToAStillReadsThroughTheIndex() async throws {
        let directory = try TemporaryDirectory()
        _ = try LibraryStore.open(scope, in: directory.location)
        let connection = try SQLiteConnection(url: directory.location.databaseURL(for: scope))
        let order = LibraryReader.nameOrderClause(.descending)
        for table in ["artist", "album", "playlist"] {
            let plan = try connection.query(
                "EXPLAIN QUERY PLAN SELECT id FROM \(table) ORDER BY \(order) LIMIT 5 OFFSET 10"
            ) { $0.text(3) }
            #expect(plan.contains { $0.contains("USING INDEX \(table)_sort") || $0.contains("USING COVERING INDEX \(table)_sort") },
                    "\(table): \(plan)")
            #expect(!plan.contains { $0.contains("TEMP B-TREE") }, "\(table) sorts without a temporary tree: \(plan)")
        }
    }
}

@MainActor
@Suite("List direction of the playlists with unsent edits", .serialized)
struct PlaylistDirectionOverlayTests {
    typealias H = PersonalModelHarness

    private func addPlaylist(_ h: H, _ n: Int, _ name: String) async throws -> String {
        let id = FakeLibraryServer.hex("pl", n)
        h.server.addPlaylist(id, name: name, trackIDs: [], owner: h.store.scope.userID)
        try await h.store.writer.storePlaylist(id, try await h.server.client(for: h.store.scope).playlist(id))
        try await h.store.writer.setAccess(PlaylistAccess(canEdit: true, canDelete: true), playlistID: id)
        return id
    }

    @Test func aNewAndARenamedPlaylistLandInTheRightPlaceInBothDirections() async throws {
        let h = try await H()
        let bravo = try await addPlaylist(h, 1, "Bravo")
        _ = try await addPlaylist(h, 2, "delta")
        let foxtrot = try await addPlaylist(h, 3, "Foxtrot")
        await h.open(connected: true)

        // A new playlist, just made on the server and stored here.
        _ = try await h.model.createPlaylist(name: "Charlie")
        let stored = await h.model.playlists().map(\.name)
        let storedDown = await h.model.playlists(direction: .descending).map(\.name)
        #expect(stored == ["Bravo", "Charlie", "delta", "Foxtrot"])
        #expect(storedDown == ["Foxtrot", "delta", "Charlie", "Bravo"])

        // Two renames the server doesn't have yet: one to the start, one to a lower-case name
        // that lands between two capitalised ones (raw bytes would put it after "Charlie").
        h.model.setConnected(false)
        await h.settle()
        await h.model.rename(try #require(await h.model.contents(of: bravo)), to: "beta")
        await h.model.rename(try #require(await h.model.contents(of: foxtrot)), to: "Aardvark")

        let up = await h.model.playlists(direction: .ascending).map(\.name)
        let down = await h.model.playlists(direction: .descending).map(\.name)
        let standard = await h.model.playlists().map(\.name)
        #expect(up == ["Aardvark", "beta", "Charlie", "delta"])
        #expect(down == ["delta", "Charlie", "beta", "Aardvark"])
        #expect(standard == up)
    }

    @Test func withoutEditsThePlaylistsKeepTheStoresOrderInBothDirections() async throws {
        let h = try await H()
        _ = try await addPlaylist(h, 1, "Rain Walk")
        _ = try await addPlaylist(h, 2, "rain walk")
        _ = try await addPlaylist(h, 3, "Cooking")
        await h.open(connected: false)
        let up = await h.model.playlists(direction: .ascending).map(\.name)
        let down = await h.model.playlists(direction: .descending).map(\.name)
        #expect(up == ["Cooking", "Rain Walk", "rain walk"])
        #expect(down == ["rain walk", "Rain Walk", "Cooking"])
    }
}
