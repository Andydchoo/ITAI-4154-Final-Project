import Foundation
import Testing
@testable import JellyfinMusicCore

/// Records what the coordinator asks of the player and lets tests play the engine's part.
@MainActor
final class FakePlayerEngine: PlayerEngine {
    /// How often the coordinator said the app came forward.
    private(set) var becameActive = 0
    func appBecameActive() { becameActive += 1 }

    /// When the current song's data last arrived from the server; tests set it.
    var lastDataAt: ContinuousClock.Instant?

    /// How often the coordinator asked the engine to check what its streams go through.
    private(set) var streamChecks = 0
    func checkStreams() { streamChecks += 1 }

    var onEvent: (@MainActor (PlayerEngineEvent) -> Void)?
    private(set) var items: [PlayerItemSpec] = []
    private(set) var isPlaying = false
    private(set) var setItemsCalls = 0
    /// How many items each `setItems` had, in order (0: the coordinator dropped them).
    private(set) var itemCounts: [Int] = []
    /// The same without the drops: how many items each window opened with.
    var openedCounts: [Int] { itemCounts.filter { $0 > 0 } }
    private(set) var seeks: [Double] = []
    private(set) var volumes: [UUID: Float] = [:]

    func setItems(_ items: [PlayerItemSpec]) {
        self.items = items
        setItemsCalls += 1
        itemCounts.append(items.count)
        for item in items { volumes[item.id] = item.volume }
    }

    func play() { isPlaying = true }
    func pause() { isPlaying = false }

    private(set) var rebuilds = 0
    func rebuild() {
        rebuilds += 1
        isPlaying = false
        setItems([])
    }

    /// With `holdsSeeks`, a seek finishes only when `finishSeeks()` is called, like a real
    /// player that is still fetching the new position.
    var holdsSeeks = false
    private var heldSeeks: [CheckedContinuation<Bool, Never>] = []

    func seek(to seconds: Double) async -> Bool {
        seeks.append(seconds)
        guard holdsSeeks else { return seekResult }
        return await withCheckedContinuation { heldSeeks.append($0) }
    }

    /// What a seek that isn't held answers (false: the engine couldn't make it).
    var seekResult = true
    /// The answer to `canSeekInPlace(to:)` (an engine that keeps what has arrived of a converted
    /// song); nil: the protocol's default, false.
    var seeksInPlace: ((Double) -> Bool)?
    /// The stream seconds the coordinator asked that about.
    private(set) var inPlaceAsked: [Double] = []
    func canSeekInPlace(to seconds: Double) -> Bool {
        inPlaceAsked.append(seconds)
        return seeksInPlace?(seconds) ?? false
    }

    /// The answer to `canStartInsideStream(of:)`; nil: the protocol's default, false.
    var startsInside: Bool?
    /// The sources the coordinator asked that about.
    private(set) var startInsideAsked: [StreamSource] = []
    func canStartInsideStream(of source: StreamSource) -> Bool {
        startInsideAsked.append(source)
        return startsInside ?? false
    }

    /// The answer to `continuationPoint()` (stream seconds); nil: none, as the default engines'.
    var continuation: Double?
    /// The sources the coordinator handed to `continueCurrent(with:)`, in order.
    private(set) var continuedWith: [StreamSource] = []
    func continuationPoint() -> Double? { continuation }
    func continueCurrent(with source: StreamSource) { continuedWith.append(source) }
    var continuedDeliveries: [StreamDelivery] { continuedWith.map { $0.delivery } }
    var continuedBitRates: [Int?] { continuedWith.map { $0.bitRate } }
    /// The engine found the current item's transfer dead after the app came forward.
    func loseTransfer() { onEvent?(.transferLost(items[0].id)) }

    func finishSeeks(returning done: Bool = true) {
        let held = heldSeeks
        heldSeeks = []
        for continuation in held { continuation.resume(returning: done) }
    }

    func setVolume(_ volume: Float, forItem id: UUID) {
        volumes[id] = volume
        if let index = items.firstIndex(where: { $0.id == id }) { items[index].volume = volume }
    }

    // The engine's own behavior:

    /// The current item played to its end.
    func finishCurrent() {
        items.removeFirst()
        onEvent?(.advanced(to: items.first?.id))
    }

    func fail(_ index: Int = 0, _ failure: PlaybackFailure = .network) {
        let id = items[index].id
        if index == 0 {
            items = []
            isPlaying = false
        } else {
            items.removeSubrange(index...)
        }
        onEvent?(.failed(id, failure))
    }

    func report(_ state: PlayerEngineState) { onEvent?(.state(state)) }
    func time(_ seconds: Double) { onEvent?(.time(items[0].id, seconds)) }
}

/// Stream client with predictable URLs; follows the real direct-play policy.
struct FakeStreamClient: StreamClient {
    var artworkData: Data?
    /// Transcodes every song, like a cellular quality setting.
    var transcodes = false
    var serverID: String? { "server" }

    func artwork(for track: Track, size: ArtworkRequest.Size) async throws -> Data? {
        track.imageTag == nil ? nil : artworkData
    }

    func source(for track: Track, startAt seconds: Double, forceTranscode: Bool) throws -> StreamSource {
        let direct = !forceTranscode && !transcodes && DirectPlayPolicy.canPlayDirectly(container: track.container)
        let delivery: StreamDelivery = direct ? .direct : .transcode(startSeconds: seconds)
        return StreamSource(
            trackID: track.id, url: URL(string: "https://music.example.com/Audio/\(track.id)/stream")!,
            headers: ["Authorization": "MediaBrowser Token=\"t\""], delivery: delivery
        )
    }
}

@MainActor
final class FakePlaybackSources: PlaybackSourceProvider {
    var error: (any Error)?
    var artworkData: Data?
    /// Requests wait until `releaseHanging()`, like a connection attempt that never answers.
    var hangs = false
    /// The clients handed out from now on transcode every song (a cellular quality).
    var transcodes = false
    private(set) var requests: [Bool] = []
    private var hanging: [CheckedContinuation<Void, Never>] = []

    func streamClient(for scope: LibraryScope, reverify: Bool) async throws -> any StreamClient {
        requests.append(reverify)
        if hangs {
            await withCheckedContinuation { hanging.append($0) }
        }
        if let error { throw error }
        return FakeStreamClient(artworkData: artworkData, transcodes: transcodes)
    }

    func releaseHanging() {
        let waiting = hanging
        hanging = []
        waiting.forEach { $0.resume() }
    }
}

