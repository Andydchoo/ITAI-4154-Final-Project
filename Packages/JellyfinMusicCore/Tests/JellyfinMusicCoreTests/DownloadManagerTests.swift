import Foundation
import Testing
@testable import JellyfinMusicCore

@Suite("Download manager", .serialized)
struct DownloadManagerTests {
    typealias H = DownloadHarness
    let album = DownloadCollection(kind: .album, itemID: H.album)
    let playlist = DownloadCollection(kind: .playlist, itemID: H.playlist)

    private func downloaded(_ h: H, _ ids: [String], partition: DownloadPartition = .pinned) async throws {
        try await h.eventually("downloaded \(ids.count)") {
            let snapshot = try await h.snapshot()
            return ids.allSatisfy { id in
                snapshot.files[id].map { DownloadLocation.partition(of: $0) == partition } ?? false
            }
        }
    }

    private func job(_ h: H, _ id: String, _ partition: DownloadPartition = .pinned) async throws -> DownloadItem? {
        try await h.snapshot().jobs.first { $0.track.id == id && $0.partition == partition }
    }

    // MARK: - Downloading

    /// A second album pinned while the artwork pass is busy (here it waits for the first
    /// album's artwork) still gets its artwork: the request made meanwhile isn't dropped.
    /// Found in Phase 25 by a full run in which `DownloadsModelTests` timed out on "artwork":
    /// a pass that had just ended, but not yet cleared its task, swallowed the next request.
    @Test func artworkAskedForWhileAPassRunsIsFetchedAfterIt() async throws {
        let h = try H()
        try await h.seed()
        let second = H.id("al", 2)
        try await h.store.writer.upsert([AlbumRecord(id: second, title: "Second", artistName: "Artist", imageTag: "tag2")])
        try await h.store.writer.upsert([TrackRecord(
            id: H.track(7), title: "Song 7", artistName: "Artist", albumID: second, albumTitle: "Second",
            trackNumber: 1, discNumber: 1, duration: 180, imageTag: "tag2", container: "flac"
        )])
        h.transport.script(H.album, [.hang])
        let manager = try await h.started()
        // The pass a new source starts has nothing to fetch; let it end first.
        await manager.idle()
        try await manager.download(album)
        await h.eventually("the first album's artwork is being fetched") { h.transport.hangingKeys.contains { $0.hasPrefix("art-") } }
        try #require(h.transport.hangingKeys.contains { $0.hasPrefix("art-") })
        try await manager.download(DownloadCollection(kind: .album, itemID: second))
        h.transport.release(H.album)
        await manager.idle()

        let snapshot = try await h.snapshot()
        #expect(snapshot.artwork[H.album] != nil)
        #expect(snapshot.artwork[second] != nil, "the second album's artwork was never asked for")
        #expect(h.transport.requests.filter { $0.key.hasPrefix("art-") }.count == 2)
    }

    @Test func theSnapshotIsEmptyOnlyWithNothingDownloadedCachedOrWaiting() async throws {
        #expect(DownloadsSnapshot().isEmpty)
        let track = Track(id: H.track(1), title: "", artistName: "", albumID: nil, albumTitle: nil, trackNumber: nil, discNumber: nil, duration: nil)
        var snapshot = DownloadsSnapshot()
        snapshot.songs = [track]
        #expect(!snapshot.isEmpty)
        snapshot = DownloadsSnapshot()
        snapshot.albums = [Album(id: H.album, title: "Album", artistName: "Artist", year: nil, trackCount: nil, dateAdded: nil)]
        #expect(!snapshot.isEmpty)
        snapshot = DownloadsSnapshot()
        snapshot.playlists = [Playlist(id: H.playlist, name: "Mix", trackCount: 2, imageTag: nil)]
        #expect(!snapshot.isEmpty)
        // What isn't listed doesn't count.
        snapshot = DownloadsSnapshot()
        snapshot.pinnedTrackIDs = [H.track(1)]
        snapshot.files = [H.track(1): "Pinned/x"]
        #expect(snapshot.isEmpty)

        // A song that only waits (no network for it yet) is listed: not empty.
        let h = try H()
        try await h.seed()
        h.settings.downloadsUseCellular = false
        let manager = try await h.started(network: .metered)
        try await manager.download(DownloadCollection(kind: .song, itemID: H.track(5)))
        let waiting = try await h.snapshot()
        #expect(waiting.songs.isEmpty || !waiting.jobs.isEmpty)
        #expect(!waiting.isEmpty)
    }

