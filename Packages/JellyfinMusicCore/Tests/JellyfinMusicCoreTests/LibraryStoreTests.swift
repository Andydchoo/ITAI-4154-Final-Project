import Foundation
import SQLite3
import Testing
@testable import JellyfinMusicCore

@Suite("Library store")
struct LibraryStoreTests {
    private let scope = LibraryScope(serverID: FakeLibraryServer.hex("sv", 1), userID: FakeLibraryServer.hex("us", 1))
    private func id(_ prefix: String, _ index: Int) -> String { FakeLibraryServer.hex(prefix, index) }

    private func track(_ index: Int, title: String? = nil, album: Int = 0) -> TrackRecord {
        TrackRecord(id: id("tr", index), title: title ?? "Song \(index)", artistName: "Artist",
                    albumID: id("al", album), albumTitle: "Album \(album)", trackNumber: index, discNumber: 1, duration: 200)
    }

    // MARK: - Files and scoping

    @Test func databasePathIsDerivedFromIDsOnly() throws {
        let directory = try TemporaryDirectory()
        let location = directory.location
        let url = location.databaseURL(for: scope)
        #expect(url.path().hasSuffix("/Library/\(scope.serverID)/\(scope.userID).sqlite"))

        // Anything that isn't plain hex is hashed, so it can't traverse or collide.
        let hostile = LibraryScope(serverID: "../../etc", userID: "a/b")
        let hostileURL = location.databaseURL(for: hostile)
        #expect(hostileURL.path().hasPrefix(location.baseDirectory.path()))
        #expect(!hostileURL.path().contains(".."))
        #expect(hostileURL.lastPathComponent.count == 64 + ".sqlite".count)
        #expect(LibraryScope(serverID: "ABCDEF00-1111", userID: "x").serverID == "abcdef001111")
    }

    @Test func storesOfDifferentAccountsAreIsolated() async throws {
        let directory = try TemporaryDirectory()
        let other = LibraryScope(serverID: scope.serverID, userID: id("us", 2))
        let otherServer = LibraryScope(serverID: id("sv", 2), userID: scope.userID)
        let a = try LibraryStore.open(scope, in: directory.location)
        let b = try LibraryStore.open(other, in: directory.location)
        let c = try LibraryStore.open(otherServer, in: directory.location)
        try await a.writer.upsert([track(1), track(2)])
        try await b.writer.upsert([track(3)])
        try await a.writer.addRecentSearch("only in a")

        #expect(try await a.reader.counts().songs == 2)
        #expect(try await b.reader.counts().songs == 1)
        #expect(try await c.reader.counts().songs == 0)
        let songOneInB = try await b.reader.search("1").songs
        #expect(songOneInB.isEmpty)
        #expect(try await b.reader.recentSearches().isEmpty)
        #expect(Set([a, b, c].map { directory.location.databaseURL(for: $0.scope) }).count == 3)
    }

    @Test func deletingAServerRemovesAllItsAccountsOnly() async throws {
        let directory = try TemporaryDirectory()
        let location = directory.location
        let keep = LibraryScope(serverID: id("sv", 2), userID: scope.userID)
        for s in [scope, LibraryScope(serverID: scope.serverID, userID: id("us", 2)), keep] {
            let store = try LibraryStore.open(s, in: location)
            try await store.writer.upsert([track(1)])
        }
        try location.deleteData(serverID: scope.serverID.uppercased())
        let fm = FileManager.default
        #expect(!fm.fileExists(atPath: location.databaseURL(for: scope).path(percentEncoded: false)))
        #expect(fm.fileExists(atPath: location.databaseURL(for: keep).path(percentEncoded: false)))
        #expect(try location.baseDirectory.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
    }

    // MARK: - Schema

    @Test func newDatabaseIsAtCurrentSchemaVersionAndReopens() async throws {
        let directory = try TemporaryDirectory()
        let url = directory.location.databaseURL(for: scope)
        do {
            let store = try LibraryStore.open(scope, in: directory.location)
            try await store.writer.upsert([track(1)])
        }
        #expect(try SQLiteConnection(url: url).userVersion == LibrarySchema.currentVersion)
        let reopened = try LibraryStore.open(scope, in: directory.location)
        #expect(try await reopened.reader.counts().songs == 1)
    }

