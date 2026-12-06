import Foundation
@testable import JellyfinMusicCore
import Synchronization
import Testing

/// Phase 36, increment 5: the AAC 128 fallback for a slow connection (decision 6). The pure rule,
/// then the coordinator on the fake engine for each condition. The real own engine on loopback
/// servers is in `EngineConnectionFallbackTests`.
@Suite("Connection fallback: the rule")
struct ConnectionFallbackRuleTests {
    typealias R = ConnectionFallback

    static func applies(
        attempt: Int = 2, streak: R.Streak = R.Streak(), answered: Bool = true, network: Bool = true, asked: AudioQuality = .original
    ) -> Bool {
        R.applies(attempt: attempt, streak: streak, addressAnswered: answered, networkAvailable: network, asked: asked)
    }

    @Test func fromTheThirdTryOnWhenEveryConditionHolds() {
        #expect(R.quality == .aac128)
        #expect(R.fromTry == 3)
        #expect(!Self.applies(attempt: 0), "the first open")
        #expect(!Self.applies(attempt: 1), "the second try")
        #expect(Self.applies(attempt: 2), "the third try")
        #expect(Self.applies(attempt: 3))
        #expect(Self.applies(attempt: 5))
    }

    @Test func aFailureOtherThanTheNetworkAmongTheTriesKeepsTheQuality() {
        for failure in [PlaybackFailure.server, .other, .unsupportedFormat, .sessionExpired, .noServer] {
            var streak = R.Streak()
            streak.note(.network, fromDownload: false)
            streak.note(failure, fromDownload: false)
            streak.note(.network, fromDownload: false)
            #expect(!streak.onlyNetwork, "\(failure)")
            #expect(!Self.applies(streak: streak), "\(failure)")
        }
        var network = R.Streak()
        network.note(.network, fromDownload: false)
        network.note(.network, fromDownload: false)
        #expect(network == R.Streak(onlyNetwork: true, fromDownload: false))
        #expect(Self.applies(streak: network))
    }

    @Test func aFailedDownloadKeepsTheQuality() {
        var streak = R.Streak()
        streak.note(.network, fromDownload: true)
        streak.note(.network, fromDownload: false)
        #expect(streak.onlyNetwork && streak.fromDownload)
        #expect(!Self.applies(streak: streak))
    }

    @Test func anAddressCheckThatDidntAnswerKeepsTheQuality() {
        #expect(!Self.applies(answered: false))
        #expect(!Self.applies(attempt: 4, answered: false))
    }

    @Test func offlineKeepsTheQuality() {
        #expect(!Self.applies(network: false))
    }

    @Test func aSongAlreadyAskedForAtAAC128KeepsItsQuality() {
        #expect(!Self.applies(asked: .aac128))
        #expect(Self.applies(asked: .aac256), "a cellular quality above it falls back")
        #expect(Self.applies(asked: .original))
    }

    /// The third try is the first retry that checks the server's addresses again, and the policy's
    /// tries are unchanged: the rule adds none.
    @Test func theThirdTryIsTheFirstReverifiedRetryAndTheTriesAreTodays() {
        let policy = RecoveryPolicy()
        #expect(policy.decide(.network, attempt: 0, wasDirect: true, transcodeTried: false)
            == .retry(attempt: 1, after: .seconds(1), reverify: false, forceTranscode: false))
        #expect(policy.decide(.network, attempt: 1, wasDirect: true, transcodeTried: false)
            == .retry(attempt: 2, after: .seconds(2), reverify: true, forceTranscode: false))
        #expect(policy.decide(.network, attempt: 5, wasDirect: false, transcodeTried: false) == .giveUp(.network))
    }
}

/// A stream client as `JellyfinStreamClient` behaves for quality: `.original` gives the original
/// (unless forced), an AAC quality or a forced transcode the server's conversion at that bit rate.
/// Every ask is recorded (song, start, forced, quality).
final class FallbackClient: StreamClient {
    struct Ask: Equatable, Sendable {
        let trackID: String
        let start: Double
        let forced: Bool
        let quality: AudioQuality
    }

    let originals: [String: URL]
    let conversions: [String: URL]
    private let asked = Mutex<[Ask]>([])
    var serverID: String? { "server" }

    init(originals: [String: URL], conversions: [String: URL]) {
        self.originals = originals
        self.conversions = conversions
    }