    /// The Downloads screen's selection rules (Phase 29).
    @Test func whatCanBeChosenForRemovalAndWhatASelectionIs() {
        let song = DownloadCollection(kind: .song, itemID: H.track(6))
        func track(_ n: Int) -> Track {
            Track(id: H.track(n), title: "", artistName: "", albumID: nil, albumTitle: nil, trackNumber: nil, discNumber: nil, duration: nil)
        }
        var snapshot = DownloadsSnapshot()
        snapshot.collections = [album, playlist, song]
        snapshot.songs = [track(1), track(2), track(6)]
        snapshot.cached = [DownloadItem(track: track(5), partition: .cache, status: .downloaded, byteCount: 10, quality: .aac256)]

        // A song that came with an album or playlist has no download of its own.
        #expect(snapshot.isDownloadedOnItsOwn(H.track(6)))
        #expect(!snapshot.isDownloadedOnItsOwn(H.track(1)))
        #expect(!snapshot.isDownloadedOnItsOwn(H.track(5)), "cached, not downloaded")
        #expect(snapshot.removableItems == [.collection(album), .collection(playlist), .collection(song), .cachedSong(H.track(5))])
        // The Songs list shows only songs downloaded on their own (the user's choice, round 1).
        #expect(snapshot.songsDownloadedOnTheirOwn.map(\.id) == [H.track(6)])
        #expect(snapshot.songs.count == 3, "every downloaded song is still known (storage, offline marks)")

        // A selection keeps only what is still there (a cached song can be evicted meanwhile).
        let chosen: Set<DownloadRemoval.Item> = [.collection(album), .cachedSong(H.track(5)), .cachedSong(H.track(4)),
                                                 .collection(DownloadCollection(kind: .song, itemID: H.track(1)))]
        #expect(chosen.intersection(snapshot.removableItems) == [.collection(album), .cachedSong(H.track(5))])

        let removal = DownloadRemoval([.collection(album), .collection(song), .cachedSong(H.track(5))])
        #expect(removal == DownloadRemoval(collections: [album, song], cachedSongs: [H.track(5)]))
        #expect(removal.count == 3 && !removal.isEmpty)
        #expect(removal.kind == .mixed)
        #expect(DownloadRemoval(collections: [album]).kind == .downloads)
        #expect(DownloadRemoval(cachedSongs: [H.track(5)]).kind == .cachedSongs)
        #expect(DownloadRemoval().kind == nil && DownloadRemoval().isEmpty)
    }

    @Test func anAlbumIsDownloadedVerifiedAndCommittedAtomically() async throws {
        let h = try H()
        try await h.seed()
        h.transport.script(H.track(4), [.file(FakeDownloadTransport.m4a, contentType: "audio/mp4")])
        let manager = try await h.started()
        try await manager.download(album)
        let ids = (1...4).map(H.track)
        try await downloaded(h, ids)
        await manager.idle()

        let snapshot = try await h.snapshot()
        #expect(snapshot.albums.map(\.id) == [H.album])
        #expect(snapshot.songs.count == 4)
        #expect(snapshot.jobs.isEmpty)
        #expect(snapshot.progress[album] == CollectionProgress(total: 4, downloaded: 4, failed: 0))
        #expect(snapshot.usage.pinnedSongs == 4)
        for id in ids {
            let path = try #require(snapshot.files[id])
            // Relative, ID-derived, in Pinned of this account.
            #expect(path.hasPrefix("Pinned/\(h.scope.serverID)/\(h.scope.userID)/\(id)."))
            #expect(!path.hasPrefix("/"))
            #expect(h.exists(h.location.resolve(path)))
        }
        // The Ogg song was transcoded to a single M4A file; the FLACs came as originals.
        #expect(snapshot.files[H.track(4)]?.hasSuffix(".m4a") == true)
        #expect(snapshot.files[H.track(1)]?.hasSuffix(".flac") == true)
        #expect(h.transport.requests(for: H.track(4)).first?.request.url?.lastPathComponent == "stream.m4a")
        #expect(h.transport.requests(for: H.track(1)).first?.request.url?.lastPathComponent == "stream")
        // Every committed file went through verification, staging is empty.
        #expect(h.verifier.verified.count == 4)
        let staging = try FileManager.default.contentsOfDirectory(atPath: h.location.stagingDirectory.path(percentEncoded: false))
        #expect(staging.isEmpty)
        // No token or absolute path ends up in the database.
        let database = h.directory.location.databaseURL(for: h.scope)
        let dump = ["", "-wal"].map { suffix in
            (try? Data(contentsOf: URL(filePath: database.path(percentEncoded: false) + suffix))) ?? Data()
        }.map { String(decoding: $0, as: UTF8.self) }.joined()
        #expect(!dump.contains("secret"))
        #expect(!dump.contains(h.directory.url.path(percentEncoded: false)))
    }