    @Test func version1DatabaseMigratesAndNextSyncIsFull() async throws {
        let directory = try TemporaryDirectory()
        try directory.location.prepare(for: scope)
        let url = directory.location.databaseURL(for: scope)
        do {
            // A database as Phase 03 left it: schema v1, one song, a sync watermark.
            let v1 = try SQLiteConnection(url: url)
            let first = try #require(LibrarySchema.migrations.first { $0.version == 1 })
            try v1.execute(first.sql)
            try v1.setUserVersion(1)
            try v1.run("INSERT INTO track(id, title, sort_name, artist_name) VALUES(?, 'Song', 'Song', 'Artist')", [.text(id("tr", 1))])
            try v1.run("INSERT INTO meta(key, value) VALUES('watermark', '1000'), ('lastSync', '1000')")
        }

        let store = try LibraryStore.open(scope, in: directory.location)
        #expect(try SQLiteConnection(url: url).userVersion == LibrarySchema.currentVersion)
        let state = try await store.writer.syncState()
        #expect(state.watermark == nil, "no watermark, so the next sync lists everything and fills the new fields")
        #expect(state.lastSync != nil)
        let old = try #require(try await store.reader.songs(offset: 0, limit: 10).first)
        #expect(old.title == "Song" && old.container == nil && old.normalizationGain == nil)

        var record = TrackRecord(id: id("tr", 1), title: "Song", artistName: "Artist")
        record.container = "flac"
        record.normalizationGain = -6.5
        record.albumNormalizationGain = -7
        #expect(try await store.writer.upsert([record]) == 1)
        #expect(try await store.writer.upsert([record]) == 0, "unchanged playback fields are skipped too")
        let updated = try #require(try await store.reader.songs(offset: 0, limit: 10).first)
        #expect(updated.container == "flac" && updated.normalizationGain == -6.5 && updated.albumNormalizationGain == -7)
    }

    @Test func databaseFromANewerAppVersionIsRebuilt() async throws {
        let directory = try TemporaryDirectory()
        do { _ = try LibraryStore.open(scope, in: directory.location) }
        let url = directory.location.databaseURL(for: scope)
        try SQLiteConnection(url: url).setUserVersion(LibrarySchema.currentVersion + 1)

        let store = try LibraryStore.open(scope, in: directory.location)
        #expect(try SQLiteConnection(url: url).userVersion == LibrarySchema.currentVersion)
        #expect(try await store.reader.counts() == LibraryCounts())
    }

    @Test func corruptDatabaseIsRebuilt() async throws {
        let directory = try TemporaryDirectory()
        try directory.location.prepare(for: scope)
        try Data("not a database".utf8).write(to: directory.location.databaseURL(for: scope))
        let store = try LibraryStore.open(scope, in: directory.location)
        try await store.writer.upsert([track(1)])
        #expect(try await store.reader.counts().songs == 1)
    }

    /// A failure that isn't corruption must not delete the data: the database also holds
    /// downloads, history and unsent edits. Here something else occupies the database path,
    /// so the open fails with `SQLITE_CANTOPEN`; before the fix the path was removed and the
    /// store rebuilt empty.
    @Test func anOpenFailureThatIsNotCorruptionDeletesNothing() throws {
        let directory = try TemporaryDirectory()
        try directory.location.prepare(for: scope)
        let url = directory.location.databaseURL(for: scope)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let marker = url.appending(path: "keep-me")
        try Data("data".utf8).write(to: marker)

        #expect(throws: (any Error).self) { try LibraryStore.open(scope, in: directory.location) }
        #expect(FileManager.default.fileExists(atPath: marker.path(percentEncoded: false)))

        #expect(LibraryStore.shouldRebuild(after: SQLiteError(SQLITE_CORRUPT, nil)))
        #expect(LibraryStore.shouldRebuild(after: SQLiteError(SQLITE_NOTADB, nil)))
        #expect(LibraryStore.shouldRebuild(after: SQLiteError(SQLITE_CORRUPT | (1 << 8), nil)), "extended codes count")
        #expect(LibraryStore.shouldRebuild(after: LibrarySchema.Error.newerVersion(99)))
        #expect(!LibraryStore.shouldRebuild(after: SQLiteError(6922, nil)), "SQLITE_IOERR_SHORT_READ: the overlapping-open failure")
        #expect(!LibraryStore.shouldRebuild(after: SQLiteError(SQLITE_BUSY, nil)))
        #expect(!LibraryStore.shouldRebuild(after: SQLiteError(SQLITE_CANTOPEN, nil)))
    }

    // MARK: - Upserts

