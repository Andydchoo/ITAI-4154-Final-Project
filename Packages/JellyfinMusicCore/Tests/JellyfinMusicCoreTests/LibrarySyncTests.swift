import Foundation
import Testing
@testable import JellyfinMusicCore

@Suite("Library sync")
struct LibrarySyncTests {
    private let scope = LibraryScope(serverID: FakeLibraryServer.hex("sv", 1), userID: FakeLibraryServer.hex("us", 1))

    private func makeSync(_ directory: borrowing TemporaryDirectory, pageSize: Int = 5) throws -> LibrarySync {
        LibrarySync(store: try LibraryStore.open(scope, in: directory.location), pageSize: pageSize)
    }

    private func counts(_ sync: LibrarySync) async throws -> LibraryCounts {
        try await sync.store.reader.counts()
    }

    // MARK: - Pagination and dedupe

    @Test func firstSyncListsEverythingPageByPage() async throws {
        let directory = try TemporaryDirectory()
        let sync = try makeSync(directory)
        let server = FakeLibraryServer.library()

        let report = await sync.sync(.incremental, client: server)

        #expect(report.mode == .full, "no watermark yet: the first sync is always full")
        #expect(report.succeeded && report.incompleteListings.isEmpty)
        #expect(try await counts(sync) == LibraryCounts(artists: 3, albums: 6, songs: 24, playlists: 1, genres: 3))
        let trackPages = server.requests.filter { $0.endpoint == .tracks }
        #expect(trackPages.map(\.page.startIndex) == [0, 5, 10, 15, 20])
        #expect(trackPages.allSatisfy { $0.changedSince == nil && $0.page.limit == 5 })
        #expect(try await sync.store.reader.entries(inPlaylist: FakeLibraryServer.hex("pl", 0)).count == 3)
        #expect(try await sync.store.reader.albums(byArtist: FakeLibraryServer.hex("ar", 1)).count == 2)
    }

    @Test func resyncOfAnUnchangedLibraryChangesNothing() async throws {
        let directory = try TemporaryDirectory()
        let sync = try makeSync(directory)
        let server = FakeLibraryServer.library()
        _ = await sync.sync(.full, client: server)
        let before = try await counts(sync)

        let report = await sync.sync(.full, client: server)

        #expect(report.succeeded && report.changed == 0 && report.removed == 0)
        #expect(try await counts(sync) == before)
    }

    @Test func duplicatesAcrossPagesAreStoredOnce() async throws {
        let directory = try TemporaryDirectory()
        let sync = try makeSync(directory, pageSize: 4)
        let server = FakeLibraryServer.library(artists: 1, tracksPerAlbum: 4)
        // A server that repeats the last item of page 1 at the start of page 2.
        server.update { $0.tracks.insert($0.tracks[3], at: 4) }

        let report = await sync.sync(.full, client: server)

        #expect(try await counts(sync).songs == 8)
        #expect(report.incompleteListings == [.track], "9 rows but 8 IDs: inconsistent, so nothing may be removed")
    }

    // MARK: - Incremental changes

    @Test func incrementalSyncFetchesOnlyChangedItems() async throws {
        let directory = try TemporaryDirectory()
        let sync = try makeSync(directory)
        let server = FakeLibraryServer.library()
        _ = await sync.sync(.full, client: server)
        let watermark = try #require(try await sync.store.writer.syncState().watermark)
        let renamed = server.state.withLock { $0.tracks[7].id }
        server.update { $0.tracks[7].title = "Renamed Song" }
        server.touch([renamed])
        let firstRequest = server.requests.count

        let report = await sync.sync(.incremental, client: server)

        #expect(report.mode == .incremental && report.succeeded)
        let trackRequests = server.requests.dropFirst(firstRequest).filter { $0.endpoint == .tracks }
        #expect(trackRequests.first?.changedSince == watermark.addingTimeInterval(-LibrarySync.overlap))
        #expect(trackRequests.count == 2, "one page of changes plus the count check")
        #expect(trackRequests.last?.page.limit == 0)
        #expect(try await sync.store.reader.search("renamed").songs.map(\.id) == [renamed])
        #expect(report.changed == 1)
    }

    @Test func trackAddedOnTheServerAppearsAfterIncrementalSync() async throws {
        let directory = try TemporaryDirectory()
        let sync = try makeSync(directory)
        let server = FakeLibraryServer.library()
        _ = await sync.sync(.full, client: server)
        let newID = FakeLibraryServer.hex("tr", 9_999)
        server.update { $0.tracks.append(TrackRecord(id: newID, title: "Brand New", artistName: "Artist 0")) }
        server.touch([newID])
        let firstRequest = server.requests.count

        let report = await sync.sync(.incremental, client: server)

        #expect(report.succeeded && report.incompleteListings.isEmpty)
        #expect(try await counts(sync).songs == 25)
        let fullTrackPages = server.requests.dropFirst(firstRequest)
            .filter { $0.endpoint == .tracks && $0.changedSince == nil && $0.page.limit > 0 }
        #expect(fullTrackPages.isEmpty, "counts match, so no fallback to a full listing")
    }