@MainActor
struct CoordinatorHarness {
    let engine = FakePlayerEngine()
    let sources = FakePlaybackSources()
    let directory: URL
    let store: PlaybackStateStore
    let coordinator: PlaybackCoordinator
    static let scope = LibraryScope(serverID: FakeLibraryServer.hex("sv", 1), userID: FakeLibraryServer.hex("us", 1))

    init(policy: RecoveryPolicy = RecoveryPolicy(delays: [.milliseconds(1), .milliseconds(1), .milliseconds(1)],
                                                 stallTimeout: .milliseconds(30)),
         directory: URL? = nil) {
        self.directory = directory ?? FileManager.default.temporaryDirectory.appending(path: "CoordinatorTests-\(UUID().uuidString)")
        store = PlaybackStateStore(baseDirectory: self.directory)
        coordinator = PlaybackCoordinator(engine: engine, sources: sources, store: store, policy: policy)
    }

    func activate() async {
        await coordinator.activate(scope: Self.scope)
    }

    /// Titles of the songs in the engine, current first.
    var engineTitles: [String] {
        engine.items.map { item in coordinator.queue.items.first { $0.id == item.entryID }?.track.title ?? "?" }
    }

    func eventually(_ what: String = "", _ condition: () -> Bool) async {
        for _ in 0..<400 where !condition() {
            try? await Task.sleep(for: .milliseconds(5))
        }
        #expect(condition(), "timed out: \(what)")
    }
}

@MainActor
@Suite("Playback coordinator", .serialized)
struct PlaybackCoordinatorTests {
    typealias F = PlaybackFixtures

    /// A queue of `count` songs, started: the window is whole at once. With `playing` the engine
    /// reports that, as most tests want it; without, the first song is still loading.
    private func started(_ count: Int = 5, startAt: Int = 0, harness: CoordinatorHarness = CoordinatorHarness(),
                         playing: Bool = true) async -> CoordinatorHarness {
        await harness.activate()
        harness.coordinator.play(F.tracks(count), startAt: startAt)
        await harness.eventually("window loaded") { !harness.engine.items.isEmpty }
        if playing { harness.engine.report(.playing) }
        return harness
    }

    // MARK: - Media services reset (Phase 08 re-check)

    @Test func aMediaServicesResetPausesOnTheSameSongAndOpensItOnANewPlayer() async {
        let h = await started(3)
        h.engine.report(.playing)
        h.engine.time(42)
        let requests = h.sources.requests.count
        h.coordinator.mediaServicesWereReset()
        #expect(h.engine.rebuilds == 1)
        #expect(h.engine.items.isEmpty, "the orphaned items are gone")
        #expect(!h.coordinator.wantsToPlay && h.coordinator.status == .paused)
        #expect(h.coordinator.current?.track.title == "Song 1" && h.coordinator.elapsed == 42, "queue and position kept")

        h.coordinator.play()
        await h.eventually("reopened") { !h.engine.items.isEmpty }
        #expect(h.sources.requests.count == requests + 1, "a fresh stream client")
        #expect(h.engineTitles == ["Song 1", "Song 2", "Song 3"])
        #expect(h.engine.items[0].startPosition == 42)
        #expect(h.engine.isPlaying)
    }

    // MARK: - Window

    @Test func playLoadsTheCurrentSongAndTwoLookAheadItems() async {
        let h = await started(playing: false)
        #expect(h.engineTitles == ["Song 1", "Song 2", "Song 3"])
        #expect(h.engine.isPlaying)
        #expect(h.coordinator.status == .loading)
        #expect(h.sources.requests == [false])
        h.engine.report(.playing)
        #expect(h.coordinator.status == .playing)
        #expect(h.engineTitles == ["Song 1", "Song 2", "Song 3"])
        #expect(h.coordinator.delivery == .direct)
    }

    @Test func naturalAdvanceRefillsTheWindowAndKeepsBufferedItems() async {
        let h = await started()
        let buffered = h.engine.items[1...2].map(\.id)
        h.engine.finishCurrent()
        #expect(h.coordinator.current?.track.title == "Song 2")
        #expect(h.engineTitles == ["Song 2", "Song 3", "Song 4"])
        #expect(Array(h.engine.items[0...1].map(\.id)) == buffered, "already buffered items are reused")
        #expect(h.coordinator.elapsed == 0)
    }

    @Test func repeatOneQueuesTheSameEntryAsSeparateItems() async {
        let h = await started(3)
        h.coordinator.setRepeatMode(.one)
        #expect(h.engineTitles == ["Song 1", "Song 1", "Song 1"])
        #expect(Set(h.engine.items.map(\.id)).count == 3)
        h.engine.finishCurrent()
        #expect(h.coordinator.current?.track.title == "Song 1")
        #expect(h.engine.items.count == 3)
        h.coordinator.setRepeatMode(.off)
        #expect(h.engineTitles == ["Song 1", "Song 2", "Song 3"])
    }

    @Test func repeatAllWrapsTheWindowAtTheEnd() async {
        let h = await started(3, startAt: 2)
        #expect(h.engineTitles == ["Song 3"])
        h.coordinator.setRepeatMode(.all)
        #expect(h.engineTitles == ["Song 3", "Song 1", "Song 2"])
    }

    @Test func queueEditsRefillTheLookAheadWithoutTouchingTheCurrentItem() async {
        let h = await started()
        let current = h.engine.items[0].id
        h.coordinator.playNext([F.track(9)])
        #expect(h.engineTitles == ["Song 1", "Song 9", "Song 2"])
        h.coordinator.moveUpNext(fromOffsets: IndexSet(integer: 0), toOffset: 3)
        #expect(h.engineTitles == ["Song 1", "Song 2", "Song 3"])
        let second = h.coordinator.queue.upNext.first!.id
        h.coordinator.remove([second])
        #expect(h.engineTitles == ["Song 1", "Song 3", "Song 9"])
        h.coordinator.clearUpNext()
        #expect(h.engineTitles == ["Song 1"])
        h.coordinator.addToQueue([F.track(7)])
        #expect(h.engineTitles == ["Song 1", "Song 7"])
        #expect(h.engine.items[0].id == current)
    }

    @Test func manualSkipMovesToTheBufferedNextItem() async {
        let h = await started()
        let next = h.engine.items[1].id
        h.coordinator.next()
        #expect(h.engine.items[0].id == next)
        #expect(h.engineTitles == ["Song 2", "Song 3", "Song 4"])
        #expect(h.coordinator.current?.track.title == "Song 2")
    }

