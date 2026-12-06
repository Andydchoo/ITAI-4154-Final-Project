import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import JellyfinMusicCore
@testable import JellyfinMusicShared

enum WidgetFixtures {
    static let scope = LibraryScope(serverID: FakeLibraryServer.hex("sv", 1), userID: FakeLibraryServer.hex("us", 1))
    static let otherScope = LibraryScope(serverID: FakeLibraryServer.hex("sv", 2), userID: FakeLibraryServer.hex("us", 1))
    static let date = Date(timeIntervalSince1970: 1_800_000_000)

    static func directory() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "WidgetTests-\(UUID().uuidString)", directoryHint: .isDirectory)
    }

    static func nowPlaying(isPlaying: Bool = true, elapsed: Double = 30, duration: Double? = 180,
                           artwork: String? = nil) -> WidgetSnapshot.NowPlaying {
        WidgetSnapshot.NowPlaying(
            title: "Song 1", artist: "Artist", album: "Album", isPlaying: isPlaying, elapsed: elapsed,
            duration: duration, artwork: artwork,
            playingFrom: WidgetSnapshot.PlayingFrom(name: "Album", link: .album(id: FakeLibraryServer.hex("al", 1), scope: scope.widgetID))
        )
    }

    static func snapshot(_ nowPlaying: WidgetSnapshot.NowPlaying? = nowPlaying(), at date: Date = date) -> WidgetSnapshot {
        WidgetSnapshot(updatedAt: date, scope: scope.widgetID, nowPlaying: nowPlaying)
    }

    /// A real 1200 × 800 PNG cover.
    static func coverPNG(width: Int = 1200, height: Int = 800) -> Data {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(red: 0.8, green: 0.2, blue: 0.3, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        CGImageDestinationFinalize(destination)
        return data as Data
    }
}

// MARK: - Store

@Suite("Widget snapshot store")
struct WidgetSnapshotStoreTests {
    typealias F = WidgetFixtures

    @Test func aWrittenSnapshotIsReadBack() throws {
        let store = WidgetSnapshotStore(directory: F.directory())
        #expect(store.read() == .missing)
        let snapshot = F.snapshot()
        try store.write(snapshot)
        #expect(store.read() == .snapshot(snapshot))
    }

    @Test func anotherSchemaVersionIsReportedNotMisread() throws {
        let store = WidgetSnapshotStore(directory: F.directory())
        var future = F.snapshot()
        future.schemaVersion = WidgetSnapshot.currentSchemaVersion + 1
        try store.write(future)
        #expect(store.read() == .incompatible(version: WidgetSnapshot.currentSchemaVersion + 1))

        // A future version with a different shape is still recognized by its version alone.
        let raw = #"{"schemaVersion": 7, "tracks": [1, 2, 3]}"#
        try Data(raw.utf8).write(to: store.directory.appending(path: WidgetSnapshotStore.fileName))
        #expect(store.read() == .incompatible(version: 7))

        // The app's next write replaces it.
        try store.write(F.snapshot())
        #expect(store.read() == .snapshot(F.snapshot()))
    }

    @Test func aDamagedFileIsUnreadable() throws {
        let store = WidgetSnapshotStore(directory: F.directory())
        try FileManager.default.createDirectory(at: store.directory, withIntermediateDirectories: true)
        try Data("{\"schemaVersion\": 1, \"updatedAt\": ".utf8).write(to: store.directory.appending(path: WidgetSnapshotStore.fileName))
        #expect(store.read() == .unreadable)
        try Data("not json".utf8).write(to: store.directory.appending(path: WidgetSnapshotStore.fileName))
        #expect(store.read() == .unreadable)
    }

    @Test func writesLeaveOnlyTheSnapshotAndTheCurrentThumbnail() throws {
        let store = WidgetSnapshotStore(directory: F.directory())
        let first = "Artwork-0123456789abcdef.jpg", second = "Artwork-fedcba9876543210.jpg"
        try store.write(F.snapshot(F.nowPlaying(artwork: first)), artwork: Data("one".utf8))
        try store.write(F.snapshot(F.nowPlaying(artwork: second)), artwork: Data("two".utf8))
        let names = try FileManager.default.contentsOfDirectory(atPath: store.directory.path).sorted()
        #expect(names == [second, WidgetSnapshotStore.fileName], "no temporary files, the old thumbnail removed")
        #expect(try Data(contentsOf: store.artworkURL(second)!) == Data("two".utf8))

        // Without a song, no thumbnail is kept.
        try store.write(F.snapshot(nil))
        #expect(try FileManager.default.contentsOfDirectory(atPath: store.directory.path) == [WidgetSnapshotStore.fileName])
        store.removeAll()
        #expect(store.read() == .missing)
    }