    @Test func upsertDeduplicatesAndReportsOnlyRealChanges() async throws {
        let directory = try TemporaryDirectory()
        let store = try LibraryStore.open(scope, in: directory.location)
        #expect(try await store.writer.upsert([track(1), track(2), track(1)]) == 2)
        #expect(try await store.writer.upsert([track(1), track(2)]) == 0, "unchanged rows are not rewritten")
        #expect(try await store.writer.upsert([track(1, title: "Renamed"), track(2)]) == 1)
        #expect(try await store.reader.counts().songs == 2)
        #expect(try await store.reader.search("renamed").songs.map(\.id) == [id("tr", 1)])
        let oldTitle = try await store.reader.search("1").songs
        #expect(oldTitle.isEmpty, "the search index follows updates")
    }

    @Test func albumLinksFollowChanges() async throws {
        let directory = try TemporaryDirectory()
        let store = try LibraryStore.open(scope, in: directory.location)
        var album = AlbumRecord(id: id("al", 1), title: "Record", artistName: "A", artistIDs: [id("ar", 1)], genreIDs: [id("ge", 1)])
        try await store.writer.upsert([album])
        #expect(try await store.reader.albums(byArtist: id("ar", 1)).map(\.id) == [album.id])
        #expect(try await store.reader.album(id: album.id)?.artistID == id("ar", 1))

        album.artistIDs = [id("ar", 2), id("ar", 1)]
        album.genreIDs = []
        #expect(try await store.writer.upsert([album]) == 1)
        #expect(try await store.reader.album(id: album.id)?.artistID == id("ar", 2))
        #expect(try await store.reader.albums(byArtist: id("ar", 1)).count == 1)
        #expect(try await store.reader.albums(inGenre: id("ge", 1)).isEmpty)
    }

    @Test func removeUnseenDeletesOnlyWhatTheListingDidNotContain() async throws {
        let directory = try TemporaryDirectory()
        let store = try LibraryStore.open(scope, in: directory.location)
        try await store.writer.upsert([track(1), track(2), track(3)])
        try await store.writer.beginListing(.track)
        try await store.writer.upsert([track(1), track(3)], markSeen: true)
        #expect(try await store.writer.seenCount(.track) == 2)
        #expect(try await store.writer.removeUnseen(.track) == 1)
        #expect(try await store.reader.songs(offset: 0, limit: 10).map(\.id) == [id("tr", 1), id("tr", 3)])
    }

    /// Phase 03 scope: removed server items must not take user-pinned downloads with them.
    @Test func retainedSongsRemovedOnTheServerAreHiddenNotDeleted() async throws {
        let directory = try TemporaryDirectory()
        let store = try LibraryStore.open(scope, in: directory.location)
        let playlistID = id("pl", 1)
        try await store.writer.upsert([track(1), track(2)])
        try await store.writer.replaceEntries(ofPlaylist: playlistID, with: [PlaylistEntryRecord(entryID: "e1", trackID: id("tr", 2))])
        try await store.writer.retain([id("tr", 2)])

        try await store.writer.beginListing(.track)
        #expect(try await store.writer.removeUnseen(.track) == 2)
        #expect(try await store.reader.counts().songs == 0)
        #expect(try await store.writer.count(.track) == 0)
        #expect(try await store.reader.search("Song").songs.isEmpty)
        #expect(try await store.reader.entries(inPlaylist: playlistID).isEmpty)
        let rows = try SQLiteConnection(url: directory.location.databaseURL(for: scope))
            .query("SELECT id, removed_at IS NOT NULL FROM track") { ($0.text(0), $0.int(1)) }
        #expect(rows.map(\.0) == [id("tr", 2)] && rows.map(\.1) == [1])

        // Back on the server: visible again.
        try await store.writer.upsert([track(2)])
        #expect(try await store.reader.counts().songs == 1)
    }

    @Test func playlistEntriesKeepOrderDuplicatesAndSkipMissingSongs() async throws {
        let directory = try TemporaryDirectory()
        let store = try LibraryStore.open(scope, in: directory.location)
        let playlistID = id("pl", 1)
        try await store.writer.upsert([track(1), track(2)])
        let entries = [("e1", 2), ("e2", 1), ("e3", 9), ("e4", 2)].map { PlaylistEntryRecord(entryID: $0.0, trackID: id("tr", $0.1)) }
        #expect(try await store.writer.replaceEntries(ofPlaylist: playlistID, with: entries))
        let changedAgain = try await store.writer.replaceEntries(ofPlaylist: playlistID, with: entries)
        #expect(!changedAgain, "unchanged")
        let shown = try await store.reader.entries(inPlaylist: playlistID)
        #expect(shown.map(\.id) == ["e1", "e2", "e4"])
        #expect(shown.map(\.track.id) == [id("tr", 2), id("tr", 1), id("tr", 2)])
    }

    // MARK: - Browsing