    @Test func previousRestartsAfterThreeSecondsOtherwiseGoesBack() async {
        let h = await started(5, startAt: 2)
        h.engine.time(10)
        h.coordinator.previous()
        #expect(h.coordinator.current?.track.title == "Song 3")
        await h.eventually("seek") { h.engine.seeks == [0] }

        h.engine.time(1)
        h.coordinator.previous()
        #expect(h.coordinator.current?.track.title == "Song 2")
        #expect(h.engineTitles == ["Song 2", "Song 3", "Song 4"])
    }

    @Test func jumpPlaysAnUpNextEntry() async {
        let h = await started()
        let entry = h.coordinator.queue.items[3].id
        h.coordinator.jump(to: entry)
        #expect(h.engineTitles == ["Song 4", "Song 5"])
    }

    @Test func endOfQueuePausesAndKeepsTheQueue() async {
        let h = await started(2)
        h.engine.finishCurrent()
        h.engine.finishCurrent()
        #expect(!h.coordinator.wantsToPlay)
        #expect(h.coordinator.status == .paused)
        #expect(h.coordinator.queue.items.count == 2)
        #expect(h.coordinator.current?.track.title == "Song 2")
    }

    // MARK: - Recovery

    @Test func aFailedSongIsRetriedFromItsPositionAndNeverSkipped() async {
        let h = await started()
        h.engine.time(42)
        h.engine.fail(0, .network)
        #expect(h.coordinator.status == .recovering(attempt: 1, maxAttempts: 3))
        #expect(h.coordinator.current?.track.title == "Song 1")
        await h.eventually("retried") { !h.engine.items.isEmpty }
        #expect(h.engineTitles.first == "Song 1")
        #expect(h.engine.items[0].startPosition == 42)
        #expect(h.sources.requests == [false], "first retry reuses the client")

        h.engine.fail(0, .network)
        await h.eventually("second retry") { !h.engine.items.isEmpty }
        #expect(h.sources.requests == [false, true], "from the second retry the aliases are verified again")
        h.engine.fail(0, .network)
        await h.eventually("third retry") { !h.engine.items.isEmpty }
        h.engine.fail(0, .network)
        #expect(h.coordinator.status == .failed(.network))
        #expect(!h.coordinator.wantsToPlay)
        #expect(h.engine.items.isEmpty)
        #expect(h.coordinator.current?.track.title == "Song 1", "the queue stays on the failed song")
        #expect(h.coordinator.elapsed == 42)
    }

    @Test func playAfterGivingUpRetriesWithFreshAliasChecks() async {
        let h = await started()
        for _ in 0..<3 {
            h.engine.fail(0, .server)
            await h.eventually { !h.engine.items.isEmpty }
        }
        h.engine.fail(0, .server)
        #expect(h.coordinator.status == .failed(.server))
        h.coordinator.play()
        await h.eventually("reloaded") { !h.engine.items.isEmpty }
        #expect(h.sources.requests.last == true)
        #expect(h.engineTitles.first == "Song 1")
    }

    @Test func undecodableOriginalIsRetriedAsATranscode() async {
        let h = await started()
        h.engine.time(30)
        h.engine.fail(0, .unsupportedFormat)
        await h.eventually("transcode") { !h.engine.items.isEmpty }
        #expect(h.engine.items[0].source.delivery == .transcode(startSeconds: 30))
        #expect(h.engine.items[0].startPosition == 0, "a transcode starts at the position itself")
        #expect(h.coordinator.delivery == .transcode(startSeconds: 30))
        h.engine.fail(0, .unsupportedFormat)
        #expect(h.coordinator.status == .failed(.unsupportedFormat))
    }

    @Test func anExpiredSessionStopsAtOnce() async {
        let h = CoordinatorHarness()
        h.sources.error = ConnectionError.sessionExpired
        await h.activate()
        h.coordinator.play(F.tracks(2))
        await h.eventually { h.coordinator.status == .failed(.sessionExpired) }
        #expect(h.engine.items.isEmpty)
        #expect(h.coordinator.current?.track.title == "Song 1")
    }

    @Test func networkReturningRetriesAWaitingRecoveryAtOnce() async {
        let h = await started(harness: CoordinatorHarness(policy: RecoveryPolicy(delays: [.seconds(60), .seconds(60)])))
        h.engine.fail(0, .network)
        #expect(h.coordinator.status == .recovering(attempt: 1, maxAttempts: 2))
        h.coordinator.networkBecameAvailable()
        await h.eventually("retried without waiting") { !h.engine.items.isEmpty }
        #expect(h.sources.requests.last == true)
    }

    @Test func aRetryThatOnlyWaitsForDataStillMovesOnToTheNextAttempt() async {
        // iPhone, 2026-10-22: offline, the retry reopened the song, the player waited for data
        // forever, and "Reconnecting… (1 of 5)" never changed.
        let h = await started()
        h.engine.fail(0, .network)
        await h.eventually("retry opened the song") { !h.engine.items.isEmpty }
        h.engine.report(.waiting)
        await h.eventually("the stalled retry counts as a failure") {
            if case .recovering(let attempt, _) = h.coordinator.status { attempt >= 2 } else { h.coordinator.status == .failed(.network) }
        }
    }

    /// A stall watch started near the end of a song must not outlive a gapless advance into
    /// the next one. Before, the old watch stayed registered (its generation check made it a
    /// no-op), so the next song's own stall was never watched and "Loading…" could stay.
    @Test func aStallAfterAGaplessAdvanceIsStillDetected() async {
        let h = await started(3)
        h.engine.report(.playing)
        h.engine.report(.waiting)
        #expect(h.coordinator.status == .buffering, "a stall watch runs for Song 1")
        h.engine.finishCurrent()
        #expect(h.coordinator.current?.track.title == "Song 2")
        h.engine.report(.waiting)
        #expect(h.coordinator.status == .buffering)
        let calls = h.engine.setItemsCalls
        await h.eventually("the stall of Song 2 is treated as a failure") { h.engine.setItemsCalls > calls }
    }

    @Test func offlineASongThatIsNotDownloadedWaitsForTheNetworkAndPlaysWhenItReturns() async {
        let h = CoordinatorHarness()
        await h.activate()
        h.coordinator.isNetworkAvailable = false
        h.coordinator.play(F.tracks(3))
        #expect(h.coordinator.status == .waitingForNetwork)
        #expect(h.sources.requests.isEmpty, "no attempt while there is no network")
        #expect(h.engine.items.isEmpty)
        #expect(h.coordinator.queue.current?.track.title == "Song 1", "never skipped")

        h.coordinator.isNetworkAvailable = true
        h.coordinator.networkBecameAvailable()
        await h.eventually("plays once the network is back") { !h.engine.items.isEmpty }
        #expect(h.sources.requests == [true], "the server's addresses are checked again")
        #expect(h.coordinator.wantsToPlay)
        #expect(h.engineTitles.first == "Song 1")
    }

