import Foundation
import Testing
@testable import JellyfinMusicCore

/// One account's store with a personal sync, against a `FakePersonalServer`.
final class PersonalHarness {
    static let scope = LibraryScope(serverID: FakeLibraryServer.hex("sv", 1), userID: FakeLibraryServer.hex("us", 1))
    static let playlist = FakeLibraryServer.hex("pl", 1)

    let directory: TemporaryDirectory
    let store: LibraryStore
    let sync: PersonalSync
    let server: FakePersonalServer

    init(entryIDs: FakePersonalServer.EntryIDs = .songID, scope: LibraryScope = PersonalHarness.scope, server: FakePersonalServer? = nil) throws {
        let directory = try TemporaryDirectory()
        store = try LibraryStore.open(scope, in: directory.location)
        self.directory = directory
        sync = PersonalSync(store: store)
        self.server = server ?? FakePersonalServer(entryIDs: entryIDs)
    }

    static func song(_ n: Int) -> String { FakeLibraryServer.hex("tr", n) }

    /// Connects and waits for the flush that starts (one pass, as in the app).
    func connect() async {
        await sync.setClient(server.client(for: store.scope))
        await sync.flushFinished()
    }

    /// A playlist owned by this account, on the server and as last synced here.
    func makePlaylist(_ songs: [Int], name: String = "Mix") async throws {
        server.addPlaylist(Self.playlist, name: name, trackIDs: songs.map(Self.song), owner: store.scope.userID)
        let snapshot = try await server.client(for: store.scope).playlist(Self.playlist)
        try await store.writer.storePlaylist(Self.playlist, snapshot)
    }

    func pending() async throws -> [PendingChange] {
        try await store.reader.pendingChanges()
    }

    func localTrackIDs() async throws -> [String] {
        try await store.reader.entryRecords(inPlaylist: Self.playlist).map(\.trackID)
    }

    func ref(_ song: Int, _ occurrence: Int = 0, of copies: Int = 1) -> EntryRef {
        EntryRef(trackID: Self.song(song), occurrence: occurrence, copies: copies)
    }
}

@Suite("Personal sync: plays and favorites", .serialized)
struct PersonalSyncPlayTests {
    typealias H = PersonalHarness
    let date = Date(timeIntervalSince1970: 1_790_000_000)

    @Test func wholeListensAreReportedAndSkipsAreNot() async throws {
        let h = try H()
        await h.connect()
        try await h.sync.record(ListenEvent(trackID: H.song(1), kind: .meaningful, date: date))
        try await h.sync.record(ListenEvent(trackID: H.song(2), kind: .skip, date: date))
        await h.sync.flush()
        #expect(h.server.writes == ["played \(H.song(1)) \(Int(date.timeIntervalSince1970))"])
        // Both stay in the local history.
        let events = try await h.store.reader.listenEvents(since: .distantPast)
        #expect(events.map(\.kind) == [.meaningful, .skip])
        #expect(try await h.pending().isEmpty)
    }

    @Test func historyIsKeptFor400Days() async throws {
        let h = try H()
        let now = Date()
        try await h.store.writer.recordListen(ListenEvent(trackID: H.song(1), kind: .meaningful, date: now - 401 * 86_400), reportPlay: false)
        try await h.store.writer.recordListen(ListenEvent(trackID: H.song(2), kind: .meaningful, date: now - 399 * 86_400), reportPlay: false)
        try await h.sync.record(ListenEvent(trackID: H.song(3), kind: .skip, date: now))
        #expect(try await h.store.reader.listenEvents(since: .distantPast).map(\.trackID) == [H.song(2), H.song(3)])
    }