    @Test func pagingCoversEverySongOnceInSortOrder() async throws {
        let directory = try TemporaryDirectory()
        let store = try LibraryStore.open(scope, in: directory.location)
        let records = (0..<250).map { i in
            TrackRecord(id: id("tr", i), title: "T\(i)", sortName: String(format: "%03d", 249 - i), artistName: "A")
        }
        try await store.writer.upsert(records)
        var seen: [String] = []
        var offset = 0
        while true {
            let page = try await store.reader.songs(offset: offset, limit: 100)
            seen += page.map(\.title)
            offset += page.count
            if page.count < 100 { break }
        }
        #expect(seen.count == 250 && Set(seen).count == 250)
        #expect(seen.first == "T249" && seen.last == "T0")
    }

    @Test func missingMetadataStillBrowses() async throws {
        let directory = try TemporaryDirectory()
        let store = try LibraryStore.open(scope, in: directory.location)
        try await store.writer.upsert([TrackRecord(id: id("tr", 1), title: "Loose", artistName: "Unknown Artist")])
        try await store.writer.upsert([AlbumRecord(id: id("al", 1), title: "No date", artistName: "X")])
        let song = try #require(try await store.reader.songs(offset: 0, limit: 10).first)
        #expect(song.albumID == nil && song.duration == nil && song.trackNumber == nil)
        #expect(try await store.reader.recentlyAdded(limit: 5).map(\.id) == [id("al", 1)])
    }

    @Test func albumSongsAreInDiscAndTrackOrder() async throws {
        let directory = try TemporaryDirectory()
        let store = try LibraryStore.open(scope, in: directory.location)
        let album = id("al", 1)
        func song(_ i: Int, disc: Int?, number: Int?) -> TrackRecord {
            TrackRecord(id: id("tr", i), title: "S\(i)", artistName: "A", albumID: album, trackNumber: number, discNumber: disc)
        }
        try await store.writer.upsert([song(1, disc: 2, number: 1), song(2, disc: 1, number: 2), song(3, disc: nil, number: 1),
                                       song(4, disc: 1, number: nil)])
        #expect(try await store.reader.songs(inAlbum: album).map(\.title) == ["S3", "S2", "S4", "S1"])
    }

    /// F09-3: each Songs order, both directions. Only the chosen field is reversed; an
    /// artist's songs stay in album and track order, and songs missing the value come last.
    @Test func songsSortByEachFieldInBothDirections() async throws {
        let directory = try TemporaryDirectory()
        let store = try LibraryStore.open(scope, in: directory.location)
        let day = 86_400.0
        var count = 0
        func song(_ title: String, artist: String, album: (Int, String)?, number: Int?, length: Double?, added: Double?) -> TrackRecord {
            count += 1
            return TrackRecord(id: id("tr", count), title: title, artistName: artist, albumID: album.map { id("al", $0.0) },
                               albumTitle: album?.1, trackNumber: number, discNumber: 1, duration: length,
                               dateAdded: added.map { Date(timeIntervalSince1970: $0 * day) })
        }
        try await store.writer.upsert([
            song("Delta", artist: "beta", album: (1, "Zed"), number: 2, length: 300, added: 3),
            song("Alpha", artist: "Beta", album: (1, "Zed"), number: 1, length: 120, added: 1),
            song("Echo", artist: "Alpha", album: (2, "apple"), number: 1, length: 200, added: 5),
            song("Charlie", artist: "Gamma", album: nil, number: nil, length: nil, added: nil),
            song("Bravo", artist: "Alpha", album: (3, "Mango"), number: 1, length: 90, added: 4),
        ])
        func titles(_ field: SongOrder.Field, _ ascending: Bool) async throws -> [String] {
            try await store.reader.songs(offset: 0, limit: 10, order: SongOrder(field: field, ascending: ascending)).map(\.title)
        }
        #expect(try await titles(.title, true) == ["Alpha", "Bravo", "Charlie", "Delta", "Echo"])
        #expect(try await titles(.title, false) == ["Echo", "Delta", "Charlie", "Bravo", "Alpha"])
        // Case-insensitive artist; within an artist: album A–Z, then track order.
        #expect(try await titles(.artist, true) == ["Echo", "Bravo", "Alpha", "Delta", "Charlie"])
        #expect(try await titles(.artist, false) == ["Charlie", "Alpha", "Delta", "Echo", "Bravo"])
        #expect(try await titles(.album, true) == ["Echo", "Bravo", "Alpha", "Delta", "Charlie"])
        #expect(try await titles(.album, false) == ["Alpha", "Delta", "Bravo", "Echo", "Charlie"])
        #expect(try await titles(.length, true) == ["Bravo", "Alpha", "Echo", "Delta", "Charlie"])
        #expect(try await titles(.length, false) == ["Delta", "Echo", "Alpha", "Bravo", "Charlie"])
        #expect(try await titles(.dateAdded, false) == ["Echo", "Bravo", "Delta", "Alpha", "Charlie"])
        #expect(try await titles(.dateAdded, true) == ["Alpha", "Delta", "Bravo", "Echo", "Charlie"])
    }