    @Test func manualDownloadsUseTheDownloadQualityAndCellularSetting() async throws {
        let h = try H()
        try await h.seed()
        h.settings.downloadQuality = .aac128
        h.settings.downloadsUseCellular = false
        let manager = try await h.started(network: .metered)
        try await manager.download(DownloadCollection(kind: .song, itemID: H.track(1)))
        try await Task.sleep(for: .milliseconds(50))
        #expect(h.transport.requests.isEmpty, "no manual downloads (or their artwork) over cellular when switched off")
        await manager.setNetwork(.unmetered)
        try await downloaded(h, [H.track(1)])
        let request = try #require(h.transport.requests(for: H.track(1)).first)
        #expect(request.request.url?.lastPathComponent == "stream.m4a")
        #expect(request.allowsMeteredNetwork == false)
        #expect(try await h.snapshot().files[H.track(1)]?.hasSuffix(".flac") == true, "extension follows the bytes received")
    }

    // MARK: - Interruptions, retries, relaunch

    @Test func anInterruptedTransferIsRetriedAndCompletes() async throws {
        let h = try H()
        try await h.seed()
        h.transport.script(H.track(1), [.error(.networkConnectionLost), .file(FakeDownloadTransport.flac)])
        let manager = try await h.started()
        try await manager.download(DownloadCollection(kind: .song, itemID: H.track(1)))
        try await downloaded(h, [H.track(1)])
        #expect(h.transport.requests(for: H.track(1)).count == 2)
    }

    @Test func transientFailuresBackOffThenFailAndCanBeRetried() async throws {
        let h = try H()
        try await h.seed()
        h.transport.script(H.track(1), [.error(.timedOut), .error(.timedOut), .error(.timedOut), .file(FakeDownloadTransport.flac)])
        let manager = try await h.started()
        try await manager.download(DownloadCollection(kind: .song, itemID: H.track(1)))
        try await h.eventually("failed") { try await job(h, H.track(1))?.status == .failed(.network) }
        // Two retries (retryDelays.count) after the first attempt, then it waits for the user.
        #expect(h.transport.requests(for: H.track(1)).count == 3)
        try await Task.sleep(for: .milliseconds(60))
        #expect(h.transport.requests(for: H.track(1)).count == 3)
        #expect(try await h.snapshot().progress[DownloadCollection(kind: .song, itemID: H.track(1))]?.failed == 1)

        try await manager.retryFailed()
        try await downloaded(h, [H.track(1)])
        #expect(h.transport.requests(for: H.track(1)).count == 4)
    }

    @Test func aRelaunchResumesQueuedAndInterruptedJobs() async throws {
        let h = try H()
        try await h.seed()
        h.transport.script(H.track(1), [.hang, .file(FakeDownloadTransport.flac)])
        h.transport.script(H.track(2), [.hang, .file(FakeDownloadTransport.flac)])
        let first = try await h.started { $0.maxConcurrentTransfers = 2 }
        try await first.download(album)
        await h.eventually("two transfers running") { h.transport.hangingKeys.count == 2 }
        // A partial file the killed process left in staging.
        let partial = h.location.stagingDirectory.appending(path: DownloadKey.make(.pinned, h.scope, trackID: H.track(1)) + ".download")
        try Data("fLaC partial".utf8).write(to: partial)
        // The app is killed: the manager goes away mid-transfer.
        await first.close()
        #expect(try await h.snapshot().jobs.count == 4, "jobs stay queued in the database")

        let second = try h.manager()
        let report = try await second.start(settings: h.settings, network: .unmetered)
        #expect(report.deletedStaging >= 1)
        #expect(!FileManager.default.fileExists(atPath: partial.path(percentEncoded: false)))
        await second.setSource(FakeDownloadSource())
        try await downloaded(h, (1...4).map(H.track))
    }

    @Test func offlineJobsWaitWithoutUsingAttempts() async throws {
        let h = try H()
        try await h.seed()
        let manager = try await h.started(network: .offline)
        try await manager.download(DownloadCollection(kind: .song, itemID: H.track(5)))
        try await Task.sleep(for: .milliseconds(40))
        #expect(h.transport.requests.isEmpty)
        // The network says "up" but the device isn't connected yet.
        h.transport.script(H.track(5), [.error(.notConnectedToInternet), .file(FakeDownloadTransport.flac)])
        await manager.setNetwork(.unmetered)
        await h.eventually { h.transport.requests.count == 1 }
        #expect(try await job(h, H.track(5))?.status == .queued)
        await manager.setNetwork(.offline)
        await manager.setNetwork(.unmetered)
        try await downloaded(h, [H.track(5)])
    }