    var asks: [Ask] { asked.withLock { $0 } }
    func asks(of track: Track) -> [Ask] { asks.filter { $0.trackID == track.id } }

    func source(for track: Track, startAt seconds: Double, forceTranscode: Bool) throws -> StreamSource {
        try source(for: track, startAt: seconds, forceTranscode: forceTranscode, quality: .original)
    }

    func source(for track: Track, startAt seconds: Double, forceTranscode: Bool, quality: AudioQuality) throws -> StreamSource {
        asked.withLock { $0.append(Ask(trackID: track.id, start: seconds, forced: forceTranscode, quality: quality)) }
        if forceTranscode || quality.transcodeBitRate != nil {
            guard let url = conversions[track.id] else { throw PlaybackFailure.server }
            return StreamSource(trackID: track.id, url: url, headers: ["Authorization": EngineTestRig.token],
                                delivery: .transcode(startSeconds: max(0, seconds)), bitRate: quality.transcodeBitRate ?? 256_000)
        }
        guard let url = originals[track.id] else { throw PlaybackFailure.server }
        return StreamSource(trackID: track.id, url: url, headers: ["Authorization": EngineTestRig.token], delivery: .direct,
                            container: track.container)
    }
}

/// The address checks: each answers with the client, except the reverified ones a test fails.
@MainActor
final class FallbackSources: PlaybackSourceProvider {
    let client: FallbackClient
    /// The reverified checks (1-based, counting only those) that fail as unreachable.
    var failingReverifies: Set<Int> = []
    private(set) var checks: [Bool] = []
    var reverifies: Int { checks.filter { $0 }.count }

    init(_ client: FallbackClient) { self.client = client }

    func streamClient(for scope: LibraryScope, reverify: Bool) async throws -> any StreamClient {
        checks.append(reverify)
        if reverify, failingReverifies.contains(reverifies) { throw ConnectionError.unreachable }
        return client
    }
}

@MainActor
@Suite("Connection fallback: the coordinator on the fake engine", .serialized)
struct ConnectionFallbackCoordinatorTests {
    typealias F = PlaybackFixtures
    typealias T = OwnPlayerEngineTests

    @MainActor
    struct Harness {
        let engine = FakePlayerEngine()
        let sources: FallbackSources
        let coordinator: PlaybackCoordinator
        let log: PlaybackEventLog
        let folder = FileManager.default.temporaryDirectory.appending(path: "FallbackTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        let tracks = F.tracks(3)

        init(policy: RecoveryPolicy = RecoveryPolicy(delays: Array(repeating: .milliseconds(1), count: 5), stallTimeout: .seconds(30))) {
            let urls = Dictionary(uniqueKeysWithValues: tracks.map { ($0.id, URL(string: "https://music.example.com/\($0.id)")!) })
            sources = FallbackSources(FallbackClient(originals: urls, conversions: urls))
            coordinator = PlaybackCoordinator(engine: engine, sources: sources,
                                              store: PlaybackStateStore(baseDirectory: folder.appending(path: "state")), policy: policy)
            log = PlaybackEventLog(directory: folder.appending(path: "log", directoryHint: .isDirectory))
            coordinator.eventLog = log
        }

        var client: FallbackClient { sources.client }

        func start() async -> Bool {
            await coordinator.activate(scope: CoordinatorHarness.scope)
            coordinator.play(tracks, startAt: 0)
            return await T.waitUntil { !engine.items.isEmpty }
        }

        /// The current item fails; true once the song is opened again (a new window).
        func failAndReopen(_ failure: PlaybackFailure = .network) async -> Bool {
            let opened = engine.openedCounts.count
            engine.fail(0, failure)
            return await T.waitUntil { engine.openedCounts.count > opened && !engine.items.isEmpty }
        }

        /// Starts and fails the first song twice: its third try is open at AAC 128 (not playing yet).
        func fallBack() async -> Bool {
            guard await start() else { return false }
            for _ in 0..<2 {
                guard await failAndReopen() else { return false }
            }
            return coordinator.playsAtFallbackQuality && lastAsk?.quality == .aac128
        }

        /// The qualities song `index` was asked for, in order.
        func qualities(of index: Int) -> [AudioQuality] { client.asks(of: tracks[index]).map { $0.quality } }

        /// The current song's last ask.
        var lastAsk: FallbackClient.Ask? { client.asks(of: tracks[0]).last }

        func lines() throws -> [String] { try T.logLines(log) }

        func fallbackLines() throws -> [String] { try lines().filter { $0.contains(" fallback ") } }
    }