    @Test func losingTheNetworkDuringPlaybackWaitsInsteadOfUsingUpAttempts() async {
        let h = await started()
        h.engine.time(42)
        h.coordinator.isNetworkAvailable = false
        h.engine.fail(0, .network)
        #expect(h.coordinator.status == .waitingForNetwork)
        h.coordinator.isNetworkAvailable = true
        h.coordinator.networkBecameAvailable()
        await h.eventually("resumed") { !h.engine.items.isEmpty }
        #expect(h.engine.items.first?.startPosition == 42, "resumes where it stopped")
    }

    @Test func theNetworkReturningRetriesEvenWhileAConnectionAttemptHangs() async {
        let h = await started(harness: CoordinatorHarness(policy: RecoveryPolicy(delays: [.seconds(60), .seconds(60)])))
        h.engine.fail(0, .network)
        h.sources.hangs = true
        h.coordinator.networkBecameAvailable()
        await h.eventually("first network retry asked") { h.sources.requests.count == 2 }
        // The network changes again (e.g. Wi-Fi to cellular) while that attempt hangs.
        h.coordinator.networkBecameAvailable()
        await h.eventually("asked again") { h.sources.requests.count == 3 }
        h.sources.hangs = false
        h.sources.releaseHanging()
        await h.eventually("plays") { !h.engine.items.isEmpty }
        #expect(h.engineTitles.first == "Song 1")
    }

    /// F27-3 (iPhone, 2026-11-14): a song that was paused while it was still opening failed
    /// hours later, when the app next ran. The failure started a recovery although nothing
    /// wanted to play; its retry then did nothing for the same reason, and the player showed
    /// "Reconnecting… (1 of 5)" until the user pressed play.
    @Test func aFailureWhilePausedDoesNotStartARecoveryThatNeverRuns() async {
        let h = await started(harness: CoordinatorHarness(policy: RecoveryPolicy(delays: [.milliseconds(1)])))
        h.engine.report(.playing)
        h.engine.time(42)
        h.coordinator.pause()
        #expect(!h.coordinator.wantsToPlay && h.coordinator.status == .paused)
        let requests = h.sources.requests.count

        h.engine.fail(0, .network)
        try? await Task.sleep(for: .milliseconds(50))
        #expect(h.coordinator.status == .paused, "paused stays paused: nothing is reconnecting, got \(h.coordinator.status)")
        #expect(!h.coordinator.wantsToPlay)
        #expect(h.engine.items.isEmpty, "the failed item is gone")
        #expect(h.sources.requests.count == requests, "and nothing is asked of the server")
        #expect(h.coordinator.current?.track.title == "Song 1" && h.coordinator.elapsed == 42, "queue and position kept")

        // The next play opens the song again where it was, through a fresh stream client (the
        // address in use now, not the one the failed item was opened with).
        h.coordinator.play()
        await h.eventually("reopened") { !h.engine.items.isEmpty }
        #expect(h.engineTitles.first == "Song 1" && h.coordinator.wantsToPlay)
        #expect(h.sources.requests.count == requests + 1, "a fresh stream client")
    }

    /// F27-5 (iPhone, 2026-11-14): a 90 MB original over a remote address took 20 s to arrive
    /// (the iPhone's player reads such a file whole before it plays). The stall watch ended it
    /// at 20 s as a network failure, and the retry fetched all of it again: 41 s to the music,
    /// half of it under "Reconnecting…". A song whose data is still arriving isn't stalled.
    @Test func aSongWhoseDataIsStillArrivingIsNotEndedByTheStallWatch() async {
        // 300 ms with data every 50 ms: a main-actor hiccup of a few tens of ms (other suites on
        // the main actor, seen in Phase 34) can't stretch a gap past the timeout; 60 ms with 20 ms
        // steps could.
        let h = await started(harness: CoordinatorHarness(policy: RecoveryPolicy(delays: [.milliseconds(1)], stallTimeout: .milliseconds(300))))
        h.engine.lastDataAt = .now
        h.engine.report(.waiting)
        #expect(h.coordinator.status == .buffering)
        let requests = h.sources.requests.count
        let opened = h.engine.items.first?.id

        // Data keeps arriving for four times the stall timeout.
        for _ in 0..<25 {
            h.engine.lastDataAt = .now
            try? await Task.sleep(for: .milliseconds(50))
        }
        #expect(h.coordinator.status == .buffering, "still waiting for the song, got \(h.coordinator.status)")
        #expect(h.sources.requests.count == requests && h.engine.items.first?.id == opened, "the song wasn't opened again")

        // Then nothing arrives any more: after the stall timeout it is a network failure as before.
        await h.eventually("ended as stalled") { h.engine.items.first?.id != opened }
        #expect(h.coordinator.wantsToPlay)
    }

    /// The same watch without any word about data (a local file, an engine that doesn't
    /// know): the timeout alone decides, as before.
    @Test func aSongThatNeverStartsIsEndedByTheStallWatch() async {
        let h = await started(harness: CoordinatorHarness(policy: RecoveryPolicy(delays: [.milliseconds(1)], stallTimeout: .milliseconds(30))))
        h.engine.report(.waiting)
        let opened = h.engine.items.first?.id
        await h.eventually("ended as stalled") { h.engine.items.first?.id != opened }
    }

    /// F27-6 (iPhone, 2026-11-15): a song paused for an hour was resumed without a scene
    /// coming forward, then skipped. What the player's streams went through had died with the
    /// suspension (iOS takes a suspended app's socket) and nothing checked it for 24 s: the song
    /// didn't play and the next one ran without sound. Play and every move to another song ask the
    /// engine to check its transfers, as a scene coming forward does.
    @Test func playAndSkipsCheckWhatTheStreamsGoThrough() async {
        let h = await started(3)
        h.engine.report(.playing)
        h.coordinator.pause()
        let before = h.engine.streamChecks

        h.coordinator.play()
        #expect(h.engine.streamChecks == before + 1, "a resume checks")
        h.coordinator.next()
        #expect(h.engine.streamChecks == before + 2, "a skip checks")
        h.coordinator.previous()
        #expect(h.engine.streamChecks == before + 3, "so does going back")
        h.coordinator.pause()
        #expect(h.engine.streamChecks == before + 3, "a pause doesn't")
    }