    @Test func noSourceMeansNoTransfers() async throws {
        let h = try H()
        try await h.seed()
        let manager = try h.manager()
        try await manager.start(settings: h.settings, network: .unmetered)
        try await manager.download(album)
        try await Task.sleep(for: .milliseconds(30))
        #expect(h.transport.requests.isEmpty)
        await manager.setSource(FakeDownloadSource())
        try await downloaded(h, (1...4).map(H.track))
    }

    // MARK: - Responses that must not be committed

    @Test func hlsResponsesAreRejected() async throws {
        let h = try H()
        try await h.seed()
        h.transport.script(H.track(1), [.file(Data("#EXTM3U\n#EXT-X-VERSION:3\nmain.m3u8\n".utf8), contentType: "audio/mp4")])
        h.transport.script(H.track(2), [.file(FakeDownloadTransport.m4a, contentType: "application/vnd.apple.mpegurl")])
        h.verifier.fail(H.track(3), [.hlsPlaylist])
        let manager = try await h.started()
        try await manager.download(album)
        for n in 1...3 {
            try await h.eventually("song \(n) failed") { try await job(h, H.track(n))?.status == .failed(.hlsResponse) }
            #expect(h.transport.requests(for: H.track(n)).count == 1, "not retried")
        }
        try await downloaded(h, [H.track(4)])
        await manager.idle()
        let snapshot = try await h.snapshot()
        #expect(snapshot.files[H.track(1)] == nil && snapshot.files[H.track(2)] == nil && snapshot.files[H.track(3)] == nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: h.location.stagingDirectory.path(percentEncoded: false)).isEmpty)
        #expect(h.location.files(in: .pinned, scope: h.scope).filter { !$0.contains("/Artwork/") }.count == 1)
    }

    @Test func httpErrorsAndRedirectsFailWithTheRightReason() async throws {
        let h = try H()
        try await h.seed()
        h.transport.script(H.track(1), [.file(Data("not found".utf8), status: 404)])
        h.transport.script(H.track(2), [.file(Data(), status: 302)])
        h.transport.script(H.track(3), [.file(Data("<html>".utf8), contentType: "text/html", status: 200)])
        let manager = try await h.started()
        try await manager.download(DownloadCollection(kind: .song, itemID: H.track(1)))
        try await manager.download(DownloadCollection(kind: .song, itemID: H.track(2)))
        try await manager.download(DownloadCollection(kind: .song, itemID: H.track(3)))
        try await h.eventually { try await job(h, H.track(1))?.status == .failed(.notFound) }
        try await h.eventually { try await job(h, H.track(2))?.status == .failed(.redirected) }
        try await h.eventually { try await job(h, H.track(3))?.status == .failed(.verification) }
        #expect(h.transport.requests(for: H.track(1)).count == 1)
    }

    @Test func anExpiredSessionStopsAllTransfersUntilANewConnection() async throws {
        let h = try H()
        try await h.seed()
        h.transport.script(H.track(1), [.file(Data(), status: 401), .file(FakeDownloadTransport.flac)])
        let manager = try await h.started { $0.maxConcurrentTransfers = 1 }
        try await manager.download(album)
        await h.eventually { h.transport.audioRequests.count == 1 }
        try await Task.sleep(for: .milliseconds(40))
        #expect(h.transport.audioRequests.count == 1, "no further requests with a rejected token")
        #expect(try await job(h, H.track(1))?.status == .queued)
        await manager.setSource(FakeDownloadSource())
        try await downloaded(h, (1...4).map(H.track))
    }

    @Test func anOriginalThatFailsVerificationIsFetchedAsATranscode() async throws {
        let h = try H()
        try await h.seed()
        h.verifier.fail(H.track(1), [.undecodable])
        h.transport.script(H.track(1), [.file(FakeDownloadTransport.flac), .file(FakeDownloadTransport.m4a, contentType: "audio/mp4")])
        let manager = try await h.started()
        try await manager.download(DownloadCollection(kind: .song, itemID: H.track(1)))
        try await downloaded(h, [H.track(1)])
        let requests = h.transport.requests(for: H.track(1))
        #expect(requests.map { $0.request.url?.lastPathComponent } == ["stream", "stream.m4a"])
        #expect(try await h.snapshot().files[H.track(1)]?.hasSuffix(".m4a") == true)
    }

    // MARK: - Removing