    @Test func theThirdTryAsksForAAC128AndTheNextSongTheNormalQuality() async throws {
        let h = Harness()
        let started = await h.start()
        #expect(started)
        #expect(h.lastAsk == .init(trackID: h.tracks[0].id, start: 0, forced: false, quality: .original))
        let second = await h.failAndReopen()
        #expect(second)
        #expect(h.lastAsk?.quality == .original, "the second try at the normal quality")
        #expect(!h.coordinator.playsAtFallbackQuality)
        let third = await h.failAndReopen()
        #expect(third)
        #expect(h.lastAsk == .init(trackID: h.tracks[0].id, start: 0, forced: true, quality: .aac128))
        #expect(h.coordinator.playsAtFallbackQuality)
        #expect(h.engine.items[0].source.bitRate == 128_000)
        #expect(h.coordinator.delivery == .transcode(startSeconds: 0))
        #expect(h.coordinator.status == .recovering(attempt: 2, maxAttempts: 5), "the try's own status line keeps priority")
        let chosen = try h.fallbackLines().map { $0.split(separator: " ", maxSplits: 1)[1] }
        #expect(chosen == ["fallback aac128 chosen (connection), try 3, network failures 2"])

        h.engine.report(.playing)
        #expect(h.coordinator.status == .playing)
        #expect(h.coordinator.playsAtFallbackQuality)
        let tag = PlaybackEventLog.tag(h.engine.items[0].id)
        let fallback1 = try h.fallbackLines()
        #expect(fallback1.last?.hasSuffix(" fallback aac128 plays \(tag)") == true)
        // The songs opened ahead ask for the normal quality (in each of the three windows: the
        // first open and the two retries).
        #expect(h.qualities(of: 1) == [.original, .original, .original])
        #expect(h.client.asks(of: h.tracks[1]).allSatisfy { !$0.forced })
        h.engine.report(.playing)
        let fallback2 = try h.fallbackLines()
        #expect(fallback2.count == 2, "its first sound is logged once")

        h.engine.finishCurrent()
        #expect(h.coordinator.current?.track.id == h.tracks[1].id)
        #expect(!h.coordinator.playsAtFallbackQuality, "this song only")
        #expect(h.coordinator.delivery == .direct)
        #expect(h.qualities(of: 2) == [.original, .original, .original])
        h.coordinator.pause()
    }

    @Test func aServerFailureAmongTheTriesKeepsTheNormalQualityToTheGiveUp() async throws {
        let h = Harness()
        let started = await h.start()
        #expect(started)
        let second = await h.failAndReopen(.server)
        #expect(second)
        for _ in 0..<4 {
            let again = await h.failAndReopen()
            #expect(again)
        }
        h.engine.fail(0, .network)
        #expect(h.coordinator.status == .failed(.network))
        #expect(h.client.asks(of: h.tracks[0]).count == 6, "the first open and five retries, as today")
        #expect(h.client.asks(of: h.tracks[0]).allSatisfy { $0.quality == .original && !$0.forced })
        #expect(!h.coordinator.playsAtFallbackQuality)
        let fallback3 = try h.fallbackLines()
        #expect(fallback3.isEmpty)
        #expect(h.coordinator.current?.track.id == h.tracks[0].id, "never a skip")
    }

    /// The third try's address check fails for the network (the server unreachable): no fallback
    /// then; the fourth try's answers, and that try is the first at AAC 128.
    @Test func anAddressCheckThatDoesntAnswerWaitsForOneThatDoes() async throws {
        let h = Harness()
        h.sources.failingReverifies = [1]
        let started = await h.start()
        #expect(started)
        let second = await h.failAndReopen()
        #expect(second)
        let fourth = await h.failAndReopen()
        #expect(fourth)
        #expect(h.sources.reverifies == 2)
        #expect(h.qualities(of: 0) == [.original, .original, .aac128])
        #expect(h.coordinator.playsAtFallbackQuality)
        let fallback4 = try h.fallbackLines()
        #expect(fallback4.last?.hasSuffix(" fallback aac128 chosen (connection), try 4, network failures 3") == true)
        h.coordinator.pause()
    }