    @Test func pagingInAnotherOrderCoversEverySongOnce() async throws {
        let directory = try TemporaryDirectory()
        let store = try LibraryStore.open(scope, in: directory.location)
        // Many equal lengths: the tie-break keeps pages from overlapping or skipping songs.
        try await store.writer.upsert((0..<250).map { i in
            TrackRecord(id: id("tr", i), title: "T\(i)", artistName: "A", duration: Double(i % 7))
        })
        var seen: [Track] = []
        while true {
            let page = try await store.reader.songs(offset: seen.count, limit: 100, order: SongOrder(field: .length, ascending: false))
            seen += page
            if page.count < 100 { break }
        }
        #expect(seen.count == 250 && Set(seen.map(\.id)).count == 250)
        let lengths: [Duration] = seen.compactMap(\.duration)
        #expect(lengths.count == 250 && lengths == lengths.sorted(by: >))
    }

    // MARK: - Search

    @Test func searchMatchesWordPrefixesIgnoringCaseAndAccents() async throws {
        let directory = try TemporaryDirectory()
        let store = try LibraryStore.open(scope, in: directory.location)
        try await store.writer.upsert([ArtistRecord(id: id("ar", 1), name: "Sigur Rós")])
        try await store.writer.upsert([AlbumRecord(id: id("al", 1), title: "Ágætis byrjun", artistName: "Sigur Rós")])
        try await store.writer.upsert([TrackRecord(id: id("tr", 1), title: "Starálfur", artistName: "Sigur Rós",
                                                   albumID: id("al", 1), albumTitle: "Ágætis byrjun")])
        try await store.writer.upsert([PlaylistRecord(id: id("pl", 1), name: "Rainy Sunday")])

        let byArtist = try await store.reader.search("sigur ro")
        #expect(byArtist.artists.count == 1 && byArtist.albums.count == 1 && byArtist.songs.count == 1)
        #expect(try await store.reader.search("AGÆTIS").albums.count == 1)
        #expect(try await store.reader.search("sun").playlists.map(\.name) == ["Rainy Sunday"])
        #expect(try await store.reader.search("alfur").isEmpty, "basic search: word prefixes, not substrings")
    }

    @Test(arguments: ["", "   ", "\"", "*", "AND", "NEAR(", "a\"b OR c*", "-", "^x"])
    func searchTreatsSyntaxAsText(_ input: String) async throws {
        let directory = try TemporaryDirectory()
        let store = try LibraryStore.open(scope, in: directory.location)
        try await store.writer.upsert([track(1, title: "AND OR NOT")])
        _ = try await store.reader.search(input)  // must not throw
    }

    // MARK: - Recent searches

    @Test func recentSearchesAreOrderedDedupedAndCapped() async throws {
        let directory = try TemporaryDirectory()
        let store = try LibraryStore.open(scope, in: directory.location)
        let start = Date(timeIntervalSince1970: 1_000)
        try await store.writer.addRecentSearch("Beatles", at: start)
        try await store.writer.addRecentSearch("  ", at: start + 1)
        try await store.writer.addRecentSearch("Björk", at: start + 2)
        try await store.writer.addRecentSearch("beatles", at: start + 3)
        #expect(try await store.reader.recentSearches().map(\.text) == ["beatles", "Björk"])

        for i in 0..<30 {
            try await store.writer.addRecentSearch("query \(i)", at: start + 10 + Double(i))
        }
        let recent = try await store.reader.recentSearches()
        #expect(recent.count == LibraryWriter.recentSearchLimit)
        #expect(recent.first?.text == "query 29")
    }

    @Test func recentSearchesCanBeDeletedOneByOneAndCleared() async throws {
        let directory = try TemporaryDirectory()
        let store = try LibraryStore.open(scope, in: directory.location)
        for text in ["one", "two", "three"] {
            try await store.writer.addRecentSearch(text)
        }
        let two = try #require(try await store.reader.recentSearches().first { $0.text == "two" })
        try await store.writer.deleteRecentSearch(two)
        #expect(Set(try await store.reader.recentSearches().map(\.text)) == ["one", "three"])
        try await store.writer.clearRecentSearches()
        #expect(try await store.reader.recentSearches().isEmpty)
    }
}