    /// The songs after the current one come in the same `setItems` as it, before it plays (the
    /// engine opens them only once the current song is safe: `OwnPlayerEngine`), and stay as they
    /// are when it plays.
    @Test func theSongsAfterTheCurrentOneComeWithItBeforeItPlays() async {
        let h = CoordinatorHarness()
        h.engine.lastDataAt = .now
        _ = await started(5, harness: h, playing: false)
        #expect(h.engine.openedCounts.first == 3)
        #expect(h.engineTitles == ["Song 1", "Song 2", "Song 3"])

        // The first sound, with data of the song still arriving, gives the engine nothing more:
        // no second window, the same items (the window was whole before it played).
        let ids = h.engine.items.map(\.id)
        let callsBefore = h.engine.setItemsCalls
        h.engine.report(.playing)
        #expect(h.engine.setItemsCalls == callsBefore)
        #expect(h.engine.items.map(\.id) == ids)

        // A pick of a song outside the window is opened with the songs after it at once too.
        let calls = h.engine.setItemsCalls
        h.coordinator.jump(to: h.coordinator.queue.items[3].id)
        let after = Array(h.engine.itemCounts.dropFirst(calls))
        #expect(after.filter { $0 > 0 }.first == 2)
        #expect(h.engineTitles == ["Song 4", "Song 5"])
    }

    @Test func aRecentNetworkFailureIsRetriedWhenTheNetworkReturns() async {
        let h = await started(harness: CoordinatorHarness(policy: RecoveryPolicy(delays: [.milliseconds(1)])))
        h.engine.fail(0, .network)
        await h.eventually("retry opened") { !h.engine.items.isEmpty }
        h.engine.fail(0, .network)
        #expect(h.coordinator.status == .failed(.network))
        #expect(!h.coordinator.wantsToPlay)
        h.coordinator.networkBecameAvailable()
        await h.eventually("tries again") { !h.engine.items.isEmpty }
        #expect(h.coordinator.wantsToPlay)
        #expect(h.engineTitles.first == "Song 1")
    }

    /// F09-7 (iPhone, 2026-10-27): after Airplane Mode, the song opened over cellular just
    /// before Wi-Fi joined, never started, and hung until the 20 s stall timeout. A network
    /// change now opens a song that never started again, with fresh address checks.
    @Test func aSongThatNeverStartedIsOpenedAgainWhenTheNetworkChanges() async {
        let h = await started(3, playing: false)
        h.engine.report(.waiting)
        #expect(h.coordinator.status == .buffering)
        let requests = h.sources.requests.count
        let opened = h.engine.items.first?.id
        h.coordinator.networkBecameAvailable()
        await h.eventually("opened again") { h.engine.items.first.map { $0.id != opened } == true }
        #expect(h.sources.requests.count == requests + 1 && h.sources.requests.last == true)
        #expect(h.engineTitles.first == "Song 1" && h.coordinator.wantsToPlay)
    }

    /// A song that already played and is only buffering is left to the engine, whose fetcher
    /// retries its transfer by itself (the rule from the Phase 08 network-switch checks on the
    /// iPhone, made with Apple's player then).
    @Test func aSongThatPlayedIsNotReopenedWhenTheNetworkChanges() async {
        // A stall timeout far beyond the wait below: with the usual 30 ms, the stall watch
        // sometimes reopened the song first (about 3 runs in 20, Phase 10).
        let h = await started(3, harness: CoordinatorHarness(policy: RecoveryPolicy(
            delays: [.milliseconds(1), .milliseconds(1), .milliseconds(1)], stallTimeout: .seconds(10))))
        h.engine.report(.playing)
        h.engine.time(30)
        h.engine.report(.waiting)
        let requests = h.sources.requests.count
        let opened = h.engine.items.first?.id
        h.coordinator.networkBecameAvailable()
        try? await Task.sleep(for: .milliseconds(30))
        #expect(h.sources.requests.count == requests)
        #expect(h.engine.items.first?.id == opened)
    }

    /// F09-7: a transcode chosen only for the network's quality (cellular) is retried as the
    /// network now asks (Wi-Fi: the original file), not forced to stay a transcode.
    @Test func aRetryFollowsTheCurrentQualityInsteadOfKeepingATranscode() async {
        let h = CoordinatorHarness(policy: RecoveryPolicy(delays: [.milliseconds(1), .milliseconds(1)]))
        h.sources.transcodes = true
        await h.activate()
        h.coordinator.play(F.tracks(2))
        await h.eventually("opened") { !h.engine.items.isEmpty }
        #expect(h.engine.items.first?.source.delivery == .transcode(startSeconds: 0))
        h.sources.transcodes = false
        // A server failure first: after two network failures the third try would be the AAC 128
        // fallback for the connection instead (Phase 36, decision 6; `ConnectionFallbackCoordinatorTests`).
        h.engine.fail(0, .server)
        await h.eventually("retry opened") { !h.engine.items.isEmpty }
        // The first retry reuses the client it had, so it's still a transcode.
        h.engine.fail(0, .network)
        await h.eventually("second retry with a fresh client") { h.engine.items.first?.source.delivery == .direct }
    }

    /// A transcode forced because the original can't be decoded stays one after a network
    /// failure.
    @Test func aTranscodeForcedByTheFormatStaysForcedAfterANetworkFailure() async {
        let h = await started(2, harness: CoordinatorHarness(policy: RecoveryPolicy(delays: [.milliseconds(1), .milliseconds(1)])))
        h.engine.fail(0, .unsupportedFormat)
        await h.eventually("transcode") { h.engine.items.first?.source.delivery == .transcode(startSeconds: 0) }
        h.engine.fail(0, .network)
        await h.eventually("retry opened") { !h.engine.items.isEmpty }
        #expect(h.engine.items.first?.source.delivery == .transcode(startSeconds: 0))
    }

    @Test func aPausedSongIsNotStartedByTheNetworkReturning() async {
        let h = await started(harness: CoordinatorHarness(policy: RecoveryPolicy(delays: [.milliseconds(1)])))
        h.engine.fail(0, .network)
        await h.eventually("retry opened") { !h.engine.items.isEmpty }
        h.engine.fail(0, .network)
        h.coordinator.pause()
        let requests = h.sources.requests.count
        h.coordinator.networkBecameAvailable()
        try? await Task.sleep(for: .milliseconds(30))
        #expect(h.sources.requests.count == requests)
        #expect(!h.coordinator.wantsToPlay)
    }