    @Test func onlyHashedArtworkNamesAreUsed() throws {
        #expect(WidgetSnapshotStore.isArtworkName("Artwork-0123456789abcdef.jpg"))
        for name in ["../Artwork-0123456789abcdef.jpg", "Artwork-0123456789ABCDEF.jpg", "Artwork-0123.jpg",
                     "Artwork-0123456789abcdef.png", "Song Title.jpg", "Artwork-0123456789abcdeg.jpg", ""] {
            #expect(!WidgetSnapshotStore.isArtworkName(name), "\(name)")
        }
        let store = WidgetSnapshotStore(directory: F.directory())
        #expect(store.artworkURL("../../Library/x.jpg") == nil)
        #expect(throws: CocoaError.self) {
            try store.write(F.snapshot(F.nowPlaying(artwork: "../escape.jpg")), artwork: Data("x".utf8))
        }
    }

    @Test func theAppGroupFollowsTheAppsBundleID() {
        #expect(AppGroup.identifier(bundleID: "com.AC.FinMusic", isExtension: false) == "group.com.AC.FinMusic")
        #expect(AppGroup.identifier(bundleID: "com.AC.FinMusic.FinMusicWidgetExtension", isExtension: true) == "group.com.AC.FinMusic")
        #expect(AppGroup.identifier(bundleID: "Widget", isExtension: true) == nil)
        #expect(AppGroup.identifier(bundleID: "com..FinMusic", isExtension: false) == nil)
        #expect(WidgetSnapshotStore(container: nil) == nil, "no App Group entitlement: nothing is written")
    }

    @Test func theFolderIsInTheContainersLibrary() throws {
        let container = F.directory()
        let store = try #require(WidgetSnapshotStore(container: container))
        // devicectl reads only Library, Documents and tmp of a container.
        #expect(store.directory.path.hasSuffix("/Library/Application Support/Widget"))
        #expect(store.directory.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().standardizedFileURL
                == container.standardizedFileURL)
        try store.write(F.snapshot())
        #expect(store.read() == .snapshot(F.snapshot()))
    }
}

// MARK: - Deep links

@Suite("Deep links")
struct DeepLinkTests {
    typealias F = WidgetFixtures
    let scope = WidgetFixtures.scope.widgetID
    let id = FakeLibraryServer.hex("pl", 3)

    @Test func everyLinkSurvivesItsURL() throws {
        let links: [DeepLink] = [.nowPlaying, .playlists, .favorites(scope: scope), .playlist(id: id, scope: scope),
                                 .album(id: "8d1f2c6e-55aa-4b51-9a3c-0e9a51b1f0c2", scope: scope)]
        for link in links {
            #expect(DeepLink(url: link.url) == link, "\(link.url)")
            #expect(link.url.scheme == "finmusic")
        }
        #expect(DeepLink.nowPlaying.url.absoluteString == "finmusic://now-playing")
        #expect(DeepLink.playlist(id: id, scope: scope).url.absoluteString == "finmusic://playlist/\(id)?scope=\(scope.rawValue)")
        let encoded = try JSONEncoder().encode(links)
        #expect(try JSONDecoder().decode([DeepLink].self, from: encoded) == links)
    }