    @Test func offlinePlaysAreReportedLaterWithTheirOwnTimes() async throws {
        let h = try H()
        try await h.sync.record(ListenEvent(trackID: H.song(1), kind: .meaningful, date: date))
        try await h.sync.record(ListenEvent(trackID: H.song(1), kind: .meaningful, date: date + 300))
        #expect(try await h.pending().count == 2)
        #expect(h.server.log.isEmpty, "nothing is sent without a connection")
        await h.connect()
        #expect(h.server.writes == [
            "played \(H.song(1)) \(Int(date.timeIntervalSince1970))",
            "played \(H.song(1)) \(Int(date.timeIntervalSince1970) + 300)",
        ])
        let playCount = try await h.server.client(for: H.scope).userData(H.song(1)).playCount
        #expect(playCount == 2)
        #expect(try await h.pending().isEmpty)
    }

    @Test func aPlayThatReachedTheServerBeforeTheConnectionDroppedIsNotReportedAgain() async throws {
        let h = try H()
        await h.connect()
        h.server.fail("played", .after(.timedOut))
        try await h.sync.record(ListenEvent(trackID: H.song(1), kind: .meaningful, date: date))
        // The change started one flush; one pass, as in the app (a second `flush()` could
        // retry the interruption at once).
        await h.sync.flushFinished()
        #expect(try await h.pending().map(\.state) == [.sent])

        // Reconnect: the server's last play is this one, so it isn't sent twice.
        await h.connect()
        #expect(h.server.writes.count == 1)
        #expect(try await h.server.client(for: H.scope).userData(H.song(1)).playCount == 1)
        #expect(try await h.pending().isEmpty)
        #expect(h.server.log.contains("userData \(H.song(1))"))
    }

    @Test func aPlayThatNeverArrivedIsSentAgainAfterReconnecting() async throws {
        let h = try H()
        await h.connect()
        h.server.fail("played", .before(.timedOut))
        try await h.sync.record(ListenEvent(trackID: H.song(1), kind: .meaningful, date: date))
        // The change started one flush; one pass, as in the app (a second `flush()` could
        // retry the interruption at once).
        await h.sync.flushFinished()
        #expect(h.server.writes.isEmpty)
        await h.connect()
        #expect(h.server.writes == ["played \(H.song(1)) \(Int(date.timeIntervalSince1970))"])
        #expect(try await h.pending().isEmpty)
    }

    @Test func aRequestRefusedForAnotherAccountStopsQuietlyLikeACancellation() async throws {
        for error in [ConnectionError.cancelled, .notCurrentAccount, .unknownServer] {
            let h = try H()
            await h.connect()
            h.server.fail("favorite", .before(error))
            try await h.sync.setFavorite(H.song(1), true)
            await h.sync.flushFinished()
            #expect(h.server.writes.isEmpty)
            let pending = try await h.pending()
            #expect(pending.count == 1 && pending.first?.failure == nil, "\(error): the change waits, no failure noted")
        }
    }

    @Test func favoritesShowAtOnceAndOnlyTheLastChangeIsSent() async throws {
        let h = try H()
        try await h.sync.setFavorite(H.song(1), true)
        try await h.sync.setFavorite(H.song(2), true)
        try await h.sync.setFavorite(H.song(2), false)
        #expect(try await h.store.reader.favoriteTrackIDs() == [H.song(1)])
        await h.connect()
        #expect(h.server.writes == ["favorite \(H.song(1)) true", "favorite \(H.song(2)) false"])
        #expect(try await h.store.reader.favoriteTrackIDs() == [H.song(1)])
        #expect(try await h.pending().isEmpty)
    }

    @Test func refreshingFavoritesKeepsChangesNotSentYet() async throws {
        let h = try H()
        await h.connect()
        h.server.state.withLock { $0.favorites = [H.song(5), H.song(6)] }
        try await h.sync.refreshFavorites()
        #expect(try await h.store.reader.favoriteTrackIDs() == [H.song(5), H.song(6)])

        await h.sync.setClient(nil)
        try await h.sync.setFavorite(H.song(5), false)
        try await h.sync.setFavorite(H.song(7), true)
        await h.connect()
        h.server.state.withLock { $0.favorites = [H.song(6), H.song(7), H.song(8)] }
        try await h.sync.refreshFavorites()
        #expect(try await h.store.reader.favoriteTrackIDs() == [H.song(6), H.song(7), H.song(8)])
    }

    @Test func aFavoriteOfASongTheServerNoLongerHasIsDropped() async throws {
        let h = try H()
        h.server.fail("favorite", .before(.serverError(404)))
        try await h.sync.setFavorite(H.song(1), true)
        await h.connect()
        #expect(try await h.pending().isEmpty)
    }

    @Test func aClientOfAnotherAccountIsRefusedAndStoresAreSeparate() async throws {
        let a = try H()
        let otherScope = LibraryScope(serverID: H.scope.serverID, userID: FakeLibraryServer.hex("us", 2))
        let b = try H(scope: otherScope, server: a.server)
        await a.sync.setClient(a.server.client(for: otherScope))
        #expect(await a.sync.isConnected == false)

        try await a.sync.record(ListenEvent(trackID: H.song(1), kind: .meaningful, date: date))
        try await a.sync.setFavorite(H.song(1), true)
        #expect(try await b.store.reader.listenEvents(since: .distantPast).isEmpty)
        #expect(try await b.store.reader.favoriteTrackIDs().isEmpty)
        #expect(try await b.pending().isEmpty)
        await b.connect()
        #expect(a.server.writes.isEmpty, "B has nothing to send for A")
    }
}

