import Foundation
import Testing
@testable import JellyfinMusicCore

@Suite("Songs for Shuffle All Downloaded")
struct DownloadedSongsToShuffleTests {
    static func song(_ n: Int) -> Track {
        Track(id: FakeLibraryServer.hex("tr", n), title: "Song \(n)", artistName: "Artist", albumID: nil, albumTitle: nil,
              trackNumber: nil, discNumber: nil, duration: .seconds(200))
    }

    /// What the Home button passes: the coordinator's limit (checked below).
    static let limit = 5_000
    static func ids(_ numbers: [Int]) -> [String] { numbers.map { song($0).id } }
    static func pinnedPath(_ n: Int) -> String { "Pinned/sv/us/\(song(n).id).flac" }
    static func cachePath(_ n: Int) -> String { "SmartCache/sv/us/\(song(n).id).m4a" }

    /// Own downloads and Smart Cache songs as the Downloads tab's snapshot holds them: a
    /// song in both has its pinned file in `files`.
    func snapshot(pinned: [Int] = [], cached: [Int] = []) -> DownloadsSnapshot {
        var snapshot = DownloadsSnapshot()
        snapshot.songs = pinned.map(Self.song)
        snapshot.cached = cached.map {
            DownloadItem(track: Self.song($0), partition: .cache, status: .downloaded, byteCount: 1_000, quality: .aac256)
        }
        for n in cached { snapshot.files[Self.song(n).id] = Self.cachePath(n) }
        for n in pinned { snapshot.files[Self.song(n).id] = Self.pinnedPath(n) }
        return snapshot
    }

    @Test func nothingDownloadedMeansNothingToShuffle() {
        #expect(DownloadsSnapshot().songsToShuffle(limit: Self.limit).isEmpty)
    }

    @Test func ownDownloadsAndSmartCacheSongsAreBoth() {
        let songs = snapshot(pinned: [1, 2], cached: [3, 4]).songsToShuffle(limit: Self.limit)
        #expect(songs.map(\.id) == Self.ids([1, 2, 3, 4]))
    }

    @Test func aSongInBothPartitionsIsCountedOnce() {
        let songs = snapshot(pinned: [1, 2], cached: [2, 3]).songsToShuffle(limit: Self.limit)
        #expect(songs.map(\.id) == Self.ids([1, 2, 3]))
    }

    @Test func aSongWithoutAFileIsLeftOut() {
        var snapshot = snapshot(pinned: [1, 2], cached: [3])
        snapshot.files[Self.song(2).id] = nil
        #expect(snapshot.songsToShuffle(limit: Self.limit).map(\.id) == Self.ids([1, 3]))
    }

    @Test func aFileWhoseSongRowIsGoneIsLeftOut() {
        var snapshot = snapshot(pinned: [1])
        snapshot.files[Self.song(9).id] = Self.pinnedPath(9)
        #expect(snapshot.songsToShuffle(limit: Self.limit).map(\.id) == Self.ids([1]))
    }

    @Test func theLimitKeepsTheOwnDownloadsFirst() {
        let songs = snapshot(pinned: [1, 2, 3], cached: [4, 5, 6]).songsToShuffle(limit: 4)
        #expect(songs.map(\.id) == Self.ids([1, 2, 3, 4]))
        let many = snapshot(pinned: Array(1...5_100)).songsToShuffle(limit: Self.limit)
        #expect(many.count == Self.limit)
    }

    @Test func aRealSnapshotListsTheDownloadedAlbumsSongsOnce() async throws {
        let h = try DownloadHarness()
        try await h.seed()
        let before = try await h.snapshot().songsToShuffle(limit: Self.limit)
        #expect(before.isEmpty)
        h.transport.script(DownloadHarness.track(4), [.file(FakeDownloadTransport.m4a, contentType: "audio/mp4")])
        let manager = try await h.started()
        try await manager.download(DownloadCollection(kind: .album, itemID: DownloadHarness.album))
        try await h.eventually("the album is on the device", timeout: .seconds(30)) { try await h.snapshot().files.count == 4 }
        await manager.idle()
        let songs = try await h.snapshot().songsToShuffle(limit: Self.limit)
        #expect(Set(songs.map(\.id)) == Set((1...4).map(DownloadHarness.track)))
        #expect(songs.count == 4)
    }

    @MainActor @Test func theLimitIsTheOneOfLibrarysShuffleAll() {
        let coordinatorLimit = PlaybackCoordinator.shuffleLimit
        #expect(Self.limit == coordinatorLimit)
    }

    @Test func theCheapCheckAgreesWithTheList() {
        var pinnedOnly = snapshot(pinned: [1])
        var cacheOnly = snapshot(cached: [2])
        var noFile = snapshot(pinned: [3], cached: [4])
        noFile.files = [:]
        let rowGone = { () -> DownloadsSnapshot in
            var snapshot = DownloadsSnapshot()
            snapshot.files[Self.song(9).id] = Self.pinnedPath(9)
            return snapshot
        }()
        pinnedOnly.files[Self.song(5).id] = Self.pinnedPath(5)
        cacheOnly.files[Self.song(6).id] = Self.cachePath(6)
        for snapshot in [DownloadsSnapshot(), pinnedOnly, cacheOnly, noFile, rowGone, snapshot(pinned: [1, 2], cached: [2, 3])] {
            #expect(snapshot.hasSongsToShuffle == !snapshot.songsToShuffle(limit: Self.limit).isEmpty)
        }
    }
}