    @Test func anythingElseIsRefused() {
        let s = scope.rawValue
        let refused = [
            "https://now-playing", "finmusic://", "finmusic://settings", "finmusic://now-playing/x",
            "finmusic://now-playing?scope=\(s)", "finmusic://favorites", "finmusic://favorites?scope=abc",
            "finmusic://favorites?scope=\(s.uppercased())", "finmusic://playlist?scope=\(s)",
            "finmusic://playlist/\(id)", "finmusic://playlist/\(id)/x?scope=\(s)",
            "finmusic://playlist/..%2F..%2Fetc?scope=\(s)", "finmusic://playlist/a%20b?scope=\(s)",
            "finmusic://album/\(String(repeating: "a", count: 65))?scope=\(s)",
            "finmusic://album/\(id)?scope=\(s)&scope=\(s)", "finmusic://album/\(id)?scope=\(s)&play=1",
            "finmusic://user:pw@album/\(id)?scope=\(s)", "finmusic://album:80/\(id)?scope=\(s)",
            "finmusic://album/\(id)?scope=\(s)#x",
        ]
        for string in refused {
            #expect(DeepLink(url: URL(string: string)!) == nil, "\(string)")
        }
        #expect(DeepLink(url: URL(string: "FinMusic://Now-Playing")!) == .nowPlaying, "scheme and host aren't case-sensitive")
    }

    @Test func scopedLinksOpenOnlyForTheirAccount() {
        let other = WidgetFixtures.otherScope.widgetID
        #expect(other != scope)
        let link = DeepLink.playlist(id: id, scope: scope)
        #expect(link.resolve(signedIn: scope) == .open(link))
        #expect(link.resolve(signedIn: other) == .otherAccount)
        #expect(link.resolve(signedIn: nil) == .signedOut)
        #expect(DeepLink.favorites(scope: scope).resolve(signedIn: other) == .otherAccount)
        #expect(DeepLink.nowPlaying.resolve(signedIn: nil) == .open(.nowPlaying))
        #expect(DeepLink.playlists.resolve(signedIn: other) == .open(.playlists))
    }

    @Test func theScopeIDHidesTheServerAndUser() {
        let id = F.scope.widgetID
        #expect(id.rawValue.count == 32)
        #expect(!id.rawValue.contains(F.scope.serverID) && !id.rawValue.contains(F.scope.userID))
        #expect(id == LibraryScope(serverID: F.scope.serverID, userID: F.scope.userID).widgetID, "stable")
        #expect(WidgetScopeID(rawValue: id.rawValue) == id)
        #expect(WidgetScopeID(rawValue: "xyz") == nil)
    }
}

// MARK: - Timeline and stale state

@Suite("Widget timeline")
struct WidgetTimelineTests {
    typealias F = WidgetFixtures

    @Test func aPlayingSongShowsProgressThenTurnsStaleAfterItsEnd() throws {
        let snapshot = F.snapshot(F.nowPlaying(isPlaying: true, elapsed: 30, duration: 180))
        let entries = WidgetTimeline.entries(.snapshot(snapshot), now: F.date.addingTimeInterval(5))
        #expect(entries.count == 2)
        guard case .track(let track) = entries[0].content else { Issue.record("no track"); return }
        #expect(track.title == "Song 1" && track.artist == "Artist")
        #expect(track.playback == .playing(start: F.date.addingTimeInterval(-30), end: F.date.addingTimeInterval(150)))
        #expect(track.favorites == .favorites(scope: F.scope.widgetID))
        // 150 s left + 60 s grace: the app would have written the next song by then.
        #expect(entries[1].date == F.date.addingTimeInterval(150 + WidgetTimeline.endGrace))
        guard case .track(let stale) = entries[1].content else { Issue.record("no track"); return }
        #expect(stale.playback == .lastPlayed)
        #expect(WidgetTimeline.entries(.snapshot(snapshot), now: F.date.addingTimeInterval(500)).map(\.content) == [entries[1].content])
    }

    @Test func aPlayingSongOfUnknownLengthIsTrustedForAWhile() {
        let snapshot = F.snapshot(F.nowPlaying(isPlaying: true, duration: nil))
        #expect(WidgetTimeline.staleDate(snapshot) == F.date.addingTimeInterval(WidgetTimeline.unknownLengthLimit))
        guard case .track(let track) = WidgetTimeline.content(snapshot, at: F.date) else { Issue.record("no track"); return }
        #expect(track.playback == .playing(start: F.date.addingTimeInterval(-30), end: nil))
    }