    @Test func aDownloadThatFailedNeverFallsBack() async throws {
        let h = Harness()
        let files = FakeLocalFiles()
        files.files = [h.tracks[0].id: URL(filePath: "/tmp/FinMusicTests/Pinned/s/u/\(h.tracks[0].id).flac")]
        h.coordinator.localFiles = files
        let started = await h.start()
        #expect(started)
        #expect(h.engine.items[0].source.delivery == .local)
        let second = await h.failAndReopen()
        #expect(second)
        #expect(h.engine.items[0].source.delivery == .direct, "the retry uses the server")
        let third = await h.failAndReopen()
        #expect(third)
        #expect(h.qualities(of: 0) == [.original, .original])
        #expect(!h.coordinator.playsAtFallbackQuality)
        let fallback5 = try h.fallbackLines()
        #expect(fallback5.isEmpty)
        h.coordinator.pause()
    }

    @Test func aSongAlreadyAskedForAtAAC128HasNoFallback() async throws {
        let h = Harness()
        h.coordinator.streamQuality = .aac128
        let started = await h.start()
        #expect(started)
        for _ in 0..<3 {
            let again = await h.failAndReopen()
            #expect(again)
        }
        #expect(h.qualities(of: 0) == Array(repeating: .aac128, count: 4))
        #expect(h.client.asks(of: h.tracks[0]).allSatisfy { !$0.forced }, "asked as before")
        #expect(!h.coordinator.playsAtFallbackQuality)
        let fallback6 = try h.fallbackLines()
        #expect(fallback6.isEmpty)
        h.coordinator.pause()
    }

    /// The tries count from the song's last sound (`attempt` starts again when it plays): a song
    /// that played and stalls again needs two more failed tries before the fallback.
    @Test func aSongThatPlayedCountsItsTriesAgain() async throws {
        let h = Harness()
        let started = await h.start()
        #expect(started)
        let second = await h.failAndReopen()
        #expect(second)
        h.engine.report(.playing)
        let afterPlay = await h.failAndReopen()
        #expect(afterPlay)
        #expect(h.lastAsk?.quality == .original, "the first try since it played")
        let third = await h.failAndReopen()
        #expect(third)
        #expect(h.lastAsk?.quality == .aac128)
        #expect(h.coordinator.playsAtFallbackQuality)
        // Once at the fallback, it stays there for the song, also after it played and failed again.
        h.engine.report(.playing)
        let later = await h.failAndReopen()
        #expect(later)
        #expect(h.lastAsk?.quality == .aac128)
        let fallback7 = try h.fallbackLines()
        #expect(fallback7.filter { $0.contains(" chosen ") }.count == 1)
        h.coordinator.pause()
    }

    /// A scrub of the fallback song asks for its conversion at AAC 128 from there; pause and play
    /// keep it; "Try Again" after the give-up asks for AAC 128 again (the song didn't change).
    @Test func theFallbackStaysForTheSongThroughAScrubAPauseAndTryAgain() async throws {
        let h = Harness()
        let started = await h.start()
        #expect(started)
        for _ in 0..<2 {
            let again = await h.failAndReopen()
            #expect(again)
        }
        h.engine.report(.playing)
        h.engine.time(10)
        h.coordinator.seek(to: 60)
        let reopened = await T.waitUntil { h.lastAsk?.start == 60 }
        #expect(reopened)
        #expect(h.lastAsk == .init(trackID: h.tracks[0].id, start: 60, forced: true, quality: .aac128))
        #expect(h.coordinator.playsAtFallbackQuality)
        h.coordinator.pause()
        #expect(h.coordinator.playsAtFallbackQuality)
        h.coordinator.play()
        #expect(h.coordinator.playsAtFallbackQuality)

        for _ in 0..<5 {
            let again = await h.failAndReopen()
            #expect(again)
        }
        h.engine.fail(0, .network)
        #expect(h.coordinator.status == .failed(.network))
        let fallback8 = try h.fallbackLines()
        #expect(fallback8.last?.hasSuffix(" fallback aac128 gave up (network), try 6") == true)
        let asks = h.client.asks(of: h.tracks[0]).count
        h.coordinator.play()
        let retried = await T.waitUntil { h.client.asks(of: h.tracks[0]).count > asks }
        #expect(retried)
        #expect(h.lastAsk?.quality == .aac128)
        #expect(h.coordinator.playsAtFallbackQuality)
        h.coordinator.pause()
    }