    @Test func removingACollectionDeletesOnlySongsNothingElsePins() async throws {
        let h = try H()
        try await h.seed()
        let manager = try await h.started()
        try await manager.download(album)
        try await manager.download(playlist)
        try await downloaded(h, (1...5).map(H.track))
        let shared = try await h.fileURL(H.track(2), .pinned)
        let albumOnly = try await h.fileURL(H.track(1), .pinned)

        try await manager.remove(album)
        var snapshot = try await h.snapshot()
        #expect(snapshot.albums.isEmpty)
        #expect(Set(snapshot.songs.map(\.id)) == [H.track(2), H.track(5)])
        #expect(h.exists(shared), "still in the playlist")
        #expect(!h.exists(albumOnly))

        try await manager.remove(playlist)
        snapshot = try await h.snapshot()
        #expect(snapshot.songs.isEmpty && snapshot.files.isEmpty)
        #expect(!h.exists(shared))
        #expect(h.location.files(in: .pinned, scope: h.scope).filter { !$0.contains("/Artwork/") }.isEmpty)
    }

    // MARK: - Removing a selection in one command (Phase 29)

    /// The album (songs 1–4), the playlist (songs 2 and 5) and song 6 downloaded on its own.
    private func everythingDownloaded(_ h: H) async throws -> DownloadManager {
        let manager = try await h.started()
        try await manager.download(album)
        try await manager.download(playlist)
        try await manager.download(DownloadCollection(kind: .song, itemID: H.track(6)))
        try await downloaded(h, (1...6).map(H.track))
        await manager.idle()
        return manager
    }

    @Test func aSelectionIsRemovedInOneCommandAndASongSomethingUnselectedPinsKeepsItsFile() async throws {
        let h = try H()
        try await h.seed()
        let manager = try await everythingDownloaded(h)
        let files = try await (1...6).asyncMap { try await h.fileURL(H.track($0), .pinned) }
        let song = DownloadCollection(kind: .song, itemID: H.track(6))

        try await manager.remove(DownloadRemoval(collections: [album, song]))
        let snapshot = try await h.snapshot()
        #expect(snapshot.collections == [playlist])
        #expect(snapshot.albums.isEmpty && snapshot.playlists.map(\.id) == [H.playlist])
        #expect(Set(snapshot.songs.map(\.id)) == [H.track(2), H.track(5)], "the playlist's songs stay")
        #expect(snapshot.pinnedTrackIDs == [H.track(2), H.track(5)])
        #expect(h.exists(files[1]), "song 2 is in the album and in the playlist that wasn't selected")
        #expect(h.exists(files[4]))
        for index in [0, 2, 3, 5] {
            #expect(!h.exists(files[index]), "song \(index + 1) lost its last pin")
        }
        #expect(snapshot.usage.pinnedSongs == 2)
        #expect(snapshot.jobs.isEmpty)
        // Song 2 still needs its album's artwork; nothing is downloaded again.
        await manager.idle()
        #expect(try await h.snapshot().artwork[H.album] != nil)
        #expect(h.transport.audioRequests.count == 6)

        // With the playlist gone too, nothing needs the artwork any more.
        try await manager.remove(DownloadRemoval(collections: [playlist]))
        await manager.idle()
        let empty = try await h.snapshot()
        #expect(empty.artwork.isEmpty && empty.files.isEmpty && empty.collections.isEmpty)
    }

    @Test func theEstimateCountsOnlyTheFilesARemovalReallyDeletes() async throws {
        let h = try H()
        try await h.seed()
        // Song 1 is larger than the others, so a wrong song in the sum shows.
        h.transport.script(H.track(1), [.file(FakeDownloadTransport.flac + Data(repeating: 0, count: 5_000))])
        let manager = try await everythingDownloaded(h)
        let song = DownloadCollection(kind: .song, itemID: H.track(6))
        let size = Int64(FakeDownloadTransport.flac.count)
        let ogg = Int64(FakeDownloadTransport.flac.count)   // song 4 arrives as the same test bytes

        // The album alone: songs 1, 3 and 4 go, song 2 stays for the playlist.
        #expect(try await manager.estimate(DownloadRemoval(collections: [album])) == RemovalEstimate(songs: 3, bytes: size + 5_000 + size + ogg))
        // The playlist alone: only song 5 goes.
        #expect(try await manager.estimate(DownloadRemoval(collections: [playlist])) == RemovalEstimate(songs: 1, bytes: size))
        // Album and playlist together: song 2 goes too.
        let both = DownloadRemoval(collections: [album, playlist, song])
        let estimate = try await manager.estimate(both)
        #expect(estimate.songs == 6)
        // Nothing selected, or something that isn't downloaded: nothing.
        #expect(try await manager.estimate(DownloadRemoval()) == RemovalEstimate(songs: 0, bytes: 0))
        #expect(try await manager.estimate(DownloadRemoval(collections: [DownloadCollection(kind: .song, itemID: H.track(1))]))
                == RemovalEstimate(songs: 0, bytes: 0), "song 1 came with the album; it has no download of its own")