    @Test func aPausedSongStaysPausedForADay() {
        let snapshot = F.snapshot(F.nowPlaying(isPlaying: false, elapsed: 42))
        guard case .track(let paused) = WidgetTimeline.content(snapshot, at: F.date.addingTimeInterval(3600)) else {
            Issue.record("no track"); return
        }
        #expect(paused.playback == .paused(elapsed: 42, duration: 180))
        let entries = WidgetTimeline.entries(.snapshot(snapshot), now: F.date)
        #expect(entries.map(\.date) == [F.date, F.date.addingTimeInterval(WidgetTimeline.maximumAge)])
        guard case .track(let old) = entries[1].content else { Issue.record("no track"); return }
        #expect(old.playback == .lastPlayed)
    }

    @Test func placeholdersForEveryOtherState() {
        #expect(WidgetTimeline.entries(.missing, now: F.date).map(\.content) == [.notSetUp])
        #expect(WidgetTimeline.entries(.unreadable, now: F.date).map(\.content) == [.locked])
        #expect(WidgetTimeline.entries(.incompatible(version: 9), now: F.date).map(\.content) == [.needsUpdate])
        let idle = WidgetSnapshot(updatedAt: F.date, scope: F.scope.widgetID, nowPlaying: nil)
        #expect(WidgetTimeline.entries(.snapshot(idle), now: F.date).map(\.content)
                == [.nothingPlaying(favorites: .favorites(scope: F.scope.widgetID))])
        let signedOut = WidgetSnapshot(updatedAt: F.date, scope: nil, nowPlaying: nil)
        #expect(WidgetTimeline.content(signedOut, at: F.date) == .nothingPlaying(favorites: nil))
    }
}

// MARK: - Mapping and the publisher

@MainActor
@Suite("Widget snapshot publisher", .serialized)
struct WidgetSnapshotPublisherTests {
    typealias F = WidgetFixtures
    typealias P = PlaybackFixtures

    final class Probe {
        var reloads = 0
        var artworkRequests = 0
        var artwork: Data? = WidgetFixtures.coverPNG()
        var now = WidgetFixtures.date
    }

    func publisher(_ store: WidgetSnapshotStore, _ probe: Probe) -> WidgetSnapshotPublisher {
        WidgetSnapshotPublisher(
            store: store,
            artworkData: { _ in probe.artworkRequests += 1; return probe.artwork },
            reload: { probe.reloads += 1 },
            now: { probe.now }
        )
    }

    func state(_ track: Track? = PlaybackFixtures.track(1), source: QueueSource? = nil, isPlaying: Bool = true,
               elapsed: Double = 10, scope: LibraryScope? = WidgetFixtures.scope) -> WidgetPlaybackState {
        WidgetPlaybackState(scope: scope, track: track, source: source, isPlaying: isPlaying, elapsed: elapsed, duration: 180)
    }