    @Test func trackRemovedOnTheServerIsDetectedByTheCountCheck() async throws {
        let directory = try TemporaryDirectory()
        let sync = try makeSync(directory)
        let server = FakeLibraryServer.library()
        _ = await sync.sync(.full, client: server)
        let removedID = server.state.withLock { $0.tracks[5].id }
        server.update { $0.tracks.remove(at: 5) }

        let report = await sync.sync(.incremental, client: server)

        #expect(report.succeeded && report.removed == 1)
        #expect(try await counts(sync).songs == 23)
        #expect(try await sync.store.reader.search("Song").songs.allSatisfy { $0.id != removedID })
    }

    @Test func fullSyncRemovesEveryKindTheServerDropped() async throws {
        let directory = try TemporaryDirectory()
        let sync = try makeSync(directory)
        let server = FakeLibraryServer.library()
        _ = await sync.sync(.full, client: server)
        let playlistID = FakeLibraryServer.hex("pl", 0)
        server.update { state in
            let albumID = state.albums[0].id
            state.albums.removeFirst()
            state.tracks.removeAll { $0.albumID == albumID }
            state.artists.removeLast()
            state.genres.removeLast()
            state.playlists.removeAll()
            state.entries.removeAll()
        }

        let report = await sync.sync(.full, client: server)

        #expect(report.succeeded)
        #expect(try await counts(sync) == LibraryCounts(artists: 2, albums: 5, songs: 20, playlists: 0, genres: 2))
        #expect(try await sync.store.reader.entries(inPlaylist: playlistID).isEmpty)
        #expect(report.removed == 1 + 1 + 4 + 1 + 1)
    }

    // MARK: - Failures and consistency

    @Test func partialFailureKeepsSavedDataAndRemovesNothing() async throws {
        let directory = try TemporaryDirectory()
        let sync = try makeSync(directory)
        let server = FakeLibraryServer.library()
        _ = await sync.sync(.full, client: server)
        let watermark = try await sync.store.writer.syncState().watermark
        server.update { state in
            state.tracks.removeLast()
            state.tracks[0].title = "Changed On Page One"
            state.served = [:]
            state.failures[.tracks] = (afterPages: 1, error: ConnectionError.serverError(500))
        }

        let report = await sync.sync(.full, client: server)

        #expect(report.failures.map(\.kind) == [.track])
        #expect(report.firstError == .connection(.serverError(500)))
        #expect(try await counts(sync).songs == 24, "the song missing from the failed listing is kept")
        #expect(try await sync.store.reader.search("changed on page").songs.count == 1, "pages before the failure are kept")
        #expect(server.requests.contains { $0.endpoint == .playlists }, "other kinds still sync")
        #expect(try await sync.store.writer.syncState().watermark == watermark, "watermark only advances after songs synced")
    }

    @Test func aClientRefusedForAnotherAccountStopsTheRemainingKinds() async throws {
        for error in [ConnectionError.cancelled, .notCurrentAccount, .unknownServer] {
            let directory = try TemporaryDirectory()
            let sync = try makeSync(directory)
            let server = FakeLibraryServer.library()
            server.update { $0.failures[.artists] = (afterPages: 0, error: error) }

            let report = await sync.sync(.full, client: server)

            #expect(report.failures.count == 1 && report.firstError == .connection(error))
            #expect(Set(server.requests.map(\.endpoint)) == [.artists], "\(error) stops the sync")
        }
    }

    @Test func goingOfflineStopsTheRemainingKinds() async throws {
        let directory = try TemporaryDirectory()
        let sync = try makeSync(directory)
        let server = FakeLibraryServer.library()
        server.update { $0.failures[.artists] = (afterPages: 0, error: ConnectionError.offline) }

        let report = await sync.sync(.full, client: server)

        #expect(report.failures.count == 1 && report.firstError == .connection(.offline))
        #expect(Set(server.requests.map(\.endpoint)) == [.artists])
        #expect(try await counts(sync).isEmpty)
        #expect(try await sync.store.writer.syncState().watermark == nil)
    }

    @Test func listingThatChangesWhileSyncingRemovesNothing() async throws {
        let directory = try TemporaryDirectory()
        let sync = try makeSync(directory)
        let server = FakeLibraryServer.library()
        _ = await sync.sync(.full, client: server)
        // Mid-listing, the server deletes a song from an already fetched page: later pages
        // shift by one, so one song is never received.
        server.beforePage.withLock {
            $0 = { request, state in
                if request.endpoint == .tracks, request.page.startIndex == 10, state.tracks.count == 24 {
                    state.tracks.remove(at: 2)
                }
            }
        }

        let first = await sync.sync(.full, client: server)
        #expect(first.incompleteListings.contains(.track))
        #expect(first.removed == 0)
        #expect(try await counts(sync).songs == 24)

        server.beforePage.withLock { $0 = nil }
        let second = await sync.sync(.full, client: server)
        #expect(second.incompleteListings.isEmpty && second.removed == 1)
        #expect(try await counts(sync).songs == 23)
    }