@Suite("Schema v4")
struct PersonalSchemaTests {
    @Test func aVersion3DatabaseKeepsItsHistoryDownloadsAndWatermark() async throws {
        let directory = try TemporaryDirectory()
        let scope = PersonalHarness.scope
        try directory.location.prepare(for: scope)
        let url = directory.location.databaseURL(for: scope)
        do {
            // As Phase 05 left it: schema v3 with a listen, a downloaded album and a watermark.
            let v3 = try SQLiteConnection(url: url)
            for migration in LibrarySchema.migrations where migration.version <= 3 {
                try v3.execute(migration.sql)
            }
            try v3.setUserVersion(3)
            try v3.run("INSERT INTO listen_event(track_id, kind, at) VALUES(?, 'meaningful', 1000)", [.text(PersonalHarness.song(1))])
            try v3.run("INSERT INTO download_collection(kind, item_id, requested_at) VALUES('album', ?, 1)", [.text(FakeLibraryServer.hex("al", 1))])
            try v3.run("INSERT INTO meta(key, value) VALUES('watermark', '1000'), ('lastSync', '1000')")
        }
        let store = try LibraryStore.open(scope, in: directory.location)
        #expect(try SQLiteConnection(url: url).userVersion == LibrarySchema.currentVersion)
        #expect(try await store.reader.listenEvents(since: .distantPast).map(\.trackID) == [PersonalHarness.song(1)])
        #expect(try await store.reader.downloadsSnapshot().collections.count == 1)
        // v4 kept the watermark; v5 (Phase 16) drops it so the next sync fills composers.
        #expect(try await store.writer.syncState().watermark == nil)
        #expect(try await store.writer.syncState().lastSync != nil)
        #expect(try await store.reader.favoriteTrackIDs().isEmpty)
        #expect(try await store.reader.pendingChanges().isEmpty)
        // The history from before is not reported to the server (no play reports were queued).
        _ = try DownloadDatabase(url: url)
    }
}

@Suite("Personal sync: playlists", .serialized)
struct PersonalSyncPlaylistTests {
    typealias H = PersonalHarness