    /// Offline, a failure waits for the network and spends no try, so no fallback; when the network
    /// returns the tries start again.
    @Test func offlineWaitsForTheNetworkWithoutAFallback() async throws {
        let h = Harness()
        let started = await h.start()
        #expect(started)
        let second = await h.failAndReopen()
        #expect(second)
        h.coordinator.isNetworkAvailable = false
        h.engine.fail(0, .network)
        #expect(h.coordinator.status == .waitingForNetwork)
        h.coordinator.isNetworkAvailable = true
        h.coordinator.networkBecameAvailable()
        let back = await T.waitUntil { !h.engine.items.isEmpty }
        #expect(back)
        #expect(h.lastAsk?.quality == .original)
        let next = await h.failAndReopen()
        #expect(next)
        #expect(h.lastAsk?.quality == .original, "the second try since the network returned")
        #expect(!h.coordinator.playsAtFallbackQuality)
        let fallback9 = try h.fallbackLines()
        #expect(fallback9.isEmpty)
        h.coordinator.pause()
    }

    // MARK: - Where the fallback ends, and where it stays (the review of increment 5)

    /// A sign-out or account switch: the restored song is asked for at the normal quality.
    @Test func aScopeChangeEndsTheFallback() async throws {
        let h = Harness()
        let fell = await h.fallBack()
        #expect(fell)
        h.engine.report(.playing)
        h.coordinator.pause()
        await h.coordinator.flush()
        await h.coordinator.activate(scope: nil)
        #expect(!h.coordinator.playsAtFallbackQuality)
        await h.coordinator.activate(scope: CoordinatorHarness.scope)
        #expect(h.coordinator.current?.track.id == h.tracks[0].id, "the saved queue")
        #expect(!h.coordinator.playsAtFallbackQuality)
        let asks = h.client.asks(of: h.tracks[0]).count
        h.coordinator.play()
        let opened = await T.waitUntil { h.client.asks(of: h.tracks[0]).count > asks }
        #expect(opened)
        #expect(h.lastAsk == .init(trackID: h.tracks[0].id, start: 0, forced: false, quality: .original))
        #expect(!h.coordinator.playsAtFallbackQuality)
        h.coordinator.pause()

        // Removing the server's data ends it too.
        let other = Harness()
        let fellAgain = await other.fallBack()
        #expect(fellAgain)
        await other.coordinator.deleteData(forServer: CoordinatorHarness.scope.serverID)
        #expect(!other.coordinator.playsAtFallbackQuality)
    }

    /// The same for the older rules of a song: a forced transcode after an undecodable original,
    /// a conversion that failed to decode too, and a download that failed.
    @Test func aScopeChangeEndsTheSongsOtherRules() async throws {
        let h = Harness()
        let started = await h.start()
        #expect(started)
        let forced = await h.failAndReopen(.unsupportedFormat)
        #expect(forced)
        #expect(h.lastAsk?.forced == true)
        h.engine.fail(0, .unsupportedFormat)
        #expect(h.coordinator.status == .failed(.unsupportedFormat), "the conversion failed to decode too")
        await h.coordinator.flush()
        await h.coordinator.activate(scope: nil)
        await h.coordinator.activate(scope: CoordinatorHarness.scope)
        let asks = h.client.asks(of: h.tracks[0]).count
        h.coordinator.play()
        let opened = await T.waitUntil { h.client.asks(of: h.tracks[0]).count > asks }
        #expect(opened)
        #expect(h.lastAsk?.forced == false, "the original again")
        let retried = await h.failAndReopen(.unsupportedFormat)
        #expect(retried, "a conversion again, not a give-up: \(h.coordinator.status)")
        #expect(h.lastAsk?.forced == true)
        h.coordinator.pause()

        let d = Harness()
        let files = FakeLocalFiles()
        files.files = [d.tracks[0].id: URL(filePath: "/tmp/FinMusicTests/Pinned/s/u/\(d.tracks[0].id).flac")]
        d.coordinator.localFiles = files
        let dStarted = await d.start()
        #expect(dStarted)
        let fromServer = await d.failAndReopen(.other)
        #expect(fromServer)
        #expect(d.engine.items[0].source.delivery == .direct, "the failed download is skipped")
        d.coordinator.pause()
        await d.coordinator.flush()
        await d.coordinator.activate(scope: nil)
        await d.coordinator.activate(scope: CoordinatorHarness.scope)
        d.coordinator.play()
        let reopened = await T.waitUntil { !d.engine.items.isEmpty }
        #expect(reopened)
        #expect(d.engine.items.first?.source.delivery == .local, "the download again")
        d.coordinator.pause()
    }