    @Test func songsOpenedAfterAnAddressChangeUseTheNewAddress() async {
        let h = await started()
        #expect(h.sources.requests == [false])
        h.coordinator.serverAddressChanged()
        await h.eventually("asked for a client on the new address") { h.sources.requests.count == 2 }
        #expect(h.sources.requests.last == false, "the account model already verified it")
        #expect(h.engineTitles.first == "Song 1", "the current song keeps playing")
    }

    @Test func pausingCancelsARecovery() async {
        let h = await started(harness: CoordinatorHarness(policy: RecoveryPolicy(delays: [.milliseconds(20)])))
        h.engine.fail(0, .network)
        h.coordinator.pause()
        try? await Task.sleep(for: .milliseconds(60))
        #expect(h.engine.items.isEmpty)
        #expect(h.coordinator.status == .paused)
    }

    @Test func aLongStallCountsAsANetworkFailure() async {
        let h = await started()
        h.engine.report(.playing)
        h.engine.report(.waiting)
        #expect(h.coordinator.status == .buffering)
        await h.eventually("stall detected") {
            if case .recovering = h.coordinator.status { true } else { false }
        }
        h.engine.report(.playing)
    }

    @Test func aFailedLookAheadItemIsOpenedWhenItsTurnComes() async {
        let h = await started()
        h.engine.fail(1, .network)
        #expect(h.engineTitles == ["Song 1"])
        h.coordinator.playNext([F.track(9)])
        #expect(h.engineTitles == ["Song 1"], "look-ahead stays suspended while it fails")
        h.engine.finishCurrent()
        await h.eventually("next opened") { !h.engine.items.isEmpty }
        #expect(h.coordinator.current?.track.title == "Song 9")
        h.engine.report(.playing)
        #expect(h.engineTitles == ["Song 9", "Song 2", "Song 3"])
    }

    // MARK: - Seeking, volume, time

    @Test func seekingATranscodeRequestsANewOneFromTheTarget() async {
        let h = CoordinatorHarness()
        await h.activate()
        h.coordinator.play([F.track(1, container: "ogg"), F.track(2)])
        await h.eventually { !h.engine.items.isEmpty }
        #expect(h.engine.items[0].source.delivery == .transcode(startSeconds: 0))
        let before = h.engine.items[0].id
        h.coordinator.seek(to: 95)
        #expect(h.engine.items[0].id != before)
        #expect(h.engine.items[0].source.delivery == .transcode(startSeconds: 95))
        #expect(h.engine.seeks.isEmpty)
        h.engine.time(5)
        #expect(h.coordinator.elapsed == 100, "elapsed adds the transcode's start offset")
    }

    /// C3 (Phase 35): an engine that keeps what has arrived of a converted song is asked, in the
    /// stream's own seconds, and seeks in place when it says yes; else the song is opened again
    /// as before. A target before the conversion's start isn't in the stream: not asked.
    @Test func anEngineThatHoldsThePartSeeksAConvertedSongInPlace() async {
        let h = CoordinatorHarness()
        await h.activate()
        h.coordinator.play([F.track(1, container: "ogg"), F.track(2)])
        await h.eventually { !h.engine.items.isEmpty }
        let first = h.engine.items[0].id
        h.engine.seeksInPlace = { $0 < 100 }
        h.engine.time(5)

        h.coordinator.seek(to: 95)
        #expect(h.engine.inPlaceAsked == [95])
        #expect(h.engine.items[0].id == first, "the same item: nothing was opened again")
        #expect(h.coordinator.elapsed == 95)
        await h.eventually("seek sent") { h.engine.seeks == [95] }
        await h.eventually("seek finished") {
            h.engine.time(96)
            return h.coordinator.elapsed == 96
        }

        // Past what the engine holds: opened again at the target, as without the question.
        h.coordinator.seek(to: 150)
        #expect(h.engine.inPlaceAsked == [95, 150])
        #expect(h.engine.items[0].id != first)
        #expect(h.engine.items[0].source.delivery == .transcode(startSeconds: 150))
        #expect(h.engine.seeks == [95], "no seek for it")

        // In a song converted from 2:30 the engine's seconds are the stream's.
        let second = h.engine.items[0].id
        h.engine.seeksInPlace = { _ in true }
        h.coordinator.seek(to: 160)
        #expect(h.engine.inPlaceAsked.last == 10)
        await h.eventually("seek sent") { h.engine.seeks == [95, 10] }
        #expect(h.engine.items[0].id == second)
        await h.eventually("seek finished") {
            h.engine.time(10.5)
            return h.coordinator.elapsed == 160.5
        }

        // Before the conversion's start: not in the stream, so not asked, and opened again there.
        let asked = h.engine.inPlaceAsked.count
        h.coordinator.seek(to: 120)
        #expect(h.engine.inPlaceAsked.count == asked)
        #expect(h.engine.items[0].source.delivery == .transcode(startSeconds: 120))
        #expect(h.engine.seeks == [95, 10])
    }

    /// The engine said yes and then couldn't seek (its item changed in between): the song is
    /// opened again at the target, so the position asked for is still reached.
    @Test func aSeekInPlaceTheEngineCouldNotMakeOpensTheSongAgain() async {
        let h = CoordinatorHarness()
        await h.activate()
        h.coordinator.play([F.track(1, container: "ogg"), F.track(2)])
        await h.eventually { !h.engine.items.isEmpty }
        let first = h.engine.items[0].id
        h.engine.seeksInPlace = { _ in true }
        h.engine.seekResult = false
        h.coordinator.seek(to: 95)
        #expect(h.engine.items[0].id == first)
        await h.eventually("opened again") { h.engine.items.first?.source.delivery == .transcode(startSeconds: 95) }
        #expect(h.engine.items[0].id != first)
        #expect(h.coordinator.elapsed == 95)
    }