    @Test func undecodableItemsPreventRemoval() async throws {
        let directory = try TemporaryDirectory()
        let sync = try makeSync(directory)
        let server = FakeLibraryServer.library()
        _ = await sync.sync(.full, client: server)
        server.update { $0.skippedPerPage[.tracks] = 1 }

        let report = await sync.sync(.full, client: server)

        #expect(report.skippedItems == 5 && report.incompleteListings == [.track] && report.removed == 0)
        #expect(try await counts(sync).songs == 24)
    }

    @Test func playlistChangesReplaceItsEntries() async throws {
        let directory = try TemporaryDirectory()
        let sync = try makeSync(directory, pageSize: 2)
        let server = FakeLibraryServer.library()
        _ = await sync.sync(.full, client: server)
        let playlistID = FakeLibraryServer.hex("pl", 0)
        server.update { state in
            let tracks = state.tracks
            state.entries[playlistID] = [9, 3, 9].enumerated().map {
                PlaylistEntryRecord(entryID: "new-\($0.offset)", trackID: tracks[$0.element].id)
            }
        }

        _ = await sync.sync(.incremental, client: server)

        let entries = try await sync.store.reader.entries(inPlaylist: playlistID)
        let expected = server.state.withLock { state in [9, 3, 9].map { state.tracks[$0].id } }
        #expect(entries.map(\.track.id) == expected)
    }

    // MARK: - Concurrency

    @Test func concurrentRequestsJoinTheRunningSync() async throws {
        let directory = try TemporaryDirectory()
        let sync = try makeSync(directory, pageSize: 100)
        let server = FakeLibraryServer.library()
        _ = await sync.sync(.full, client: server)
        server.latency.withLock { $0 = .milliseconds(20) }
        let before = server.requests.count

        async let first = sync.sync(.incremental, client: server)
        try await Task.sleep(for: .milliseconds(5))
        async let second = sync.sync(.incremental, client: server)
        let reports = await [first, second]

        #expect(reports[0] == reports[1])
        let perSync = server.requests.count - before
        _ = await sync.sync(.incremental, client: server)
        #expect(server.requests.count - before == perSync * 2, "the joined call made no requests of its own")
    }

    @Test func fullRequestDuringIncrementalSyncRunsAFullSyncAfterwards() async throws {
        let directory = try TemporaryDirectory()
        let sync = try makeSync(directory, pageSize: 100)
        let server = FakeLibraryServer.library()
        _ = await sync.sync(.full, client: server)
        server.latency.withLock { $0 = .milliseconds(20) }

        async let incremental = sync.sync(.incremental, client: server)
        try await Task.sleep(for: .milliseconds(5))
        async let full = sync.sync(.full, client: server)

        #expect(await incremental.mode == .incremental)
        #expect(await full.mode == .full)
    }

    @Test func cancellingKeepsWhatWasWritten() async throws {
        let directory = try TemporaryDirectory()
        let sync = try makeSync(directory, pageSize: 2)
        let server = FakeLibraryServer.library()
        server.latency.withLock { $0 = .milliseconds(10) }

        async let report = sync.sync(.full, client: server)
        // Cancel once the song listing has started (12 pages of 10 ms).
        while !server.requests.contains(where: { $0.endpoint == .tracks && $0.page.startIndex >= 4 }) {
            try await Task.sleep(for: .milliseconds(1))
        }
        await sync.cancel()

        #expect(await report.wasCancelled)
        let counts = try await counts(sync)
        #expect(counts.artists == 3 && counts.albums == 6, "kinds finished before cancelling are kept")
        #expect(counts.songs > 0 && counts.songs < 24, "pages written before cancelling are kept: \(counts.songs)")
        #expect(!server.requests.contains { $0.endpoint == .playlists })
        #expect(try await sync.store.writer.syncState().watermark == nil)
    }

    // MARK: - Watermark and isolation

    @Test func watermarkIsTheServerClock() async throws {
        let directory = try TemporaryDirectory()
        let sync = try makeSync(directory)
        let server = FakeLibraryServer.library()
        let serverClock = server.state.withLock { $0.clock }

        _ = await sync.sync(.full, client: server)

        let state = try await sync.store.writer.syncState()
        #expect(state.watermark == serverClock)
        #expect(state.lastFullSync != nil && state.lastSync != nil)
    }

    @Test func eachAccountsSyncWritesOnlyItsOwnStore() async throws {
        let directory = try TemporaryDirectory()
        let otherScope = LibraryScope(serverID: FakeLibraryServer.hex("sv", 2), userID: FakeLibraryServer.hex("us", 1))
        let a = LibrarySync(store: try LibraryStore.open(scope, in: directory.location), pageSize: 5)
        let b = LibrarySync(store: try LibraryStore.open(otherScope, in: directory.location), pageSize: 5)

        _ = await a.sync(.full, client: FakeLibraryServer.library(artists: 3))
        _ = await b.sync(.full, client: FakeLibraryServer.library(artists: 1))

        #expect(try await counts(a).songs == 24)
        #expect(try await counts(b).songs == 8)
    }
}