    /// A returning network and another verified address keep the song at the fallback.
    @Test func theFallbackStaysThroughANetworkChangeAndAnAddressChange() async throws {
        let h = Harness()
        let fell = await h.fallBack()
        #expect(fell)
        #expect(h.coordinator.status == .recovering(attempt: 2, maxAttempts: 5))
        let asks = h.client.asks(of: h.tracks[0]).count
        h.coordinator.networkBecameAvailable()
        let reloaded = await T.waitUntil { h.client.asks(of: h.tracks[0]).count > asks }
        #expect(reloaded)
        #expect(h.lastAsk == .init(trackID: h.tracks[0].id, start: 0, forced: true, quality: .aac128))
        #expect(h.coordinator.playsAtFallbackQuality)

        h.engine.report(.playing)
        let checks = h.sources.checks.count
        h.coordinator.serverAddressChanged()
        let connected = await T.waitUntil { h.sources.checks.count > checks }
        #expect(connected)
        #expect(h.coordinator.playsAtFallbackQuality)
        h.coordinator.seek(to: 60)
        #expect(h.lastAsk == .init(trackID: h.tracks[0].id, start: 60, forced: true, quality: .aac128))
        h.coordinator.pause()
    }

    /// A dead transfer of the fallback song is continued at AAC 128 (the bit rate of what plays).
    @Test func aContinuationOfTheFallbackSongIsAtAAC128() async throws {
        let h = Harness()
        let fell = await h.fallBack()
        #expect(fell)
        h.engine.report(.playing)
        h.engine.continuation = 20
        h.engine.loseTransfer()
        #expect(h.engine.continuedBitRates == [128_000])
        #expect(h.engine.continuedDeliveries == [.transcode(startSeconds: 20)])
        #expect(h.lastAsk == .init(trackID: h.tracks[0].id, start: 20, forced: true, quality: .aac128))
        h.coordinator.pause()
    }