    /// Two quick scrubs that the engine can't make after all: the song is opened again once, for
    /// the later one, at the position as it stands (not at the first one's place, and not twice).
    @Test func ofTwoSeeksInPlaceThatFailOnlyTheLatestOpensTheSongAgain() async {
        let h = CoordinatorHarness()
        await h.activate()
        h.coordinator.play([F.track(1, container: "ogg"), F.track(2)])
        await h.eventually { !h.engine.items.isEmpty }
        let first = h.engine.items[0].id
        h.engine.seeksInPlace = { _ in true }
        h.engine.holdsSeeks = true
        h.coordinator.seek(to: 40)
        h.coordinator.seek(to: 95)
        await h.eventually("both seeks sent") { h.engine.seeks == [40, 95] }
        let opens = h.engine.setItemsCalls
        h.engine.finishSeeks(returning: false)
        await h.eventually("opened again") { h.engine.items.first?.source.delivery == .transcode(startSeconds: 95) }
        #expect(h.engine.items[0].id != first)
        #expect(h.engine.setItemsCalls == opens + 1, "once, not once per seek")
        #expect(h.coordinator.elapsed == 95)
        try? await Task.sleep(for: .milliseconds(50))
        #expect(h.engine.setItemsCalls == opens + 1)
        #expect(h.engine.items.first?.source.delivery == .transcode(startSeconds: 95))
    }

    /// An original is never asked about: it seeks by itself.
    @Test func anOriginalSeeksInPlaceWithoutTheQuestion() async {
        let h = await started()
        h.engine.seeksInPlace = { _ in false }
        h.coordinator.seek(to: 120)
        await h.eventually("seek sent") { h.engine.seeks == [120] }
        #expect(h.engine.inPlaceAsked.isEmpty)
        // And a converted song on an engine that says nothing (the default) is opened again.
        let other = CoordinatorHarness()
        await other.activate()
        other.coordinator.play([F.track(1, container: "ogg")])
        await other.eventually { !other.engine.items.isEmpty }
        other.coordinator.seek(to: 30)
        #expect(other.engine.inPlaceAsked == [30])
        #expect(other.engine.seeks.isEmpty)
        #expect(other.engine.items[0].source.delivery == .transcode(startSeconds: 30))
    }

    @Test func timesReportedDuringASeekDontMoveThePositionBack() async {
        let h = await started()
        h.engine.time(10)
        h.engine.holdsSeeks = true
        h.coordinator.seek(to: 120)
        #expect(h.coordinator.elapsed == 120)
        await h.eventually("seek sent") { h.engine.seeks == [120] }
        h.engine.time(10.5)
        #expect(h.coordinator.elapsed == 120, "the player's old time is ignored until the seek is done")
        h.engine.finishSeeks()
        await h.eventually("seek finished") {
            h.engine.time(120.5)
            return h.coordinator.elapsed == 120.5
        }
    }

    @Test func seekingAnOriginalSeeksInPlace() async {
        let h = await started()
        h.coordinator.seek(to: 500)
        #expect(h.coordinator.elapsed == 180, "clamped to the song's duration")
        await h.eventually { h.engine.seeks == [180] }
    }

    @Test func normalizationToggleUpdatesQueuedItems() async {
        let h = await started()
        let expected = VolumeNormalization.linearFactor(dB: -6)
        #expect(h.engine.items.allSatisfy { abs($0.volume - expected) < 0.0001 })
        h.coordinator.normalizationEnabled = false
        #expect(h.engine.items.allSatisfy { h.engine.volumes[$0.id] == 1 })
        h.coordinator.normalizationEnabled = true
        #expect(h.engine.items.allSatisfy { abs(h.engine.volumes[$0.id]! - expected) < 0.0001 })
    }

    // MARK: - System events

    @Test func interruptionsPauseAndResumeOnlyWhenPlayingBefore() async {
        let h = await started()
        h.engine.report(.playing)
        h.coordinator.interruptionBegan()
        #expect(!h.coordinator.wantsToPlay && !h.engine.isPlaying)
        h.coordinator.interruptionEnded(shouldResume: true)
        #expect(h.coordinator.wantsToPlay && h.engine.isPlaying)

        h.coordinator.pause()
        h.coordinator.interruptionBegan()
        h.coordinator.interruptionEnded(shouldResume: true)
        #expect(!h.coordinator.wantsToPlay, "it wasn't playing before the interruption")

        h.coordinator.play()
        h.coordinator.interruptionBegan()
        h.coordinator.interruptionEnded(shouldResume: false)
        #expect(!h.coordinator.wantsToPlay)
    }

    @Test func losingTheOutputRoutePauses() async {
        let h = await started()
        h.coordinator.outputRouteLost()
        #expect(!h.coordinator.wantsToPlay && h.coordinator.status == .paused)
    }

    @Test func theSystemPausingThePlayerUpdatesTheButton() async {
        let h = await started()
        h.engine.report(.playing)
        h.engine.report(.paused)
        #expect(!h.coordinator.wantsToPlay)
        #expect(h.coordinator.status == .paused)
    }

    /// R2-2: the real player keeps playing into a buffered item without reporting anything.
    @Test func skippingToTheBufferedSongKeepsShowingPlaying() async {
        let h = await started()
        h.engine.report(.playing)
        h.coordinator.next()
        #expect(h.coordinator.status == .playing, "not \"Loading…\" while the next song plays")
        #expect(h.coordinator.wantsToPlay && h.engine.isPlaying)
        h.engine.report(.paused)
        #expect(!h.coordinator.wantsToPlay, "a system pause after the skip shows Play")
    }

    @Test func theSystemPausingWhileTheSongOpensShowsPlay() async {
        let h = await started(playing: false)
        #expect(h.coordinator.status == .loading)
        h.engine.report(.paused)
        #expect(!h.coordinator.wantsToPlay)
        #expect(h.coordinator.status == .paused)
        h.coordinator.togglePlayPause()
        #expect(h.coordinator.wantsToPlay && h.engine.isPlaying)
    }

    // MARK: - Persistence and accounts

    @Test func queueAndPositionSurviveARelaunch() async {
        let h = await started(4, startAt: 1)
        h.coordinator.setRepeatMode(.all)
        h.engine.time(77)
        h.coordinator.pause()
        await h.coordinator.flush()

        let relaunched = CoordinatorHarness(directory: h.directory)
        await relaunched.activate()
        #expect(relaunched.coordinator.queue == h.coordinator.queue)
        #expect(relaunched.coordinator.elapsed == 77)
        #expect(relaunched.coordinator.status == .paused)
        #expect(relaunched.engine.items.isEmpty, "nothing opens until play")
        relaunched.coordinator.play()
        await relaunched.eventually { !relaunched.engine.items.isEmpty }
        relaunched.engine.report(.playing)
        #expect(relaunched.engineTitles == ["Song 2", "Song 3", "Song 4"])
        #expect(relaunched.engine.items[0].startPosition == 77)
    }