    @Test func addRemoveAndMoveReadThePlaylistBackAfterEachChange() async throws {
        let h = try H()
        try await h.makePlaylist([1, 2, 3])
        await h.connect()
        let setup = h.server.log.count
        try await h.sync.edit(.add(trackIDs: [H.song(4)]), playlistID: H.playlist)
        try await h.sync.edit(.remove(h.ref(2)), playlistID: H.playlist)
        try await h.sync.edit(.move(h.ref(4), after: nil), playlistID: H.playlist)
        await h.sync.flush()
        #expect(h.server.trackIDs(H.playlist) == [4, 1, 3].map(H.song))
        #expect(try await h.localTrackIDs() == [4, 1, 3].map(H.song))
        #expect(h.server.writes == ["add 1", "remove \(H.song(2))", "move \(H.song(4)) 0"])
        // Each change: read, write, read back.
        let playlistLog = h.server.log.dropFirst(setup).filter { $0.hasPrefix("playlist") || $0.hasPrefix("perform") }
        #expect(playlistLog.map { $0.split(separator: " ").first! } == [
            "playlist", "perform", "playlist", "playlist", "perform", "playlist", "playlist", "perform", "playlist",
        ])
        #expect(try await h.pending().isEmpty)
    }

    @Test func offlineEditsLookUpEntryIDsAgainBeforeTheyAreSent() async throws {
        // A server whose entries have their own IDs, which change after the edit was made.
        let h = try H(entryIDs: .unique)
        try await h.makePlaylist([1, 2, 1, 3])
        let oldIDs = try await h.store.reader.entryRecords(inPlaylist: H.playlist).map(\.entryID)
        try await h.sync.edit(.remove(h.ref(1, 1, of: 2)), playlistID: H.playlist)
        h.server.renumberEntries(H.playlist)
        await h.connect()
        #expect(h.server.trackIDs(H.playlist) == [1, 2, 3].map(H.song))
        let removed = try #require(h.server.writes.first?.split(separator: " ").last.map(String.init))
        #expect(!oldIDs.contains(removed), "the entry ID comes from the fresh listing")
        #expect(try await h.pending().isEmpty)
    }

    @Test func anEditThatNoLongerMatchesBecomesAConflictAndLaterEditsWait() async throws {
        let h = try H(entryIDs: .unique)
        try await h.makePlaylist([1, 2, 1])
        // Made offline: remove the second copy of song 1, then add song 5.
        try await h.sync.edit(.remove(h.ref(1, 1, of: 2)), playlistID: H.playlist)
        try await h.sync.edit(.add(trackIDs: [H.song(5)]), playlistID: H.playlist)
        // Meanwhile another device added a third copy: "the second copy" is ambiguous now.
        try await h.server.client(for: H.scope).perform(.add(trackIDs: [H.song(1)]), onPlaylist: H.playlist)
        await h.connect()
        let pending = try await h.pending()
        #expect(pending.map(\.conflict) == [.changedOnServer, nil])
        #expect(pending.map(\.state) == [.conflict, .pending])
        #expect(h.server.writes == ["add 1"], "only the other device's add")
        #expect(h.server.trackIDs(H.playlist) == [1, 2, 1, 1].map(H.song), "nothing was changed silently")
        #expect(try await h.localTrackIDs() == [1, 2, 1, 1].map(H.song), "the server's version is stored")

        // Discarding drops both: the server's version stays.
        try await h.sync.discard(playlistID: H.playlist)
        #expect(try await h.pending().isEmpty)
    }

    @Test func retryingAConflictPlansItAgain() async throws {
        let h = try H()
        try await h.makePlaylist([1, 2], name: "Old")
        try await h.sync.edit(.rename(from: "Old", to: "New"), playlistID: H.playlist)
        try await h.server.client(for: H.scope).perform(.rename("Elsewhere"), onPlaylist: H.playlist)
        await h.connect()
        #expect(try await h.pending().first?.conflict == .renamedElsewhere)
        try await h.server.client(for: H.scope).perform(.rename("Old"), onPlaylist: H.playlist)
        try await h.sync.retry(playlistID: H.playlist)
        await h.sync.flush()
        #expect(h.server.state.withLock { $0.playlists[H.playlist]?.name } == "New")
        #expect(try await h.pending().isEmpty)
    }

    @Test func aMoveTheServerIgnoredIsDoneAsARebuild() async throws {
        let h = try H()
        try await h.makePlaylist([1, 2, 3])
        await h.connect()
        h.server.state.withLock { $0.ignoresMoves = true }
        try await h.sync.edit(.move(h.ref(3), after: nil), playlistID: H.playlist)
        await h.sync.flush()
        #expect(h.server.trackIDs(H.playlist) == [3, 1, 2].map(H.song))
        #expect(h.server.writes == ["move \(H.song(3)) 0", "remove \(H.song(3))", "insert \(H.song(3)) 0"])
        #expect(try await h.pending().isEmpty)
    }

    @Test func aRequestTheServerAcceptedButDidNotApplyIsAConflict() async throws {
        let h = try H(entryIDs: .unique)
        try await h.makePlaylist([1, 2], name: "Old")
        await h.connect()
        // The rename "succeeds", but another device renames it back right after.
        h.server.state.withLock { $0.afterPerform = { $0.playlists[H.playlist]?.name = "Old" } }
        try await h.sync.edit(.rename(from: "Old", to: "New"), playlistID: H.playlist)
        await h.sync.flush()
        #expect(try await h.pending().first?.conflict == .notApplied)
    }

    @Test func anEditThatLandedBeforeTheConnectionDroppedIsNotRepeated() async throws {
        let h = try H()
        try await h.makePlaylist([1])
        await h.connect()
        h.server.fail("perform", .after(.timedOut))
        try await h.sync.edit(.add(trackIDs: [H.song(2)]), playlistID: H.playlist)
        // The change started one flush; one pass, as in the app (a second `flush()` could
        // retry the interruption at once).
        await h.sync.flushFinished()
        #expect(try await h.pending().map(\.state) == [.sent])
        await h.connect()
        #expect(h.server.trackIDs(H.playlist) == [1, 2].map(H.song), "added once")
        #expect(h.server.writes == ["add 1"])
        #expect(try await h.pending().isEmpty)
    }

    @Test func refusedAndMissingPlaylistsBecomeConflicts() async throws {
        let h = try H()
        let someoneElse = FakeLibraryServer.hex("us", 9)
        h.server.addPlaylist(H.playlist, name: "Theirs", trackIDs: [H.song(1)], owner: someoneElse)
        try await h.sync.edit(.add(trackIDs: [H.song(2)]), playlistID: H.playlist)
        let gone = FakeLibraryServer.hex("pl", 2)
        try await h.sync.edit(.add(trackIDs: [H.song(2)]), playlistID: gone)
        await h.connect()
        #expect(try await h.pending().map(\.conflict) == [.notPermitted, .playlistGone])
        #expect(try await h.store.reader.playlistAccess(H.playlist)?.canEdit == false)
        #expect(h.server.trackIDs(H.playlist) == [H.song(1)])
    }

    @Test func accessComesFromTheServersOwnerAndShareChecks() async throws {
        let h = try H()
        await h.connect()
        h.server.addPlaylist(H.playlist, name: "Mine", trackIDs: [], owner: H.scope.userID)
        let shared = FakeLibraryServer.hex("pl", 3)
        h.server.addPlaylist(shared, name: "Shared", trackIDs: [], owner: FakeLibraryServer.hex("us", 9))
        h.server.state.withLock { $0.playlists[shared]?.editors = [H.scope.userID] }
        #expect(try await h.sync.refreshAccess(playlistID: H.playlist) == PlaylistAccess(canEdit: true, canDelete: true))
        #expect(try await h.sync.refreshAccess(playlistID: shared) == PlaylistAccess(canEdit: true, canDelete: false))
        #expect(try await h.store.reader.playlistAccess(shared) == PlaylistAccess(canEdit: true, canDelete: false))
    }

    @Test func createAndDeleteNeedAConnection() async throws {
        let h = try H()
        await #expect(throws: ConnectionError.unreachable) {
            _ = try await h.sync.createPlaylist(name: "New", trackIDs: [H.song(1)])
        }
        await h.connect()
        let id = try await h.sync.createPlaylist(name: "New", trackIDs: [H.song(1), H.song(2)])
        #expect(try await h.store.reader.playlist(id: id)?.name == "New")
        #expect(try await h.store.reader.entryRecords(inPlaylist: id).map(\.trackID) == [1, 2].map(H.song))
        #expect(try await h.store.reader.playlistAccess(id) == PlaylistAccess(canEdit: true, canDelete: true))

        try await h.sync.edit(.add(trackIDs: [H.song(3)]), playlistID: id)
        await h.sync.setClient(nil)
        try await h.sync.edit(.add(trackIDs: [H.song(4)]), playlistID: id)
        await h.connect()
        try await h.sync.deletePlaylist(id)
        #expect(try await h.store.reader.playlist(id: id) == nil)
        #expect(try await h.pending().isEmpty, "its queued edits go with it")
        #expect(h.server.state.withLock { $0.playlists[id] } == nil)
    }
}