    /// A scrub into the song's last `endZone` seconds: the conversion from 10 s before the end is
    /// asked at AAC 128 too.
    @Test func aScrubIntoTheLastSecondsOfTheFallbackSongIsAtAAC128() async throws {
        let h = Harness()
        h.engine.startsInside = true
        let fell = await h.fallBack()
        #expect(fell)
        h.engine.report(.playing)
        h.coordinator.seek(to: 175)
        let last = Array(h.client.asks(of: h.tracks[0]).suffix(2))
        #expect(last == [.init(trackID: h.tracks[0].id, start: 175, forced: true, quality: .aac128),
                         .init(trackID: h.tracks[0].id, start: 170, forced: true, quality: .aac128)])
        #expect(h.engine.items[0].source.delivery == .transcode(startSeconds: 170))
        #expect(h.engine.items[0].source.bitRate == 128_000)
        #expect(h.coordinator.playsAtFallbackQuality)
        h.coordinator.pause()
    }

    /// A server failure, then the song plays: the tries since then are all the network's, so the
    /// third of them falls back.
    @Test func aFailureBeforeTheSongPlayedDoesntCountAfterIt() async throws {
        let h = Harness()
        let started = await h.start()
        #expect(started)
        let afterServer = await h.failAndReopen(.server)
        #expect(afterServer)
        h.engine.report(.playing)
        for _ in 0..<2 {
            let again = await h.failAndReopen()
            #expect(again)
        }
        #expect(h.lastAsk == .init(trackID: h.tracks[0].id, start: 0, forced: true, quality: .aac128))
        #expect(h.coordinator.playsAtFallbackQuality)
        let chosen = try h.fallbackLines()
        #expect(chosen.count == 1 && chosen[0].hasSuffix(" chosen (connection), try 3, network failures 2"), "\(chosen)")
        h.coordinator.pause()
    }

    /// An undecodable original's retry counts against the fallback until the song plays; then the
    /// conversion it is forced to falls back to AAC 128 after two network failures.
    @Test func aFormatRetryCountsAgainstTheFallbackUntilTheSongPlays() async throws {
        let h = Harness()
        let started = await h.start()
        #expect(started)
        let converted = await h.failAndReopen(.unsupportedFormat)
        #expect(converted)
        for _ in 0..<2 {
            let again = await h.failAndReopen()
            #expect(again)
        }
        #expect(h.lastAsk == .init(trackID: h.tracks[0].id, start: 0, forced: true, quality: .original), "no fallback yet")
        #expect(!h.coordinator.playsAtFallbackQuality)
        h.engine.report(.playing)
        for _ in 0..<2 {
            let again = await h.failAndReopen()
            #expect(again)
        }
        #expect(h.lastAsk == .init(trackID: h.tracks[0].id, start: 0, forced: true, quality: .aac128))
        #expect(h.coordinator.playsAtFallbackQuality)
        h.coordinator.pause()
    }

    /// A failure of one song doesn't count against the next.
    @Test func theNextSongStartsWithoutTheLastOnesFailures() async throws {
        let h = Harness()
        let started = await h.start()
        #expect(started)
        let afterServer = await h.failAndReopen(.server)
        #expect(afterServer)
        h.coordinator.next()
        let moved = await T.waitUntil { h.coordinator.current?.track.id == h.tracks[1].id && !h.engine.items.isEmpty }
        #expect(moved)
        for _ in 0..<2 {
            let again = await h.failAndReopen()
            #expect(again)
        }
        #expect(h.qualities(of: 1).last == .aac128, "\(h.qualities(of: 1))")
        #expect(h.coordinator.playsAtFallbackQuality)
        h.coordinator.pause()
    }

    /// A cellular quality above AAC 128 falls back too.
    @Test func aCellularAAC256SongFallsBackToAAC128() async throws {
        let h = Harness()
        h.coordinator.streamQuality = .aac256
        let started = await h.start()
        #expect(started)
        for _ in 0..<2 {
            let again = await h.failAndReopen()
            #expect(again)
        }
        #expect(h.qualities(of: 0) == [.aac256, .aac256, .aac128])
        #expect(h.lastAsk?.forced == true)
        #expect(h.engine.items[0].source.bitRate == 128_000)
        #expect(h.coordinator.playsAtFallbackQuality)
        h.coordinator.pause()
    }

    /// The song's download finishes while it plays at the fallback: the next reopen (a scrub, a
    /// retry) plays the file, and the fallback ends for the song (the user's answer U1).
    @Test func aDownloadThatFinishesEndsTheFallback() async throws {
        let h = Harness()
        let files = FakeLocalFiles()
        h.coordinator.localFiles = files
        let fell = await h.fallBack()
        #expect(fell)
        h.engine.report(.playing)
        files.files = [h.tracks[0].id: URL(filePath: "/tmp/FinMusicTests/Pinned/s/u/\(h.tracks[0].id).flac")]
        let asks = h.client.asks(of: h.tracks[0]).count
        h.coordinator.seek(to: 60)
        #expect(h.engine.items[0].source.delivery == .local)
        #expect(h.engine.items[0].startPosition == 60)
        #expect(h.client.asks(of: h.tracks[0]).count == asks, "the server isn't asked")
        #expect(!h.coordinator.playsAtFallbackQuality)
        let lines = try h.lines()
        #expect(lines.contains { $0.hasSuffix(" fallback aac128 ended (local)") }, "\(lines)")
        #expect(lines.last { $0.contains(" open ") }?.hasSuffix(" local at 60.0 quality original") == true)

        // On a retry too.
        let r = Harness()
        let retryFiles = FakeLocalFiles()
        r.coordinator.localFiles = retryFiles
        let fellAgain = await r.fallBack()
        #expect(fellAgain)
        retryFiles.files = [r.tracks[0].id: URL(filePath: "/tmp/FinMusicTests/Pinned/s/u/\(r.tracks[0].id).flac")]
        let reopened = await r.failAndReopen()
        #expect(reopened)
        #expect(r.engine.items[0].source.delivery == .local)
        #expect(!r.coordinator.playsAtFallbackQuality)
        r.coordinator.pause()
    }

    /// A transcode forced because the original can't be decoded still keeps the download out.
    @Test func aForcedTranscodeStillKeepsTheDownloadOut() async throws {
        let h = Harness()
        let files = FakeLocalFiles()
        h.coordinator.localFiles = files
        let started = await h.start()
        #expect(started)
        let converted = await h.failAndReopen(.unsupportedFormat)
        #expect(converted)
        files.files = [h.tracks[0].id: URL(filePath: "/tmp/FinMusicTests/Pinned/s/u/\(h.tracks[0].id).flac")]
        h.coordinator.seek(to: 60)
        #expect(h.engine.items[0].source.delivery == .transcode(startSeconds: 60))
        h.coordinator.pause()
    }

    /// The same song started again from its beginning (tapped again, repeat one) asks for the
    /// normal quality (the user's answer U2).
    @Test func theSameSongStartedAgainAsksTheNormalQuality() async throws {
        let h = Harness()
        let fell = await h.fallBack()
        #expect(fell)
        h.engine.report(.playing)
        let entry = try #require(h.coordinator.current?.id)
        h.coordinator.jump(to: entry)
        #expect(h.coordinator.current?.id == entry)
        #expect(!h.coordinator.playsAtFallbackQuality)
        #expect(h.lastAsk == .init(trackID: h.tracks[0].id, start: 0, forced: false, quality: .original))

        let r = Harness()
        let fellAgain = await r.fallBack()
        #expect(fellAgain)
        r.engine.report(.playing)
        r.coordinator.setRepeatMode(.one)
        #expect(r.qualities(of: 0).last == .original, "the repeat is opened ahead at the normal quality")
        r.engine.finishCurrent()
        #expect(r.coordinator.current?.track.id == r.tracks[0].id)
        #expect(!r.coordinator.playsAtFallbackQuality)
        #expect(r.coordinator.delivery == .direct)
        r.coordinator.pause()
    }

    /// A reset of the media services keeps the song, and with it the fallback.
    @Test func aMediaServicesResetKeepsTheFallback() async throws {
        let h = Harness()
        let fell = await h.fallBack()
        #expect(fell)
        h.engine.report(.playing)
        h.coordinator.mediaServicesWereReset()
        #expect(h.coordinator.playsAtFallbackQuality)
        let asks = h.client.asks(of: h.tracks[0]).count
        h.coordinator.play()
        let opened = await T.waitUntil { h.client.asks(of: h.tracks[0]).count > asks }
        #expect(opened)
        #expect(h.lastAsk == .init(trackID: h.tracks[0].id, start: 0, forced: true, quality: .aac128))
        #expect(h.coordinator.playsAtFallbackQuality)
        h.coordinator.pause()
    }

    /// Offline, a fallback song whose download finished plays the file when it is opened again
    /// (here after a media services reset): no wait for the network.
    @Test func aFinishedDownloadOfTheFallbackSongPlaysOffline() async throws {
        let h = Harness()
        let files = FakeLocalFiles()
        h.coordinator.localFiles = files
        let fell = await h.fallBack()
        #expect(fell)
        h.engine.report(.playing)
        files.files = [h.tracks[0].id: URL(filePath: "/tmp/FinMusicTests/Pinned/s/u/\(h.tracks[0].id).flac")]
        h.coordinator.isNetworkAvailable = false
        h.coordinator.mediaServicesWereReset()
        h.coordinator.play()
        #expect(h.coordinator.status != .waitingForNetwork)
        #expect(h.engine.items.first?.source.delivery == .local)
        #expect(!h.coordinator.playsAtFallbackQuality)
        h.coordinator.pause()
    }

    /// After a download ended the fallback and then failed, the same song can fall back again, and
    /// its first sound at the fallback is logged again.
    @Test func aSecondFallbackOfTheSameSongLogsItsFirstSoundAgain() async throws {
        let h = Harness()
        let files = FakeLocalFiles()
        h.coordinator.localFiles = files
        let fell = await h.fallBack()
        #expect(fell)
        h.engine.report(.playing)
        files.files = [h.tracks[0].id: URL(filePath: "/tmp/FinMusicTests/Pinned/s/u/\(h.tracks[0].id).flac")]
        h.coordinator.seek(to: 60)
        #expect(h.engine.items[0].source.delivery == .local)
        // The file fails: the server again, and the song plays from it.
        let fromServer = await h.failAndReopen(.other)
        #expect(fromServer)
        h.engine.report(.playing)
        for _ in 0..<2 {
            let again = await h.failAndReopen()
            #expect(again)
        }
        #expect(h.coordinator.playsAtFallbackQuality)
        h.engine.report(.playing)
        let lines = try h.fallbackLines()
        #expect(lines.filter { $0.contains(" chosen ") }.count == 2, "\(lines)")
        #expect(lines.filter { $0.contains(" plays ") }.count == 2, "\(lines)")
        h.coordinator.pause()
    }
}