        // The estimate changed nothing, and it is what the removal then frees.
        let before = try await h.snapshot()
        #expect(before.collections.count == 3 && before.usage.pinnedSongs == 6)
        try await manager.remove(both)
        let after = try await h.snapshot()
        #expect(before.usage.pinnedAudio - after.usage.pinnedAudio == estimate.bytes)
        #expect(after.usage.pinnedSongs == 0 && after.files.isEmpty)
    }

    @Test func downloadsAndCachedSongsAreRemovedTogether() async throws {
        let h = try H()
        try await h.seed()
        let manager = try await h.started()
        try await manager.download(album)
        try await downloaded(h, (1...4).map(H.track))
        for id in [H.track(5), H.track(6)] {
            for _ in 0..<3 {
                let event = ListenEvent(trackID: id, kind: .meaningful, date: h.now, heardAll: true)
                try await h.store.writer.recordListen(event, reportPlay: false)
            }
        }
        await manager.evaluateSmartCacheNow()
        try await downloaded(h, [H.track(5), H.track(6)], partition: .cache)
        await manager.idle()
        let cached = try await h.fileURL(H.track(5), .cache)
        let cachedSize = try #require(try await h.snapshot().cached.first { $0.track.id == H.track(5) }?.byteCount)

        let removal = DownloadRemoval(collections: [album], cachedSongs: [H.track(5)])
        let estimate = try await manager.estimate(removal)
        #expect(estimate.songs == 5)
        let before = try await h.snapshot().usage
        try await manager.remove(removal)
        await manager.idle()
        await manager.evaluateSmartCacheNow()
        await manager.idle()

        let snapshot = try await h.snapshot()
        #expect(snapshot.albums.isEmpty && snapshot.songs.isEmpty)
        #expect(snapshot.cached.map(\.track.id) == [H.track(6)], "song 5 is out of Smart Cache and stays out")
        #expect(!h.exists(cached))
        #expect(snapshot.jobs.isEmpty)
        #expect(before.pinnedAudio + before.cachedAudio - snapshot.usage.pinnedAudio - snapshot.usage.cachedAudio == estimate.bytes)
        #expect(before.cachedAudio - snapshot.usage.cachedAudio == cachedSize)
        let db = try DownloadDatabase(url: h.directory.location.databaseURL(for: h.scope))
        #expect(Set(try db.smartCacheRemovals().keys) == [H.track(5)])
    }

    @Test func aRemovalThatFailsHalfwayChangesNothing() async throws {
        let h = try H()
        try await h.seed()
        let manager = try await everythingDownloaded(h)
        let files = try await (1...6).asyncMap { try await h.fileURL(H.track($0), .pinned) }
        let song = DownloadCollection(kind: .song, itemID: H.track(6))
        let before = try await h.snapshot()
        // The database refuses to delete the playlist: the removal fails after the album's rows.
        let other = try SQLiteConnection(url: h.directory.location.databaseURL(for: h.scope))
        try other.execute("""
            CREATE TRIGGER refuse_playlist BEFORE DELETE ON download_collection WHEN old.kind = 'playlist'
            BEGIN SELECT RAISE(ABORT, 'refused for the test'); END;
            """)

        let removal = DownloadRemoval(collections: [album, playlist, song])
        await #expect(throws: (any Error).self) { try await manager.remove(removal) }
        let unchanged = try await h.snapshot()
        #expect(unchanged.collections == before.collections)
        #expect(unchanged.pinnedTrackIDs == before.pinnedTrackIDs)
        #expect(unchanged.files == before.files)
        #expect(unchanged.usage == before.usage)
        #expect(files.allSatisfy(h.exists), "no file may go when the rows stay")

        try other.execute("DROP TRIGGER refuse_playlist")
        try await manager.remove(removal)
        let after = try await h.snapshot()
        #expect(after.collections.isEmpty && after.files.isEmpty)
        #expect(!files.contains(where: h.exists))
    }

    @Test func removingDuringATransferCancelsIt() async throws {
        let h = try H()
        try await h.seed()
        h.transport.script(H.track(5), [.hang])
        let manager = try await h.started()
        let song = DownloadCollection(kind: .song, itemID: H.track(5))
        try await manager.download(song)
        await h.eventually { !h.transport.hangingKeys.isEmpty }
        try await manager.remove(song)
        await h.eventually("cancelled") { !h.transport.cancelled.isEmpty }
        await manager.idle()
        #expect(try await h.snapshot().files.isEmpty)
        #expect(try await h.snapshot().jobs.isEmpty)
    }

    @Test func aCancelledTransferThatEndsLateDoesNotDisturbTheNextOne() async throws {
        let h = try H()
        try await h.seed()
        // 1st transfer ignores cancellation until released; the 2nd waits until released.
        h.transport.script(H.track(5), [.hold, .hang])
        let manager = try await h.started()
        let song = DownloadCollection(kind: .song, itemID: H.track(5))
        try await manager.download(song)
        await h.eventually("first transfer") { h.transport.heldCount == 1 }
        try await manager.remove(song)
        try await manager.download(song)
        await h.eventually("second transfer") { !h.transport.hangingKeys.isEmpty }

        // The removed transfer ends late: it must not drop the running one, or the queue
        // would start the same song a third time.
        h.transport.releaseHeld()
        let deadline = ContinuousClock.now + .milliseconds(500)
        while ContinuousClock.now < deadline, h.transport.requests(for: H.track(5)).count < 3 {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(h.transport.requests(for: H.track(5)).count == 2)

        h.transport.release(H.track(5))
        try await downloaded(h, [H.track(5)])
        await manager.idle()
        #expect(h.transport.requests(for: H.track(5)).count == 2)
        #expect(try await h.snapshot().jobs.isEmpty)
    }

    @Test func downloadedPlaylistsFollowServerChangesButKeepRemovedSongs() async throws {
        let h = try H()
        try await h.seed()
        let manager = try await h.started()
        try await manager.download(playlist)
        try await manager.download(album)
        try await downloaded(h, [H.track(1), H.track(2), H.track(3), H.track(4), H.track(5)])

        // The server removed song 3 entirely (a complete full listing without it).
        try await h.store.writer.beginListing(.track)
        try await h.store.writer.upsert(try await h.store.reader.songs(offset: 0, limit: 100).filter { $0.id != H.track(3) }.map {
            TrackRecord(id: $0.id, title: $0.title, artistName: $0.artistName, albumID: $0.albumID, albumTitle: $0.albumTitle,
                        trackNumber: $0.trackNumber, discNumber: $0.discNumber, duration: $0.duration?.timeInterval,
                        imageTag: $0.imageTag, container: $0.container)
        }, markSeen: true)
        try await h.store.writer.removeUnseen(.track)
        // The playlist on the server now has songs 2 and 6 (5 was taken out).
        try await h.store.writer.replaceEntries(ofPlaylist: H.playlist, with: [
            PlaylistEntryRecord(entryID: H.id("pe", 1), trackID: H.track(2)),
            PlaylistEntryRecord(entryID: H.id("pe", 3), trackID: H.track(6)),
        ])
        try await manager.refreshCollections()
        try await downloaded(h, [H.track(6)])
        let snapshot = try await h.snapshot()
        #expect(snapshot.files[H.track(5)] == nil, "taken out of the playlist: unpinned and deleted")
        #expect(snapshot.files[H.track(3)] != nil, "removed from the server: kept (retained)")
        #expect(snapshot.songs.contains { $0.id == H.track(3) })
    }

    // MARK: - Reconciliation

    @Test func launchReconciliationRepairsMissingAndOrphanFiles() async throws {
        let h = try H()
        try await h.seed()
        let manager = try await h.started()
        try await manager.download(album)
        try await downloaded(h, (1...4).map(H.track))
        await manager.idle()
        await manager.close()

        // Damage: a pinned file deleted, orphans in both partitions, a cache row without file.
        try FileManager.default.removeItem(at: try #require(try await h.fileURL(H.track(1), .pinned)))
        let cacheDir = h.location.baseDirectory.appending(path: DownloadLocation.scopePrefix(.cache, h.scope))
        let pinnedDir = h.location.baseDirectory.appending(path: DownloadLocation.scopePrefix(.pinned, h.scope))
        try FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        let cacheOrphan = cacheDir.appending(path: "\(H.track(6)).m4a")
        try Data("x".utf8).write(to: cacheOrphan)
        let unknownPinned = pinnedDir.appending(path: "\(H.id("zz", 9)).flac")
        try Data("keep me".utf8).write(to: unknownPinned)
        let knownPinned = pinnedDir.appending(path: "\(H.track(6)).mp3")
        try Data("ID3".utf8).write(to: knownPinned)
        let db = try DownloadDatabase(url: h.directory.location.databaseURL(for: h.scope))
        try db.commitFile(DownloadedFile(trackID: H.track(5), partition: .cache,
                                         relativePath: "SmartCache/\(h.scope.serverID)/\(h.scope.userID)/\(H.track(5)).m4a",
                                         byteCount: 10, quality: .aac256, duration: 240, completedAt: .now))

        let relaunched = try h.manager()
        let report = try await relaunched.start(settings: h.settings, network: .unmetered)
        #expect(report.missingPinned == 1)
        #expect(report.missingCached == 1)
        #expect(report.deletedCacheOrphans == 1)
        #expect(report.keptUnknownPinned == 1)
        #expect(report.adoptedPinned == 1)
        #expect(!h.exists(cacheOrphan), "SmartCache orphans are deleted")
        #expect(h.exists(unknownPinned), "Pinned files are never deleted by reconciliation")
        var snapshot = try await h.snapshot()
        #expect(snapshot.files[H.track(6)]?.hasPrefix("Pinned/") == true, "a known song's pinned file is registered again")
        #expect(snapshot.collections.contains(DownloadCollection(kind: .song, itemID: H.track(6))))
        #expect(snapshot.files[H.track(1)] == nil)
        #expect(snapshot.jobs.contains { $0.track.id == H.track(1) && $0.partition == .pinned }, "missing pinned file: retryable")
        // With a connection it comes back.
        await relaunched.setSource(FakeDownloadSource())
        try await downloaded(h, [H.track(1)])
        snapshot = try await h.snapshot()
        #expect(snapshot.files.count == 5)
    }

    @Test func pinnedFilesOfAnInterruptedRemovalAreCleanedUp() async throws {
        let h = try H()
        try await h.seed()
        let manager = try await h.started()
        try await manager.download(DownloadCollection(kind: .song, itemID: H.track(5)))
        try await downloaded(h, [H.track(5)])
        let url = try await h.fileURL(H.track(5), .pinned)
        await manager.close()
        // The removal committed its pin deletion but the app died before deleting the file.
        let db = try DownloadDatabase(url: h.directory.location.databaseURL(for: h.scope))
        _ = try db.remove(DownloadRemoval(collections: [DownloadCollection(kind: .song, itemID: H.track(5))]), at: h.now)
        let report = try await h.manager().reconcile()
        #expect(report.deletedUnpinned == 1)
        #expect(!h.exists(url))
    }

    @Test func filesStillResolveAfterTheContainerPathChanged() async throws {
        let h = try H()
        try await h.seed()
        let manager = try await h.started()
        try await manager.download(album)
        try await downloaded(h, (1...4).map(H.track))
        await manager.idle()
        await manager.close()
        let before = try await h.snapshot().files

        // An app update or restore moves the container: same relative layout, new absolute path.
        let moved = h.directory.url.appending(path: "NewContainer/Library/Application Support/JellyfinMusic", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: moved.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: h.location.baseDirectory, to: moved)
        let newLocation = DownloadLocation(baseDirectory: moved)
        let relaunched = try h.manager(location: newLocation)
        let report = try await relaunched.start(settings: h.settings, network: .unmetered)
        #expect(report == ReconciliationReport(), "nothing missing, nothing orphaned")
        let after = try await h.snapshot().files
        #expect(after == before, "the database holds relative paths only")
        for path in after.values {
            #expect(h.exists(newLocation.resolve(path)))
            #expect(!h.exists(h.location.resolve(path)))
        }
    }

    // MARK: - Per-server isolation

    @Test func accountsAndServersNeverShareFiles() async throws {
        let a = try H(scope: H.scope)
        let otherScope = LibraryScope(serverID: FakeLibraryServer.hex("sv", 2), userID: FakeLibraryServer.hex("us", 1))
        let b = try H(scope: otherScope)
        // Same base folder for both accounts, as in the app.
        let base = a.location
        try await a.seed()
        try await b.seed()
        let managerA = try a.manager()
        try await managerA.start(settings: a.settings, network: .unmetered)
        await managerA.setSource(FakeDownloadSource())
        let managerB = try b.manager(location: base, transport: a.transport)
        try await managerB.start(settings: b.settings, network: .unmetered)
        await managerB.setSource(FakeDownloadSource())
        let song = DownloadCollection(kind: .song, itemID: H.track(1))
        try await managerA.download(song)
        try await managerB.download(song)
        try await downloaded(a, [H.track(1)])
        try await downloaded(b, [H.track(1)])
        let pathA = try #require(try await a.snapshot().files[H.track(1)])
        let pathB = try #require(try await b.snapshot().files[H.track(1)])
        #expect(pathA != pathB)
        #expect(pathB.contains(otherScope.serverID))

        // A's reconciliation and removal never touch B's files.
        _ = try await managerA.reconcile()
        try await managerA.remove(song)
        #expect(!a.exists(base.resolve(pathA)))
        #expect(a.exists(base.resolve(pathB)))
        // Removing server A deletes only A's folders.
        try base.deleteData(serverID: H.scope.serverID)
        #expect(a.exists(base.resolve(pathB)))
    }
}