/// One copy of a song whose copies share an entry ID (Jellyfin 12.1): removed or moved by a
/// rebuild (remove every copy, add the others back by position), against a fake with the
/// 12.1 source's semantics, including entries this account can't see and entries whose song
/// was deleted.
@Suite("Personal sync: copies with shared entry IDs", .serialized)
struct PersonalSyncCopyTests {
    typealias H = PersonalHarness

    /// A playlist on the server (`raw`: every entry), the songs this account can't see, and
    /// the songs deleted from the library; synced here.
    func harness(_ raw: [Int], hidden: [Int] = [], missing: [Int] = [], entryIDs: FakePersonalServer.EntryIDs = .songID) async throws -> H {
        let h = try H(entryIDs: entryIDs)
        h.server.addPlaylist(H.playlist, name: "Mix", trackIDs: raw.map(H.song), owner: H.scope.userID)
        h.server.state.withLock { state in
            state.hidden = Set(hidden.map(H.song))
            state.missing = Set(missing.map(H.song))
        }
        try await h.store.writer.storePlaylist(H.playlist, try await h.server.client(for: H.scope).playlist(H.playlist))
        return h
    }

    func visible(_ h: H) async throws -> [String] {
        try await h.server.client(for: H.scope).playlist(H.playlist).entries.map(\.trackID)
    }