    @Test func mappingKeepsDisplayTextAndLinksAlbumsAndPlaylistsOnly() {
        let scope = F.scope.widgetID
        let album = WidgetSnapshot(state(source: .album(id: FakeLibraryServer.hex("al", 1), title: "Album")), artwork: nil, at: F.date)
        #expect(album.scope == scope)
        #expect(album.nowPlaying?.title == "Song 1" && album.nowPlaying?.artist == "Artist" && album.nowPlaying?.album == "Album")
        #expect(album.nowPlaying?.isPlaying == true && album.nowPlaying?.elapsed == 10 && album.nowPlaying?.duration == 180)
        #expect(album.nowPlaying?.playingFrom == .init(name: "Album", link: .album(id: FakeLibraryServer.hex("al", 1), scope: scope)))

        let playlist = WidgetSnapshot(state(source: .playlist(id: FakeLibraryServer.hex("pl", 2), name: "Mix")), artwork: nil, at: F.date)
        #expect(playlist.nowPlaying?.playingFrom?.link == .playlist(id: FakeLibraryServer.hex("pl", 2), scope: scope))

        for source in [QueueSource.songs, .search("private search"), .downloads("Downloaded Songs"),
                       QueueSource(kind: .playlist, name: "Bad", id: "../x")] {
            let snapshot = WidgetSnapshot(state(source: source), artwork: nil, at: F.date)
            #expect(snapshot.nowPlaying?.playingFrom == nil)
        }
        #expect(!String(decoding: try! JSONEncoder().encode(WidgetSnapshot(state(source: .search("private search")), artwork: nil, at: F.date)),
                        as: UTF8.self).contains("private search"), "search text isn't shown on the Home Screen")

        let signedOut = WidgetSnapshot(state(scope: nil), artwork: nil, at: F.date)
        #expect(signedOut.scope == nil && signedOut.nowPlaying == nil, "nothing of a signed-out account is shown")
        let idle = WidgetSnapshot(state(nil), artwork: nil, at: F.date)
        #expect(idle.scope == scope && idle.nowPlaying == nil)
    }

    @Test func onlyMeaningfulChangesCount() {
        let base = F.snapshot(F.nowPlaying(isPlaying: true, elapsed: 30))
        #expect(base.differsMeaningfully(from: nil))
        // 20 s later, 20 s further into the song: the same widget.
        #expect(!F.snapshot(F.nowPlaying(isPlaying: true, elapsed: 50), at: F.date.addingTimeInterval(20)).differsMeaningfully(from: base))
        // A seek (position jumps) or a pause changes it.
        #expect(F.snapshot(F.nowPlaying(isPlaying: true, elapsed: 120), at: F.date.addingTimeInterval(20)).differsMeaningfully(from: base))
        #expect(F.snapshot(F.nowPlaying(isPlaying: false, elapsed: 30)).differsMeaningfully(from: base))
        // Paused: only the position matters, not the time.
        let paused = F.snapshot(F.nowPlaying(isPlaying: false, elapsed: 30))
        #expect(!F.snapshot(F.nowPlaying(isPlaying: false, elapsed: 30), at: F.date.addingTimeInterval(600)).differsMeaningfully(from: paused))
        #expect(F.snapshot(F.nowPlaying(isPlaying: false, elapsed: 90)).differsMeaningfully(from: paused))
        var other = base
        other.nowPlaying?.title = "Song 2"
        #expect(other.differsMeaningfully(from: base))
        other = base
        other.scope = F.otherScope.widgetID
        #expect(other.differsMeaningfully(from: base))
        #expect(WidgetSnapshot(updatedAt: F.date, scope: nil, nowPlaying: nil).differsMeaningfully(from: base))
    }

    @Test func writesOnlyOnMeaningfulChangesAndReloadsEachTime() async throws {
        let store = WidgetSnapshotStore(directory: F.directory())
        let probe = Probe()
        let publisher = publisher(store, probe)
        publisher.publish(state(elapsed: 10))
        await publisher.flush()
        #expect(publisher.writeCount == 1 && probe.reloads == 1)

        // Regular progress: nothing written.
        probe.now = F.date.addingTimeInterval(30)
        publisher.publish(state(elapsed: 40))
        await publisher.flush()
        #expect(publisher.writeCount == 1 && probe.reloads == 1)

        // Pause, then the next song: one write each.
        publisher.publish(state(isPlaying: false, elapsed: 40))
        await publisher.flush()
        publisher.publish(state(P.track(2), elapsed: 0))
        await publisher.flush()
        #expect(publisher.writeCount == 3 && probe.reloads == 3)
        guard case .snapshot(let written) = store.read() else { Issue.record("not written"); return }
        #expect(written.nowPlaying?.title == "Song 2")
    }

    @Test func burstsAreCoalescedIntoTheLatestState() async {
        let store = WidgetSnapshotStore(directory: F.directory())
        let probe = Probe()
        let publisher = publisher(store, probe)
        for n in 1...5 {
            publisher.publish(state(P.track(n), elapsed: 0))
        }
        await publisher.flush()
        #expect(publisher.writeCount <= 2, "the first, then only the latest")
        guard case .snapshot(let written) = store.read() else { Issue.record("not written"); return }
        #expect(written.nowPlaying?.title == "Song 5")
    }

    @Test func theThumbnailIsSmallAndMadeOncePerCover() async throws {
        let store = WidgetSnapshotStore(directory: F.directory())
        let probe = Probe()
        let publisher = publisher(store, probe)
        publisher.publish(state(P.track(1)))
        await publisher.flush()
        guard case .snapshot(let written) = store.read(), let name = written.nowPlaying?.artwork else {
            Issue.record("no artwork"); return
        }
        #expect(name == WidgetArtwork.name(for: P.track(1).artwork, scope: F.scope))
        let data = try Data(contentsOf: try #require(store.artworkURL(name)))
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        #expect(CGImageSourceGetType(source) as String? == UTType.jpeg.identifier)
        let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        #expect(properties[kCGImagePropertyPixelWidth] as? Int == WidgetArtwork.maxPixelSize, "1200 px downsampled")
        #expect(data.count < 50_000)

        // Song 2 shares the album's cover: not fetched again.
        publisher.publish(state(P.track(2)))
        await publisher.flush()
        #expect(probe.artworkRequests == 1)
        // A new publisher (app relaunch) finds it on disk.
        let relaunched = self.publisher(store, probe)
        relaunched.publish(state(P.track(3)))
        await relaunched.flush()
        #expect(probe.artworkRequests == 1)
    }

    @Test func aCoverThatFailedIsTriedAgainOnANewConnection() async {
        let store = WidgetSnapshotStore(directory: F.directory())
        let probe = Probe()
        probe.artwork = nil
        let publisher = publisher(store, probe)
        publisher.publish(state(), revision: 1)
        await publisher.flush()
        #expect(probe.artworkRequests == 1)
        guard case .snapshot(let first) = store.read() else { Issue.record("not written"); return }
        #expect(first.nowPlaying != nil && first.nowPlaying?.artwork == nil, "written without artwork")

        publisher.publish(state(isPlaying: false), revision: 1)
        await publisher.flush()
        #expect(probe.artworkRequests == 1, "not asked again on the same connection")

        probe.artwork = F.coverPNG()
        publisher.publish(state(isPlaying: false), revision: 2)
        await publisher.flush()
        #expect(probe.artworkRequests == 2)
        guard case .snapshot(let second) = store.read() else { Issue.record("not written"); return }
        #expect(second.nowPlaying?.artwork != nil)
    }

    /// The acceptance check: what the app writes for widgets, from a real coordinator that
    /// streams with a token in its headers, holds no token, server address or raw ID.
    @Test func theSnapshotHoldsNoTokenServerAddressOrRawID() async throws {
        let directory = F.directory()
        let store = WidgetSnapshotStore(directory: directory)
        let harness = CoordinatorHarness()
        await harness.activate()
        let probe = Probe()
        let publisher = publisher(store, probe)
        harness.coordinator.onNowPlayingChange = { publisher.publish(harness.coordinator.widgetState) }
        harness.coordinator.play(P.tracks(3), startAt: 0, from: .playlist(id: FakeLibraryServer.hex("pl", 1), name: "Road Trip"))
        await harness.eventually("loaded") { !harness.engine.items.isEmpty }
        harness.engine.report(.playing)
        await publisher.flush()

        // The coordinator really holds a credential-bearing source.
        #expect(harness.engine.items.first?.source.headers["Authorization"]?.contains("Token") == true)

        let json = try String(decoding: Data(contentsOf: directory.appending(path: WidgetSnapshotStore.fileName)), as: UTF8.self)
        #expect(json.contains("Road Trip") && json.contains("Song 1"))
        for forbidden in ["Token", "token", "Authorization", "MediaBrowser", "api_key", "ApiKey", "Password", "Pw",
                          "music.example.com", "http:", "https:", "/Audio/", "stream",
                          F.scope.serverID, F.scope.userID] {
            #expect(!json.contains(forbidden), "\(forbidden)")
        }
        // Every link is a finmusic:// link.
        let urls = json.matches(of: /[a-zA-Z][a-zA-Z0-9+.-]*:\\?\/\\?\//).map { String($0.output) }
        #expect(!urls.isEmpty && urls.allSatisfy { $0.hasPrefix("finmusic:") }, "\(urls)")
        // Only the snapshot and a thumbnail named by a hash are in the folder.
        let names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        #expect(names.allSatisfy { $0 == WidgetSnapshotStore.fileName || WidgetSnapshotStore.isArtworkName($0) }, "\(names)")
        #expect(json.utf8.count < 4_096, "a few KB at most")
    }

    @Test func terminationWritesThePausedSongAtOnceAndNothingAfter() async throws {
        let store = WidgetSnapshotStore(directory: F.directory())
        let probe = Probe()
        let publisher = publisher(store, probe)
        publisher.publish(state(P.track(1), elapsed: 10))
        await publisher.flush()
        guard case .snapshot(let playing) = store.read(), let artwork = playing.nowPlaying?.artwork else {
            Issue.record("not written"); return
        }
        #expect(playing.nowPlaying?.isPlaying == true && probe.reloads == 1)

        // Swiped away 40 s later, still playing: written before the call returns (no await).
        probe.now = F.date.addingTimeInterval(40)
        publisher.appWillTerminate(state(P.track(1), elapsed: 50))
        guard case .snapshot(let paused) = store.read() else { Issue.record("not written"); return }
        #expect(paused.updatedAt == probe.now)
        #expect(paused.nowPlaying?.isPlaying == false && paused.nowPlaying?.elapsed == 50)
        #expect(paused.nowPlaying?.title == "Song 1" && paused.nowPlaying?.artwork == artwork, "the thumbnail on disk is kept")
        #expect(publisher.writeCount == 2 && probe.reloads == 2)
        // The widget shows it paused, not "Now Playing" and not stale until a day later.
        guard case .track(let track) = WidgetTimeline.content(paused, at: probe.now.addingTimeInterval(3600)) else {
            Issue.record("no track"); return
        }
        #expect(track.playback == .paused(elapsed: 50, duration: 180))

        // Nothing is written after it, e.g. a late Now Playing change while the app goes away.
        publisher.publish(state(P.track(2), elapsed: 0))
        await publisher.flush()
        #expect(publisher.writeCount == 2 && probe.reloads == 2)
        #expect(store.read() == .snapshot(paused))
    }

    @Test func terminationWhilePausedOrWithoutACoverOnDisk() async throws {
        let store = WidgetSnapshotStore(directory: F.directory())
        let probe = Probe()
        probe.artwork = nil
        let publisher = publisher(store, probe)
        publisher.publish(state(isPlaying: false, elapsed: 30))
        await publisher.flush()
        #expect(publisher.writeCount == 1)
        // Already paused at that position: nothing to change.
        publisher.appWillTerminate(state(isPlaying: false, elapsed: 30))
        #expect(publisher.writeCount == 1 && probe.reloads == 1)

        // Playing, its cover never loaded: written paused without a thumbnail, none fetched.
        let other = WidgetSnapshotStore(directory: F.directory())
        let second = self.publisher(other, probe)
        second.publish(state(elapsed: 5))
        await second.flush()
        let requests = probe.artworkRequests
        second.appWillTerminate(state(elapsed: 20))
        guard case .snapshot(let paused) = other.read() else { Issue.record("not written"); return }
        #expect(paused.nowPlaying?.isPlaying == false && paused.nowPlaying?.artwork == nil)
        #expect(probe.artworkRequests == requests)
    }

    @Test func removingTheServerLeavesNothingOfItInTheWidget() async {
        let store = WidgetSnapshotStore(directory: F.directory())
        let harness = CoordinatorHarness()
        await harness.activate()
        let publisher = publisher(store, Probe())
        harness.coordinator.onNowPlayingChange = { publisher.publish(harness.coordinator.widgetState) }
        harness.coordinator.play(P.tracks(2))
        await publisher.flush()
        guard case .snapshot(let playing) = store.read() else { Issue.record("not written"); return }
        #expect(playing.nowPlaying != nil)

        await harness.coordinator.deleteData(forServer: F.scope.serverID)
        await publisher.flush()
        guard case .snapshot(let removed) = store.read() else { Issue.record("not written"); return }
        #expect(removed.scope == nil && removed.nowPlaying == nil)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: store.directory.path)) ?? []
        #expect(names == [WidgetSnapshotStore.fileName], "the thumbnail is gone too")
    }
}

@MainActor
@Suite("Playback activation for widgets", .serialized)
struct WidgetActivationTests {
    /// The widget's play button can launch the app, which activates the account while the
    /// UI does too: the second caller must see the saved queue, or play would do nothing.
    @Test func aSecondActivationWaitsForTheSavedQueue() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "WidgetActivation-\(UUID().uuidString)")
        let saved = PlaybackStateStore(baseDirectory: directory)
        try await saved.save(PlaybackSnapshot(queue: PlaybackQueue(tracks: PlaybackFixtures.tracks(3), startAt: 1), position: 42),
                             for: CoordinatorHarness.scope)
        let harness = CoordinatorHarness(directory: directory)
        let first = Task { await harness.coordinator.activate(scope: CoordinatorHarness.scope) }
        await Task.yield()
        await harness.coordinator.activate(scope: CoordinatorHarness.scope)
        #expect(harness.coordinator.current?.track.title == "Song 2")
        #expect(harness.coordinator.elapsed == 42)
        await first.value
        harness.coordinator.togglePlayPause()
        #expect(harness.coordinator.wantsToPlay)
    }

    private func restored(position: Double) async throws -> CoordinatorHarness {
        let directory = FileManager.default.temporaryDirectory.appending(path: "WidgetActivation-\(UUID().uuidString)")
        try await PlaybackStateStore(baseDirectory: directory).save(
            PlaybackSnapshot(queue: PlaybackQueue(tracks: PlaybackFixtures.tracks(3), startAt: 1), position: position),
            for: CoordinatorHarness.scope)
        return CoordinatorHarness(directory: directory)
    }

    /// F09-4: the medium widget's next and previous buttons can cold-launch the app. The
    /// saved queue is restored first, the command acts on it, and the new song plays (the
    /// user's choice in round 3: a skip from a widget always starts playing).
    @Test func nextAndPreviousFromAWidgetActOnTheRestoredQueueAndPlay() async throws {
        let harness = try await restored(position: 1)
        await harness.coordinator.perform(.next, scope: CoordinatorHarness.scope)
        #expect(harness.coordinator.current?.track.title == "Song 3")
        #expect(harness.coordinator.wantsToPlay, "a skip after a force-quit plays")

        await harness.coordinator.perform(.togglePlayPause, scope: CoordinatorHarness.scope)
        #expect(!harness.coordinator.wantsToPlay)
        await harness.coordinator.perform(.previous, scope: CoordinatorHarness.scope)
        #expect(harness.coordinator.current?.track.title == "Song 2")
        #expect(harness.coordinator.wantsToPlay, "also after pausing on purpose")
        await harness.coordinator.perform(.previous, scope: CoordinatorHarness.scope)
        #expect(harness.coordinator.current?.track.title == "Song 1")
        #expect(harness.coordinator.wantsToPlay)
        await harness.eventually("one song open") { harness.engine.items.count >= 1 }
        #expect(harness.engineTitles.first == "Song 1")
    }

    /// Previous behaves like the in-app button: past the first seconds it restarts the song.
    @Test func previousFromAWidgetRestartsASongThatIsUnderway() async throws {
        let harness = try await restored(position: 42)
        await harness.coordinator.perform(.previous, scope: CoordinatorHarness.scope)
        #expect(harness.coordinator.current?.track.title == "Song 2")
        #expect(harness.coordinator.elapsed == 0)
        #expect(harness.coordinator.wantsToPlay)
    }

    /// At the end of the queue (repeat off) next does nothing, as in the app: it doesn't
    /// start or restart the last song either.
    @Test func nextAtTheEndOfTheQueueDoesNothing() async throws {
        let harness = try await restored(position: 1)
        await harness.coordinator.perform(.next, scope: CoordinatorHarness.scope)
        await harness.coordinator.perform(.togglePlayPause, scope: CoordinatorHarness.scope)
        harness.coordinator.seek(to: 30)
        await harness.coordinator.perform(.next, scope: CoordinatorHarness.scope)
        #expect(harness.coordinator.current?.track.title == "Song 3")
        #expect(!harness.coordinator.canSkipForward && !harness.coordinator.wantsToPlay)
    }

    /// Signed out: nothing to act on, and nothing breaks.
    @Test func aCommandWithoutAnAccountDoesNothing() async {
        let harness = CoordinatorHarness()
        await harness.coordinator.perform(.next, scope: nil)
        await harness.coordinator.perform(.togglePlayPause, scope: nil)
        #expect(harness.coordinator.current == nil && !harness.coordinator.wantsToPlay)
    }
}