    @Test func shufflingKeepsTheCurrentItemPlayingAndRefillsTheLookAhead() async {
        let h = await started(6, startAt: 2)
        let current = h.engine.items[0].id
        h.coordinator.makeShuffleSeed = { 4 }
        h.coordinator.recentTrackIDs = { [F.track(1).id] }
        h.coordinator.setShuffle(true)
        #expect(h.coordinator.isShuffled)
        #expect(h.engine.items[0].id == current, "the playing item isn't reopened")
        #expect(h.engine.isPlaying)
        let upNext = h.coordinator.queue.upNext.map(\.track.title)
        #expect(Set(upNext) == ["Song 1", "Song 2", "Song 4", "Song 5", "Song 6"])
        #expect(upNext.last == "Song 1", "recently heard songs go last")
        #expect(h.engineTitles == [["Song 3"], Array(upNext.prefix(2))].flatMap { $0 })
        h.coordinator.setShuffle(false)
        #expect(h.coordinator.queue.upNext.map(\.track.title) == ["Song 4", "Song 5", "Song 6"])
        #expect(h.engine.items[0].id == current)
    }

    @Test func aShuffledQueueHoldsAtMostTheShuffleLimit() async {
        #expect(PlaybackCoordinator.shuffleLimit == 5_000)
        let h = CoordinatorHarness()
        await h.activate()
        let tracks = F.tracks(PlaybackCoordinator.shuffleLimit + 10)
        h.coordinator.playShuffled(tracks, from: .songs)
        let queued = Set(h.coordinator.queue.items.map(\.track.id))
        #expect(h.coordinator.queue.items.count == PlaybackCoordinator.shuffleLimit)
        #expect(queued == Set(tracks.prefix(PlaybackCoordinator.shuffleLimit).map(\.id)), "the first songs of a longer list, shuffled")

        h.coordinator.playShuffled(F.tracks(8), from: .songs)
        #expect(h.coordinator.queue.items.count == 8, "a shorter list is shuffled whole")
    }

    @Test func aShuffledQueueSurvivesARelaunch() async {
        let h = CoordinatorHarness()
        await h.activate()
        h.coordinator.makeShuffleSeed = { 77 }
        h.coordinator.playShuffled(F.tracks(8), from: .songs)
        await h.eventually { !h.engine.items.isEmpty }
        h.coordinator.next()
        h.coordinator.pause()
        await h.coordinator.flush()

        let relaunched = CoordinatorHarness(directory: h.directory)
        await relaunched.activate()
        #expect(relaunched.coordinator.queue == h.coordinator.queue)
        #expect(relaunched.coordinator.isShuffled)
        #expect(relaunched.coordinator.queue.shuffle?.seed == 77)
        #expect(relaunched.coordinator.current?.id == h.coordinator.current?.id)
    }

    @Test func theQueueSourceSurvivesARelaunch() async {
        let h = CoordinatorHarness()
        await h.activate()
        let source = QueueSource.album(id: FakeLibraryServer.hex("al", 1), title: "Album")
        h.coordinator.play(F.tracks(3), startAt: 1, from: source)
        h.coordinator.addToQueue([F.track(9)])
        #expect(h.coordinator.queue.source == source)
        h.coordinator.pause()
        await h.coordinator.flush()

        let relaunched = CoordinatorHarness(directory: h.directory)
        await relaunched.activate()
        #expect(relaunched.coordinator.queue.source == source)
    }

    @Test func switchingAccountsStopsAndShowsTheOtherQueue() async {
        let h = await started()
        let other = LibraryScope(serverID: CoordinatorHarness.scope.serverID, userID: FakeLibraryServer.hex("us", 2))
        await h.coordinator.activate(scope: other)
        #expect(h.engine.items.isEmpty)
        #expect(h.coordinator.queue.isEmpty && h.coordinator.status == .idle)
        await h.coordinator.activate(scope: CoordinatorHarness.scope)
        await h.eventually("restored") { h.coordinator.queue.items.count == 5 }
        #expect(h.coordinator.status == .paused)
    }

    @Test func removingTheServerDeletesItsSavedQueue() async {
        let h = await started()
        await h.coordinator.flush()
        await h.coordinator.deleteData(forServer: CoordinatorHarness.scope.serverID)
        #expect(h.coordinator.queue.isEmpty && h.engine.items.isEmpty)
        #expect(await h.store.load(CoordinatorHarness.scope) == nil)
    }

    // MARK: - Artwork

    @Test func artworkComesFromTheAccountsServerBeforeAndDuringPlayback() async {
        let h = CoordinatorHarness()
        let jpeg = Data([0xFF, 0xD8, 0xFF])
        h.sources.artworkData = jpeg
        #expect(await h.coordinator.artwork(for: F.track(1), size: .row) == nil, "no account, no artwork")
        await h.activate()
        #expect(await h.coordinator.artwork(for: F.track(1), size: .row) == jpeg, "a restored queue shows art before play")
        h.coordinator.play(F.tracks(2))
        await h.eventually { !h.engine.items.isEmpty }
        #expect(await h.coordinator.artwork(for: F.track(2), size: .header) == jpeg)
    }

    @Test func aNewConnectionSignalsThatFailedArtworkCanBeRequestedAgain() async {
        let h = CoordinatorHarness()
        await h.activate()
        h.sources.error = ConnectionError.unreachable
        #expect(await h.coordinator.artwork(for: F.track(1), size: .row) == nil, "a failure is nil, not a crash or a hang")
        let before = h.coordinator.connectionRevision

        h.sources.error = nil
        h.sources.artworkData = Data([0xFF, 0xD8, 0xFF])
        h.coordinator.play(F.tracks(2))
        await h.eventually("new connection") { h.coordinator.connectionRevision > before }
        #expect(await h.coordinator.artwork(for: F.track(1), size: .row) == h.sources.artworkData)

        // A recovery with fresh alias checks (from the second retry) is a new connection too.
        let playing = h.coordinator.connectionRevision
        h.engine.fail()
        await h.eventually("first retry") { !h.engine.items.isEmpty }
        #expect(h.coordinator.connectionRevision == playing, "the first retry reuses the connection")
        h.engine.fail()
        await h.eventually("second retry") { h.sources.requests.last == true && !h.engine.items.isEmpty }
        #expect(h.coordinator.connectionRevision > playing)
    }

    @Test func nowPlayingObserverHearsAboutSongChanges() async {
        let h = await started()
        var calls = 0
        h.coordinator.onNowPlayingChange = { calls += 1 }
        h.engine.finishCurrent()
        #expect(calls >= 1)
        let afterAdvance = calls
        h.engine.time(3)
        #expect(calls == afterAdvance, "time updates alone don't refresh Now Playing")
    }
}