    /// What this device shows: the stored playlist with its unconfirmed edits.
    func shown(_ h: H) async throws -> [String] {
        var shown = try await h.store.reader.entryRecords(inPlaylist: H.playlist).map { PlaylistEditing.ShownEntry(trackID: $0.trackID, entryID: $0.entryID) }
        for change in try await h.pending() where change.conflict == nil {
            guard case .playlist(let edit) = change.change else { continue }
            shown = PlaylistEditing.apply(edit, attempt: change.attempt, to: shown) ?? shown
        }
        return shown.map(\.trackID)
    }

    @Test(arguments: [
        // (every entry, hidden songs, deleted songs)
        ([1, 2, 1, 3, 1], [Int](), [Int]()),
        ([1, 9, 2, 1, 8, 3], [9, 8], []),
        ([7, 1, 2, 7, 1, 3], [], [7]),
        ([9, 1, 2, 1, 7, 3, 2], [9], [7]),
    ])
    func everyCopyCanBeRemovedAndMovedAnywhere(raw: [Int], hidden: [Int], missing: [Int]) async throws {
        let ids = raw.filter { !hidden.contains($0) && !missing.contains($0) }.map(H.song)
        var cases: [(PlaylistEdit, [String])] = []
        for index in ids.indices {
            var expected = ids
            expected.remove(at: index)
            cases.append((.remove(EntryRef(at: index, in: ids)), expected))
        }
        for from in ids.indices {
            for to in ids.indices where to != from {
                var expected = ids
                expected.insert(expected.remove(at: from), at: to)
                cases.append((PlaylistEditing.move(from: from, to: to, in: ids)!, expected))
            }
        }
        for (edit, expected) in cases {
            let h = try await harness(raw, hidden: hidden, missing: missing)
            try await h.sync.edit(edit, playlistID: H.playlist)
            await h.connect()
            #expect(try await visible(h) == expected, "\(edit)")
            #expect(try await h.pending().isEmpty, "\(edit)")
            // Entries this account can't see are kept, each once.
            let kept = h.server.trackIDs(H.playlist)
            for song in hidden { #expect(kept.count { $0 == H.song(song) } == raw.count { $0 == song }, "\(edit)") }
            #expect(try await h.localTrackIDs() == expected)
        }
    }

    @Test func removingOneCopyTakesExactlyThatOne() async throws {
        let h = try await harness([1, 2, 1, 3])
        try await h.sync.edit(.remove(h.ref(1, 0, of: 2)), playlistID: H.playlist)
        await h.connect()
        #expect(h.server.trackIDs(H.playlist) == [2, 1, 3].map(H.song))
        #expect(h.server.writes == ["remove \(H.song(1))", "insert \(H.song(1)) 1"])
    }

    @Test func entriesWithTheirOwnIDsStillUseSingleRequests() async throws {
        let h = try await harness([1, 2, 1, 3], entryIDs: .unique)
        try await h.sync.edit(.remove(h.ref(1, 1, of: 2)), playlistID: H.playlist)
        try await h.sync.edit(.move(h.ref(3), after: nil), playlistID: H.playlist)
        await h.connect()
        #expect(h.server.trackIDs(H.playlist) == [3, 1, 2].map(H.song))
        #expect(h.server.writes.count == 2)
        #expect(h.server.writes[0].hasPrefix("remove ") && h.server.writes[1].hasPrefix("move "))
    }

    @Test func aMoveNextToADeletedSongIsDoneAsARebuild() async throws {
        // Song 7 was deleted from the library but is still linked: 12.1's Move counts it in
        // one list and not the other, and puts song 1 back where it was.
        let h = try await harness([1, 7, 2, 3], missing: [7])
        try await h.sync.edit(.move(h.ref(1), after: h.ref(2)), playlistID: H.playlist)
        await h.connect()
        #expect(try await visible(h) == [2, 1, 3].map(H.song))
        #expect(h.server.writes == ["move \(H.song(1)) 1", "remove \(H.song(1))", "insert \(H.song(1)) 1"])
        #expect(try await h.pending().isEmpty)
    }

    enum Interruption: CaseIterable, Sendable {
        /// The request never arrives.
        case before
        /// The server applies it, the answer is lost.
        case after
        /// The server applies it, reading the playlist back fails.
        case readBack
    }

    @Test(arguments: Interruption.allCases)
    func anInterruptedRebuildResumesAfterARelaunch(_ interruption: Interruption) async throws {
        let edits: [(PlaylistEdit, [Int])] = [
            (.remove(EntryRef(trackID: H.song(1), occurrence: 1, copies: 3)), [1, 2, 3, 1]),
            (.move(EntryRef(trackID: H.song(1), occurrence: 2, copies: 3), after: nil), [1, 1, 2, 1, 3]),
        ]
        for (edit, expected) in edits {
            // remove + one insert per copy that stays
            let requests = expected.count { $0 == 1 } + 1
            for step in 0..<requests {
                let h = try await harness([1, 2, 1, 3, 1])
                let passes = [FakePersonalServer.Failure](repeating: .pass, count: step)
                switch interruption {
                case .before: h.server.state.withLock { $0.failures["perform"] = passes + [.before(.timedOut)] }
                case .after: h.server.state.withLock { $0.failures["perform"] = passes + [.after(.timedOut)] }
                // Reads: the first plans it, then one after each request.
                case .readBack: h.server.state.withLock { $0.failures["playlist"] = passes + [.pass, .before(.timedOut)] }
                }
                try await h.sync.edit(edit, playlistID: H.playlist)
                await h.connect()
                let stopped = try #require(try await h.pending().first, "\(edit) step \(step)")
                #expect(stopped.state == .sent && stopped.attempt?.rebuild != nil)
                #expect(try await shown(h) == expected.map(H.song), "the target shows meanwhile")

                // The app is relaunched: a new sync over the same store.
                await h.sync.close()
                let relaunched = PersonalSync(store: h.store)
                await relaunched.setClient(h.server.client(for: H.scope))
                await relaunched.flush()
                #expect(h.server.trackIDs(H.playlist) == expected.map(H.song), "\(interruption) \(edit) step \(step)")
                #expect(try await h.pending().isEmpty)
                #expect(h.server.writes.count { $0.hasPrefix("remove") } == 1, "copies are removed once")
            }
        }
    }

    @Test func aPlaylistChangedElsewhereHalfwayIsAConflictThatSaysCopiesMayBeMissing() async throws {
        let h = try await harness([1, 2, 1, 3])
        await h.connect()
        // Right after the copies are removed, another device adds song 5.
        h.server.state.withLock { state in
            state.afterPerform = { state in
                guard state.playlists[H.playlist]?.entries.contains(where: { $0.trackID == H.song(5) }) == false else { return }
                state.playlists[H.playlist]?.entries.append(PlaylistEntryRecord(entryID: H.song(5), trackID: H.song(5)))
            }
        }
        try await h.sync.edit(.remove(h.ref(1, 1, of: 2)), playlistID: H.playlist)
        await h.sync.flush()
        #expect(try await h.pending().map(\.conflict) == [.interrupted])
        #expect(h.server.trackIDs(H.playlist) == [2, 3, 5].map(H.song), "nothing else was sent")
        #expect(try await h.localTrackIDs() == [2, 3, 5].map(H.song), "the server's version is stored and shown")
        // Try Again can't fit it either; discarding keeps the server's version.
        try await h.sync.retry(playlistID: H.playlist)
        await h.sync.flush()
        #expect(try await h.pending().map(\.conflict) == [.interrupted])
        try await h.sync.discard(playlistID: H.playlist)
        #expect(try await h.pending().isEmpty)
    }

    @Test func aCopyTheServerDidNotAddBackIsAConflictAndTryAgainFinishesIt() async throws {
        let h = try await harness([1, 2, 1, 3])
        await h.connect()
        h.server.state.withLock { $0.ignoresInserts = true }
        try await h.sync.edit(.move(h.ref(1, 1, of: 2), after: nil), playlistID: H.playlist)
        await h.sync.flush()
        #expect(try await h.pending().map(\.conflict) == [.interrupted])
        #expect(h.server.trackIDs(H.playlist) == [2, 3].map(H.song))
        h.server.state.withLock { $0.ignoresInserts = false }
        try await h.sync.retry(playlistID: H.playlist)
        await h.sync.flush()
        #expect(h.server.trackIDs(H.playlist) == [1, 1, 2, 3].map(H.song))
        #expect(try await h.pending().isEmpty)
    }
}
