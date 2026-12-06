import Foundation
import Testing
@testable import JellyfinMusicCore

/// The late-batch wait's sleeps, parked until a test fires them: no autoplay test depends on
/// wall-clock time for the wait.
@MainActor
final class HandTimers {
    /// What each sleep was asked for, in order.
    private(set) var durations: [Duration] = []
    private var parked: [CheckedContinuation<Void, Never>?] = []
    /// Sleeps that returned. The wait's own check after its sleep runs on the main actor right
    /// after this count goes up, without a suspension in between.
    private(set) var woke = 0
    /// Sleeps started so far (the wait's task starts its sleep a moment after the wait begins).
    var started: Int { parked.count }

    func sleep(_ duration: Duration) async {
        durations.append(duration)
        await withCheckedContinuation { parked.append($0) }
        woke += 1
    }

    /// Ends the `index`-th sleep.
    func fire(_ index: Int) {
        guard parked.indices.contains(index), let continuation = parked[index] else {
            Issue.record("no parked timer \(index)")
            return
        }
        parked[index] = nil
        continuation.resume()
    }

    /// Ends every sleep still parked, so none is left behind.
    func fireAll() {
        for index in parked.indices { if parked[index] != nil { fire(index) } }
    }
}

/// Plays the app's part of picking similar songs: records every request and answers it at
/// once (`immediate`) or when the test says so (`answer`).
@MainActor
final class FakeAutoplaySource {
    private(set) var requests: [AutoplayRequest] = []
    /// Answers every request at once when set; otherwise a request waits for `answer(_:)`.
    var immediate: ((AutoplayRequest) -> [Track])?
    private var held: [CheckedContinuation<AutoplayBatch, Never>] = []
    /// Requests that wait for their answer.
    var waiting: Int { held.count }

    /// The request made `index`-th, nil if there was none (a failed wait doesn't crash the run).
    func request(_ index: Int) -> AutoplayRequest? {
        requests.indices.contains(index) ? requests[index] : nil
    }

    /// Answers handed back to the coordinator. The coordinator's handling of an answer runs on
    /// the main actor right after this count goes up, without a suspension in between, so a
    /// test that sees the count has also seen the answer handled.
    private(set) var returned = 0

    func provide(_ request: AutoplayRequest) async -> AutoplayBatch {
        requests.append(request)
        let batch = if let immediate {
            AutoplayBatch(tracks: immediate(request), server: .notAsked, serverMilliseconds: nil)
        } else {
            await withCheckedContinuation { held.append($0) }
        }
        returned += 1
        return batch
    }

    /// Answers the oldest waiting request.
    func answer(_ tracks: [Track], server: AutoplayBatch.Server = .notAsked, milliseconds: Int? = nil) {
        guard !held.isEmpty else {
            Issue.record("no request waits for an answer")
            return
        }
        held.removeFirst().resume(returning: AutoplayBatch(tracks: tracks, server: server, serverMilliseconds: milliseconds))
    }

    /// The coordinator's late-batch timers (installed by the tests' harness).
    let timers = HandTimers()

    /// Answers whatever still waits (empty) and fires every parked timer, so no continuation is
    /// left behind.
    func releaseAll() {
        while !held.isEmpty { answer([]) }
        timers.fireAll()
    }
}

@MainActor
@Suite("Playback coordinator autoplay", .serialized)
struct PlaybackCoordinatorAutoplayTests {
    typealias F = PlaybackFixtures

    /// Songs the fake picks (ids and titles of their own: "Song 101" …).
    private static func picked(_ numbers: ClosedRange<Int>) -> [Track] { numbers.map { F.track($0) } }

    /// A signed-in coordinator whose autoplay asks `fake`; the late-batch wait is long unless given.
    private func harness(_ fake: FakeAutoplaySource, log: PlaybackEventLog? = nil,
                         directory: URL? = nil) async -> CoordinatorHarness {
        let h = CoordinatorHarness(directory: directory)
        let timers = fake.timers
        h.coordinator.autoplaySleep = { await timers.sleep($0) }
        h.coordinator.eventLog = log
        await h.activate()
        h.coordinator.autoplayProvider = { await fake.provide($0) }
        return h
    }

    /// Plays `tracks` from `startAt` and lets the engine report that it plays.
    private func start(_ h: CoordinatorHarness, _ tracks: [Track], startAt: Int = 0) async {
        h.coordinator.play(tracks, startAt: startAt)
        await h.eventually("window loaded") { !h.engine.items.isEmpty }
        h.engine.report(.playing)
    }

    /// Lets queued main-actor work (a refill's task) run.
    private func settle() async {
        try? await Task.sleep(for: .milliseconds(20))
    }

    /// Fires the `index`-th wait timer and waits until the wait has handled it.
    private func fire(_ fake: FakeAutoplaySource, _ index: Int, _ h: CoordinatorHarness) async {
        await h.eventually("timer \(index) parked") { fake.timers.started > index }
        let woke = fake.timers.woke
        fake.timers.fire(index)
        await h.eventually("timer \(index) handled") { fake.timers.woke > woke }
    }

    /// Waits until the coordinator has received `count` answers in all (so a check that nothing
    /// changed can't pass because the answer wasn't handled yet).
    private func handled(_ fake: FakeAutoplaySource, _ count: Int, _ h: CoordinatorHarness) async {
        await h.eventually("answer \(count) handled") { fake.returned >= count }
    }

    private static let otherScope = LibraryScope(serverID: CoordinatorHarness.scope.serverID, userID: FakeLibraryServer.hex("us", 2))

    /// Saves a paused queue of `tracks` at `position` for `scope` in `directory`, as an earlier session would.
    private func saveQueue(_ tracks: [Track], position: Double = 0, for scope: LibraryScope, in directory: URL) async {
        let earlier = CoordinatorHarness(directory: directory)
        await earlier.coordinator.activate(scope: scope)
        earlier.coordinator.play(tracks)
        await earlier.eventually("window loaded") { !earlier.engine.items.isEmpty }
        if position > 0 { earlier.engine.time(position) }
        earlier.coordinator.pause()
        await earlier.coordinator.flush()
    }

    /// Reads the saved queue of the main test account, as a relaunch would.
    private func savedQueue(_ h: CoordinatorHarness) async -> PlaybackQueue? {
        await h.store.load(CoordinatorHarness.scope)?.queue
    }

    private func titles(_ items: some Sequence<QueueItem>) -> [String] { items.map(\.track.title) }

    // MARK: - The trigger

    @Test func aOneSongQueueAsksAtOnceWithTheQueueAndTheNetworkState() async {
        let fake = FakeAutoplaySource()
        defer { fake.releaseAll() }
        let h = await harness(fake)
        await start(h, [F.track(1)])
        await h.eventually("asked") { fake.requests.count == 1 }
        let request = fake.request(0)
        #expect(request?.scope == CoordinatorHarness.scope)
        #expect(request?.seed == F.track(1))
        #expect(request?.queuedTrackIDs == [F.track(1).id])
        #expect(request?.downloadedOnly == false)
        #expect(request?.batchNumber == 0)
    }

    @Test func aTwelveSongQueueAsksOnlyWhenTwoRemainAfterTheCurrentOne() async {
        #expect(PlaybackCoordinator.autoplayThreshold == 2)
        let fake = FakeAutoplaySource()
        defer { fake.releaseAll() }
        let h = await harness(fake)
        await start(h, F.tracks(12))
        await settle()
        #expect(fake.requests.isEmpty)
        // Songs 1 to 8 end: Song 9 is current with three after it.
        for _ in 1...8 { h.engine.finishCurrent() }
        await settle()
        #expect(h.coordinator.current?.track.title == "Song 9")
        #expect(fake.requests.isEmpty, "three left after the current song: not yet")
        h.engine.finishCurrent()
        await h.eventually("asked with two left") { fake.requests.count == 1 }
        #expect(h.coordinator.current?.track.title == "Song 10")
        #expect(fake.requests.first?.seed == F.track(12))
        #expect(fake.requests.first?.queuedTrackIDs == Set(F.tracks(12).map(\.id)))
    }

    @Test func aSecondRefillComesWhenTwoOrFewerRemainSeededByTheSameOwnSongAndNeverTwoAtOnce() async {
        let fake = FakeAutoplaySource()
        defer { fake.releaseAll() }
        let h = await harness(fake)
        await start(h, F.tracks(2))
        await h.eventually("asked") { fake.requests.count == 1 }
        // Events that evaluate the trigger again while the refill is out ask nothing more.
        h.coordinator.play()
        h.coordinator.autoplayProvider = { await fake.provide($0) }
        await settle()
        #expect(fake.requests.count == 1 && fake.waiting == 1, "one refill at a time")

        fake.answer([F.track(101)])
        await h.eventually("asked again: two left after the current song") { fake.requests.count == 2 }
        let second = fake.request(1)
        #expect(second?.seed == F.track(2), "still the user's last own song")
        #expect(second?.batchNumber == 1)
        #expect(second?.queuedTrackIDs == Set([F.track(1).id, F.track(2).id, F.track(101).id]))
        #expect(titles(h.coordinator.queue.upcomingAutoplay) == ["Song 101"])
    }

    @Test func downloadedOnlyFollowsTheNetworkAndAnEmptyAnswerIsAskedAgainWhenItChanges() async {
        let fake = FakeAutoplaySource()
        defer { fake.releaseAll() }
        let h = await harness(fake)
        h.coordinator.isNetworkAvailable = false
        h.coordinator.play([F.track(1)])
        await h.eventually("asked") { fake.requests.count == 1 }
        #expect(fake.request(0)?.downloadedOnly == true)
        fake.answer([])
        await handled(fake, 1, h)
        #expect(fake.requests.count == 1)

        h.coordinator.isNetworkAvailable = true
        await h.eventually("asked again with the network back") { fake.requests.count == 2 }
        #expect(fake.request(1)?.downloadedOnly == false)
        #expect(fake.request(1)?.batchNumber == 0, "nothing was added yet")
    }

    @Test func anEmptyAnswerIsNotAskedAgainUntilTheSeedChanges() async {
        let fake = FakeAutoplaySource()
        defer { fake.releaseAll() }
        let h = await harness(fake)
        await start(h, [F.track(1)])
        await h.eventually("asked") { fake.requests.count == 1 }
        fake.answer([])
        await handled(fake, 1, h)
        // Events that evaluate the trigger again.
        h.coordinator.play()
        h.coordinator.autoplayProvider = { await fake.provide($0) }
        h.coordinator.setRepeatMode(.all)
        h.coordinator.setRepeatMode(.off)
        await settle()
        #expect(fake.requests.count == 1, "an empty answer for the same seed isn't asked again")

        h.coordinator.addToQueue([F.track(2)])
        await h.eventually("asked for the new seed") { fake.requests.count == 2 }
        #expect(fake.request(1)?.seed == F.track(2))
    }

    @Test func anAnswerWhoseSongsAreAllQueuedCountsAsEmpty() async {
        let fake = FakeAutoplaySource()
        defer { fake.releaseAll() }
        let h = await harness(fake)
        await start(h, F.tracks(2))
        await h.eventually("asked") { fake.requests.count == 1 }
        fake.answer([F.track(1), F.track(2)])
        await handled(fake, 1, h)
        h.coordinator.play()
        await settle()
        #expect(fake.requests.count == 1)
        #expect(h.coordinator.queue.autoplayEntryIDs.isEmpty)
    }

    @Test func aRestoredPausedQueueAsksOnlyAfterPlay() async {
        let first = CoordinatorHarness()
        await first.activate()
        first.coordinator.play(F.tracks(3))
        await first.eventually("window loaded") { !first.engine.items.isEmpty }
        first.coordinator.pause()
        await first.coordinator.flush()

        let fake = FakeAutoplaySource()
        defer { fake.releaseAll() }
        let h = CoordinatorHarness(directory: first.directory)
        h.coordinator.autoplayProvider = { await fake.provide($0) }
        await h.activate()
        #expect(h.coordinator.status == .paused && h.coordinator.queue.upNext.count == 2)
        // Events that evaluate the trigger, while still paused.
        h.coordinator.isNetworkAvailable = false
        h.coordinator.isNetworkAvailable = true
        h.coordinator.autoplayProvider = { await fake.provide($0) }
        await settle()
        #expect(fake.requests.isEmpty, "a restored, paused queue doesn't ask")

        h.coordinator.play()
        await h.eventually("asked once playing") { fake.requests.count == 1 }
        #expect(fake.request(0)?.seed == F.track(3))
    }

    // MARK: - A batch

    @Test func aBatchIsAppendedCappedWithoutQueuedOrRepeatedSongsAndTheEngineHoldsItNext() async {
        let fake = FakeAutoplaySource()
        defer { fake.releaseAll() }
        let h = await harness(fake)
        await start(h, F.tracks(3), startAt: 2)
        await h.eventually("asked") { fake.requests.count == 1 }
        let current = h.engine.items[0].id
        #expect(h.engineTitles == ["Song 3"])

        fake.answer([F.track(1), F.track(101), F.track(101)] + Self.picked(102...112))
        await h.eventually("applied") { !h.coordinator.queue.upcomingAutoplay.isEmpty }
        #expect(titles(h.coordinator.queue.upcomingAutoplay) == Self.picked(101...110).map(\.title),
                "at most 10, none queued already, none twice")
        #expect(h.coordinator.queue.autoplayEntryIDs.count == 10)
        #expect(titles(h.coordinator.queue.items.prefix(3)) == ["Song 1", "Song 2", "Song 3"])
        // Acceptance check 7: the first autoplayed song is the engine's next item.
        #expect(h.engineTitles == ["Song 3", "Song 101", "Song 102"])
        #expect(h.engine.items[0].id == current, "the playing item isn't reopened")
        #expect(h.engine.isPlaying && h.coordinator.wantsToPlay)
        await settle()
        #expect(fake.requests.count == 1, "ten left: no refill")
    }

    /// A downloaded song plays without a stream client; a batch of streamed songs after it gets
    /// one, so the first autoplayed song is opened ahead.
    @Test func aBatchAfterADownloadedSongIsOpenedAheadThroughANewConnection() async {
        let fake = FakeAutoplaySource()
        defer { fake.releaseAll() }
        let h = await harness(fake)
        let local = FakeLocalFiles()
        local.files[F.track(1).id] = URL(filePath: "/tmp/one.flac")
        h.coordinator.localFiles = local
        h.coordinator.play([F.track(1)])
        await h.eventually("the downloaded song opened") { !h.engine.items.isEmpty }
        await h.eventually("asked") { fake.requests.count == 1 }
        #expect(h.sources.requests.isEmpty, "a downloaded song alone needs no connection")
        fake.answer(Self.picked(101...102))
        await handled(fake, 1, h)
        await h.eventually("a stream client was asked for") { h.sources.requests.count == 1 }
        await h.eventually("the streamed song opened ahead") { h.engineTitles == ["Song 1", "Song 101", "Song 102"] }
    }

    @Test func canSkipForwardAndNextFollowTheQueuedBatch() async {
        let fake = FakeAutoplaySource()
        defer { fake.releaseAll() }
        let h = await harness(fake)
        await start(h, [F.track(1)])
        await h.eventually("asked") { fake.requests.count == 1 }
        #expect(!h.coordinator.canSkipForward, "nothing queued yet")
        let item = h.engine.items[0].id
        h.coordinator.next()
        #expect(h.coordinator.current?.track.title == "Song 1" && h.engine.items[0].id == item, "next does nothing yet")

        fake.answer(Self.picked(101...103))
        await h.eventually("applied") { h.coordinator.queue.upcomingAutoplay.count == 3 }
        #expect(h.coordinator.canSkipForward)
        h.coordinator.next()
        #expect(h.coordinator.current?.track.title == "Song 101")
        #expect(h.engineTitles == ["Song 101", "Song 102", "Song 103"])

        let off = CoordinatorHarness()
        off.coordinator.autoplayEnabled = false
        await off.activate()
        off.coordinator.autoplayProvider = { await fake.provide($0) }
        await start(off, [F.track(1)])
        await settle()
        #expect(!off.coordinator.canSkipForward)
        #expect(fake.requests.count == 2, "with the switch off nothing is asked")
    }

    // MARK: - Dropped batches

    @Test func aBatchForAReplacedQueueIsDropped() async {
        let fake = FakeAutoplaySource()
        defer { fake.releaseAll() }
        let h = await harness(fake)
        await start(h, [F.track(1)])
        await h.eventually("asked") { fake.requests.count == 1 }
        h.coordinator.play(F.tracks(5))
        fake.answer(Self.picked(101...103))
        await handled(fake, 1, h)
        #expect(titles(h.coordinator.queue.items) == F.tracks(5).map(\.title))
        #expect(h.coordinator.queue.autoplayEntryIDs.isEmpty)
        #expect(fake.requests.count == 1, "four left in the new queue: no ask")
    }

    /// The other account's saved queue ends with the same song, so only the account change
    /// (not the seed check) can keep the first account's batch out.
    @Test func aBatchForAnotherAccountIsDroppedEvenWhenItsQueueEndsWithTheSameSong() async {
        let directory = FileManager.default.temporaryDirectory.appending(path: "AutoplayAccounts-\(UUID().uuidString)")
        await saveQueue([F.track(1)], for: Self.otherScope, in: directory)
        let fake = FakeAutoplaySource()
        defer { fake.releaseAll() }
        let h = await harness(fake, directory: directory)
        await start(h, [F.track(1)])
        await h.eventually("asked") { fake.requests.count == 1 }
        await h.coordinator.activate(scope: Self.otherScope)
        #expect(titles(h.coordinator.queue.items) == ["Song 1"], "the same seed song")
        h.coordinator.play()
        await h.eventually("the other account asks at once") { fake.requests.count == 2 }
        #expect(fake.request(1)?.scope == Self.otherScope)

        fake.answer(Self.picked(101...103))  // the first account's answer, late
        await handled(fake, 1, h)
        #expect(titles(h.coordinator.queue.items) == ["Song 1"])
        #expect(h.coordinator.queue.autoplayEntryIDs.isEmpty)
        fake.answer(Self.picked(104...104))
        await h.eventually("the other account's own batch") { h.coordinator.queue.upcomingAutoplay.count == 1 }
        #expect(titles(h.coordinator.queue.items) == ["Song 1", "Song 104"])
    }

    @Test func aBatchForARemovedServerIsDroppedWhenTheServerIsRemoved() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "AutoplayLog-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        let log = PlaybackEventLog(directory: folder)
        let fake = FakeAutoplaySource()
        defer { fake.releaseAll() }
        let h = await harness(fake, log: log)
        await start(h, [F.track(1)])
        await h.eventually("asked") { fake.requests.count == 1 }
        await h.coordinator.deleteData(forServer: CoordinatorHarness.scope.serverID)
        log.flush()
        let text = try String(contentsOf: log.fileURL, encoding: .utf8)
        #expect(text.contains("autoplay drop scope"), "dropped with the server, before its answer")
        fake.answer(Self.picked(101...103))
        await handled(fake, 1, h)
        #expect(h.coordinator.queue.isEmpty && h.coordinator.scope == nil)
        #expect(h.engine.items.isEmpty)
    }

    @Test func aBatchThatArrivesAfterTheSwitchWentOffIsDropped() async {
        let fake = FakeAutoplaySource()
        defer { fake.releaseAll() }
        let h = await harness(fake)
        await start(h, [F.track(1)])
        await h.eventually("asked") { fake.requests.count == 1 }
        h.coordinator.autoplayEnabled = false
        fake.answer(Self.picked(101...103))
        await handled(fake, 1, h)
        #expect(titles(h.coordinator.queue.items) == ["Song 1"])
        #expect(h.engineTitles == ["Song 1"])
    }

    @Test func aBatchThatArrivesAfterRepeatWentOnIsDropped() async {
        let fake = FakeAutoplaySource()
        defer { fake.releaseAll() }
        let h = await harness(fake)
        await start(h, F.tracks(2))
        await h.eventually("asked") { fake.requests.count == 1 }
        h.coordinator.setRepeatMode(.all)
        fake.answer(Self.picked(101...103))
        await handled(fake, 1, h)
        #expect(titles(h.coordinator.queue.items) == ["Song 1", "Song 2"])
        #expect(h.coordinator.queue.autoplayEntryIDs.isEmpty)
    }

    @Test func aBatchForAnOldSeedIsDroppedAndTheNewSeedIsAsked() async {
        let fake = FakeAutoplaySource()
        defer { fake.releaseAll() }
        let h = await harness(fake)
        await start(h, [F.track(1)])
        await h.eventually("asked") { fake.requests.count == 1 }
        h.coordinator.addToQueue([F.track(9)])
        await h.eventually("asked for the new seed at once") { fake.requests.count == 2 }
        #expect(fake.request(1)?.seed == F.track(9))
        #expect(fake.request(1)?.batchNumber == 0)
        fake.answer(Self.picked(101...103))  // the old seed's answer, late
        await handled(fake, 1, h)
        #expect(titles(h.coordinator.queue.items) == ["Song 1", "Song 9"], "the old seed's batch changed nothing")
        #expect(fake.requests.count == 2)

        fake.answer(Self.picked(101...102))
        await h.eventually("applied") { !h.coordinator.queue.upcomingAutoplay.isEmpty }
        #expect(titles(h.coordinator.queue.items) == ["Song 1", "Song 9", "Song 101", "Song 102"])
    }

    /// The same single song again: the seed is the same, so only the queue's replacement keeps
    /// the old answer out; the new queue asks at once.
    @Test func theSameSongPlayedAgainAsksAgainAndDropsTheOldAnswer() async {
        let fake = FakeAutoplaySource()
        defer { fake.releaseAll() }
        let h = await harness(fake)
        await start(h, [F.track(1)])
        await h.eventually("asked") { fake.requests.count == 1 }
        h.coordinator.play([F.track(1)])
        await h.eventually("asked again at once") { fake.requests.count == 2 }
        fake.answer(Self.picked(101...103))  // the old queue's answer
        await handled(fake, 1, h)
        #expect(titles(h.coordinator.queue.items) == ["Song 1"])
        fake.answer(Self.picked(104...104))
        await h.eventually("the new queue's batch") { h.coordinator.queue.upcomingAutoplay.count == 1 }
        #expect(titles(h.coordinator.queue.items) == ["Song 1", "Song 104"])
    }

    /// A provider that hangs doesn't keep the next queue from asking, and its late answer changes nothing.
    @Test func aHangingProviderDoesNotBlockTheNextQueue() async {
        let fake = FakeAutoplaySource()
        defer { fake.releaseAll() }
        let h = await harness(fake)
        await start(h, [F.track(1)])
        await h.eventually("asked") { fake.requests.count == 1 }
        h.coordinator.play([F.track(2)])
        await h.eventually("the new queue asks at once") { fake.requests.count == 2 }
        #expect(fake.request(1)?.seed == F.track(2))
        await h.eventually("window loaded") { !h.engine.items.isEmpty }
        h.engine.report(.playing)
        // Song 2 ends while the first call still hangs: the end waits for the new refill.
        h.engine.finishCurrent()
        #expect(h.coordinator.status == .loading)
        fake.answer(Self.picked(101...101))  // the first call, at last
        await handled(fake, 1, h)
        #expect(titles(h.coordinator.queue.items) == ["Song 2"])
        #expect(h.coordinator.status == .loading)
        fake.answer(Self.picked(102...102))
        await h.eventually("the new batch started") { h.coordinator.current?.track.title == "Song 102" }
        #expect(h.coordinator.wantsToPlay)
    }

    @Test func aBatchIsSavedWithItsMarks() async {
        let fake = FakeAutoplaySource()
        defer { fake.releaseAll() }
        let h = await harness(fake)
        await start(h, [F.track(1)])
        await h.eventually("asked") { fake.requests.count == 1 }
        fake.answer(Self.picked(101...103))
        await handled(fake, 1, h)
        var saved = await savedQueue(h)
        for _ in 0..<200 where saved?.autoplayEntryIDs.count != 3 {
            try? await Task.sleep(for: .milliseconds(5))
            saved = await savedQueue(h)
        }
        #expect(saved?.autoplayEntryIDs.count == 3)
        #expect(saved.map { titles($0.upcomingAutoplay) } == ["Song 101", "Song 102", "Song 103"])
    }

    @Test func theBatchNumberStartsAgainForANewQueue() async {
        let fake = FakeAutoplaySource()
        defer { fake.releaseAll() }
        let h = await harness(fake)
        await start(h, [F.track(1)])
        await h.eventually("asked") { fake.requests.count == 1 }
        fake.answer(Self.picked(101...101))
        await h.eventually("asked again") { fake.requests.count == 2 }
        #expect(fake.request(1)?.batchNumber == 1)
        h.coordinator.play([F.track(2)])
        await h.eventually("the new queue asks") { fake.requests.count == 3 }
        #expect(fake.request(2)?.batchNumber == 0)
    }

    // MARK: - The switch and Repeat

    @Test func theSwitchOffRemovesUpcomingAutoplayedSongsAndOnAsksAgain() async {
        let fake = FakeAutoplaySource()
        defer { fake.releaseAll() }
        let h = await harness(fake)
        await start(h, [F.track(1)])
        await h.eventually("asked") { fake.requests.count == 1 }
        fake.answer(Self.picked(101...103))
        await h.eventually("applied") { h.coordinator.queue.upcomingAutoplay.count == 3 }
        let current = h.engine.items[0].id

        h.coordinator.autoplayEnabled = false
        #expect(titles(h.coordinator.queue.items) == ["Song 1"])
        #expect(h.engineTitles == ["Song 1"])
        #expect(h.engine.items[0].id == current && h.engine.isPlaying && h.coordinator.wantsToPlay, "the current song keeps playing")
        #expect(!h.coordinator.canSkipForward)

        h.coordinator.autoplayEnabled = true
        await h.eventually("asked again") { fake.requests.count == 2 }
        #expect(fake.request(1)?.seed == F.track(1))
    }

    @Test func repeatOnRemovesUpcomingAutoplayedSongsAndOffAsksAgain() async {
        let fake = FakeAutoplaySource()
        defer { fake.releaseAll() }
        let h = await harness(fake)
        await start(h, [F.track(1)])
        await h.eventually("asked") { fake.requests.count == 1 }
        fake.answer(Self.picked(101...103))
        await h.eventually("applied") { h.coordinator.queue.upcomingAutoplay.count == 3 }
        let current = h.engine.items[0].id

        h.coordinator.setRepeatMode(.one)
        #expect(titles(h.coordinator.queue.items) == ["Song 1"])
        #expect(h.engineTitles == ["Song 1", "Song 1", "Song 1"])
        #expect(h.engine.items[0].id == current && h.engine.isPlaying, "the current song keeps playing")
        await settle()
        #expect(fake.requests.count == 1, "nothing is asked with Repeat on")

        h.coordinator.setRepeatMode(.off)
        await h.eventually("asked again") { fake.requests.count == 2 }
    }

    // MARK: - The late batch

    @Test func theLastSongEndingWhileABatchIsPickedWaitsAndStartsTheBatch() async {
        let fake = FakeAutoplaySource()
        defer { fake.releaseAll() }
        let h = await harness(fake)
        var events: [ListenEvent] = []
        h.coordinator.onListen = { events.append($0) }
        await start(h, [F.track(1)])
        await h.eventually("asked") { fake.requests.count == 1 }
        for t in stride(from: 1.0, through: 100, by: 1) { h.engine.time(t) }

        h.engine.finishCurrent()
        #expect(h.coordinator.status == .loading)
        await h.eventually("the wait's timer parked") { fake.timers.started == 1 }
        #expect(fake.timers.durations == [.seconds(5)], "the wait is 5 seconds")
        #expect(h.coordinator.wantsToPlay)
        #expect(h.coordinator.current?.track.title == "Song 1")
        #expect(h.engine.items.isEmpty)
        #expect(events.map(\.trackID) == [F.track(1).id])

        fake.answer(Self.picked(101...102))
        await h.eventually("the batch's first song started") { h.coordinator.current?.track.title == "Song 101" }
        #expect(h.coordinator.wantsToPlay)
        await h.eventually("opened") { !h.engine.items.isEmpty }
        #expect(h.engineTitles == ["Song 101", "Song 102"])
        #expect(h.engine.isPlaying)
        h.engine.report(.playing)
        #expect(h.coordinator.status == .playing)
        #expect(events.count == 1, "the last song's listen is recorded once")
    }

    @Test func aLateBatchThatNeverComesEndsAsTheQueueEndsToday() async {
        let fake = FakeAutoplaySource()
        defer { fake.releaseAll() }
        let h = await harness(fake)
        var events: [ListenEvent] = []
        h.coordinator.onListen = { events.append($0) }
        await start(h, [F.track(1)])
        await h.eventually("asked") { fake.requests.count == 1 }
        for t in stride(from: 1.0, through: 100, by: 1) { h.engine.time(t) }
        h.engine.finishCurrent()
        #expect(h.coordinator.status == .loading)
        await fire(fake, 0, h)
        #expect(h.coordinator.status != .loading, "the wait ran out")

        let today = CoordinatorHarness()
        await today.activate()
        await start(today, [F.track(1)])
        for t in stride(from: 1.0, through: 100, by: 1) { today.engine.time(t) }
        today.engine.finishCurrent()

        #expect(h.coordinator.status == today.coordinator.status)
        #expect(h.coordinator.wantsToPlay == today.coordinator.wantsToPlay)
        #expect(h.coordinator.elapsed == today.coordinator.elapsed)
        #expect(h.coordinator.delivery == today.coordinator.delivery)
        #expect(h.coordinator.transcodeBitRate == today.coordinator.transcodeBitRate)
        #expect(h.coordinator.current?.track.id == today.coordinator.current?.track.id)
        #expect(h.coordinator.queue.items.count == today.coordinator.queue.items.count)
        #expect(h.engine.items.isEmpty && today.engine.items.isEmpty)
        #expect(!h.coordinator.canSkipForward)
        #expect(events.count == 1)

        // A batch after the wait is queued but doesn't start by itself.
        fake.answer(Self.picked(101...103))
        await h.eventually("appended") { h.coordinator.queue.upcomingAutoplay.count == 3 }
        #expect(h.coordinator.current?.track.title == "Song 1")
        #expect(!h.coordinator.wantsToPlay && h.coordinator.status == .paused)
        #expect(h.engine.items.isEmpty)
        #expect(h.coordinator.canSkipForward)
    }

    @Test func anEmptyLateBatchEndsAsTheQueueEndsToday() async {
        let fake = FakeAutoplaySource()
        defer { fake.releaseAll() }
        let h = await harness(fake)
        await start(h, [F.track(1)])
        await h.eventually("asked") { fake.requests.count == 1 }
        h.engine.finishCurrent()
        #expect(h.coordinator.status == .loading)
        fake.answer([])
        await h.eventually("ended") { h.coordinator.status == .paused }
        #expect(!h.coordinator.wantsToPlay && h.coordinator.elapsed == 0 && h.coordinator.delivery == nil)
        #expect(h.coordinator.current?.track.title == "Song 1")
    }

    @Test func aPauseDuringTheWaitEndsIt() async {
        let fake = FakeAutoplaySource()
        defer { fake.releaseAll() }
        let h = await harness(fake)
        await start(h, [F.track(1)])
        await h.eventually("asked") { fake.requests.count == 1 }
        h.engine.finishCurrent()
        #expect(h.coordinator.status == .loading)
        h.coordinator.pause()
        #expect(h.coordinator.status == .paused && !h.coordinator.wantsToPlay)
        #expect(h.coordinator.elapsed == 0 && h.coordinator.delivery == nil)

        fake.answer(Self.picked(101...101))
        await h.eventually("appended") { h.coordinator.queue.upcomingAutoplay.count == 1 }
        #expect(h.coordinator.current?.track.title == "Song 1", "not started by itself")
        #expect(!h.coordinator.wantsToPlay && h.engine.items.isEmpty)
    }

    @Test func anInterruptionDuringTheWaitEndsItWithoutReplayingTheLastSong() async {
        let fake = FakeAutoplaySource()
        defer { fake.releaseAll() }
        let h = await harness(fake)
        await start(h, [F.track(1)])
        await h.eventually("asked") { fake.requests.count == 1 }
        h.engine.finishCurrent()
        #expect(h.coordinator.status == .loading)
        h.coordinator.interruptionBegan()
        #expect(h.coordinator.status == .paused && !h.coordinator.wantsToPlay)
        h.coordinator.interruptionEnded(shouldResume: true)
        #expect(!h.coordinator.wantsToPlay && h.coordinator.status == .paused, "nothing to resume")
        #expect(h.engine.items.isEmpty)
    }

    @Test func aNewQueueDuringTheWaitPlaysAndTheOldBatchIsDropped() async {
        let fake = FakeAutoplaySource()
        defer { fake.releaseAll() }
        let h = await harness(fake)
        await start(h, [F.track(1)])
        await h.eventually("asked") { fake.requests.count == 1 }
        h.engine.finishCurrent()
        #expect(h.coordinator.status == .loading)
        h.coordinator.play(F.tracks(5), startAt: 1)
        await h.eventually("window loaded") { !h.engine.items.isEmpty }
        h.engine.report(.playing)
        await fire(fake, 0, h)  // the old wait's timer
        #expect(h.coordinator.status == .playing && h.coordinator.wantsToPlay, "the old wait's end doesn't stop the new queue")
        fake.answer(Self.picked(101...103))
        await handled(fake, 1, h)
        #expect(titles(h.coordinator.queue.items) == F.tracks(5).map(\.title))
        #expect(h.coordinator.current?.track.title == "Song 2")
        #expect(h.engineTitles == ["Song 2", "Song 3", "Song 4"])
    }

    /// A coordinator whose last song (of `tracks`, played from `startAt`) has ended while the
    /// first refill is out: it waits for the late batch.
    private func waiting(_ fake: FakeAutoplaySource, _ tracks: [Track] = [F.track(1)], startAt: Int = 0,
                         directory: URL? = nil) async -> CoordinatorHarness {
        let h = await harness(fake, directory: directory)
        await start(h, tracks, startAt: startAt)
        await h.eventually("asked") { fake.requests.count == 1 }
        h.engine.finishCurrent()
        #expect(h.coordinator.status == .loading && h.coordinator.wantsToPlay)
        return h
    }

    /// Add to Queue or Play Next during the wait: the added song plays at once; the old seed's
    /// answer starts nothing and adds nothing.
    private func aSongAddedDuringTheWaitPlays(_ add: (PlaybackCoordinator) -> Void) async {
        let fake = FakeAutoplaySource()
        defer { fake.releaseAll() }
        let h = await waiting(fake)
        add(h.coordinator)
        #expect(h.coordinator.current?.track.title == "Song 9")
        #expect(h.coordinator.wantsToPlay)
        await h.eventually("opened") { !h.engine.items.isEmpty }
        #expect(h.engineTitles == ["Song 9"])
        let item = h.engine.items.first?.id
        await h.eventually("asked for the new seed") { fake.requests.count == 2 }
        #expect(fake.request(1)?.seed == F.track(9))
        fake.answer(Self.picked(101...102))  // the old seed's answer, late
        await handled(fake, 1, h)
        #expect(titles(h.coordinator.queue.items) == ["Song 1", "Song 9"])
        #expect(h.coordinator.current?.track.title == "Song 9" && h.engine.items.first?.id == item, "nothing restarted")
    }

    @Test func addToQueueDuringTheWaitPlaysTheAddedSong() async {
        await aSongAddedDuringTheWaitPlays { $0.addToQueue([F.track(9)]) }
    }

    @Test func playNextDuringTheWaitPlaysTheAddedSong() async {
        await aSongAddedDuringTheWaitPlays { $0.playNext([F.track(9)]) }
    }

    @Test func shuffleDuringTheWaitWithNothingFollowingKeepsWaiting() async {
        let fake = FakeAutoplaySource()
        defer { fake.releaseAll() }
        let h = await waiting(fake)
        h.coordinator.setShuffle(true)
        #expect(h.coordinator.isShuffled)
        #expect(h.coordinator.status == .loading && h.coordinator.wantsToPlay && h.engine.items.isEmpty)
        fake.answer(Self.picked(101...101))
        await h.eventually("the batch started") { h.coordinator.current?.track.title == "Song 101" }
    }

    @Test func previousDuringTheWaitPlaysThePreviousSongOrTheLastOneAgain() async {
        let fake = FakeAutoplaySource()
        defer { fake.releaseAll() }
        let h = await waiting(fake, F.tracks(2), startAt: 1)
        h.coordinator.previous()
        #expect(h.coordinator.current?.track.title == "Song 1")
        #expect(h.coordinator.wantsToPlay && h.coordinator.status != .paused)
        await h.eventually("opened") { !h.engine.items.isEmpty }
        #expect(h.engineTitles == ["Song 1", "Song 2"])

        let alone = FakeAutoplaySource()
        defer { alone.releaseAll() }
        let one = await waiting(alone)
        one.coordinator.previous()
        #expect(one.coordinator.current?.track.title == "Song 1")
        #expect(one.coordinator.wantsToPlay && one.coordinator.status != .paused)
        await one.eventually("opened again") { !one.engine.items.isEmpty }
        #expect(one.engineTitles == ["Song 1"])
        #expect(one.engine.items.first?.startPosition == 0)
    }

    /// The engine says again that nothing is left: the wait goes on and its batch still starts.
    @Test func aSecondEndDuringTheWaitKeepsWaiting() async {
        let fake = FakeAutoplaySource()
        defer { fake.releaseAll() }
        let h = await waiting(fake)
        h.engine.onEvent?(.advanced(to: nil))
        #expect(h.coordinator.status == .loading && h.coordinator.wantsToPlay)
        fake.answer(Self.picked(101...101))
        await h.eventually("the batch started") { h.coordinator.current?.track.title == "Song 101" }
        #expect(h.coordinator.wantsToPlay)
    }

    @Test func theNetworkChangingDuringTheWaitDoesNotReopenTheLastSong() async {
        let fake = FakeAutoplaySource()
        defer { fake.releaseAll() }
        let h = await waiting(fake)
        let requests = h.sources.requests.count
        h.coordinator.networkBecameAvailable()
        await settle()
        #expect(h.engine.items.isEmpty && h.sources.requests.count == requests)
        #expect(h.coordinator.status == .loading)
    }

    @Test func playDuringTheWaitDoesNotReplayTheLastSong() async {
        let fake = FakeAutoplaySource()
        defer { fake.releaseAll() }
        let h = await waiting(fake)
        h.coordinator.play()
        await settle()
        #expect(h.engine.items.isEmpty)
        #expect(h.coordinator.status == .loading && h.coordinator.wantsToPlay)
    }

    @Test func aJumpDuringTheWaitPlaysAndTheWaitsTimeoutNeverPausesIt() async {
        let fake = FakeAutoplaySource()
        defer { fake.releaseAll() }
        let h = await waiting(fake, F.tracks(2), startAt: 1)
        let first = try? #require(h.coordinator.queue.items.first)
        h.coordinator.jump(to: first?.id ?? UUID())
        await h.eventually("opened") { !h.engine.items.isEmpty }
        h.engine.report(.playing)
        await fire(fake, 0, h)  // the ended wait's timer
        #expect(h.coordinator.current?.track.title == "Song 1")
        #expect(h.coordinator.status == .playing && h.coordinator.wantsToPlay)
    }

    @Test func anAccountChangeDuringTheWaitLeavesTheOtherAccountAlone() async {
        let directory = FileManager.default.temporaryDirectory.appending(path: "AutoplayAccounts-\(UUID().uuidString)")
        await saveQueue(F.tracks(2), position: 42, for: Self.otherScope, in: directory)
        let fake = FakeAutoplaySource()
        defer { fake.releaseAll() }
        let h = await waiting(fake, directory: directory)
        await h.coordinator.activate(scope: Self.otherScope)
        #expect(h.coordinator.elapsed == 42 && h.coordinator.status == .paused)
        await fire(fake, 0, h)  // the old wait's timer
        #expect(h.coordinator.elapsed == 42, "the old wait's timeout didn't touch the other account")
        #expect(h.coordinator.status == .paused && h.coordinator.current?.track.title == "Song 1")
    }

    /// The refill being waited for is dropped (its seed left the queue): the end, not Loading forever.
    @Test func aRefillDroppedDuringTheWaitEndsInTheEndState() async {
        let fake = FakeAutoplaySource()
        defer { fake.releaseAll() }
        let h = await harness(fake)
        await start(h, [F.track(1)])
        await h.eventually("asked") { fake.requests.count == 1 }
        fake.answer(Self.picked(101...101))
        await h.eventually("asked again") { fake.requests.count == 2 }
        h.coordinator.next()
        #expect(h.coordinator.current?.track.title == "Song 101")
        h.engine.finishCurrent()
        #expect(h.coordinator.status == .loading)
        let seed = try? #require(h.coordinator.queue.items.first)
        h.coordinator.remove([seed?.id ?? UUID()])
        #expect(h.coordinator.status == .paused && !h.coordinator.wantsToPlay)
        #expect(h.coordinator.elapsed == 0 && h.engine.items.isEmpty)
    }

    @Test func theSwitchOffOrRepeatOnDuringTheWaitEndsInTheEndState() async {
        let fake = FakeAutoplaySource()
        defer { fake.releaseAll() }
        let off = await waiting(fake)
        off.coordinator.autoplayEnabled = false
        #expect(off.coordinator.status == .paused && !off.coordinator.wantsToPlay && off.engine.items.isEmpty)

        let other = FakeAutoplaySource()
        defer { other.releaseAll() }
        let repeating = await waiting(other)
        repeating.coordinator.setRepeatMode(.all)
        #expect(repeating.coordinator.status == .paused && !repeating.coordinator.wantsToPlay)
        #expect(repeating.engine.items.isEmpty)
    }

    /// A late start ends the first wait's timer: firing it later doesn't end a second wait, and
    /// the second wait's own timer does.
    @Test func aLateStartCancelsTheWaitsTimeout() async {
        let fake = FakeAutoplaySource()
        defer { fake.releaseAll() }
        let h = await waiting(fake)
        fake.answer(Self.picked(101...101))
        await h.eventually("the batch started") { h.coordinator.current?.track.title == "Song 101" }
        await h.eventually("opened") { !h.engine.items.isEmpty }
        await h.eventually("asked again") { fake.requests.count == 2 }
        h.engine.finishCurrent()
        #expect(h.coordinator.status == .loading)
        await h.eventually("both timers parked") { fake.timers.started == 2 }

        await fire(fake, 0, h)
        #expect(h.coordinator.status == .loading && h.coordinator.wantsToPlay, "the first wait's timer ended nothing")
        await fire(fake, 1, h)
        #expect(h.coordinator.status == .paused && !h.coordinator.wantsToPlay, "the second wait's timer ends it")
        #expect(h.coordinator.elapsed == 0 && h.engine.items.isEmpty)
    }

    // MARK: - Listens and unchanged behaviour

    @Test func anAutoplayedSongThatFinishesIsAListenLikeAnyOther() async throws {
        let fake = FakeAutoplaySource()
        fake.immediate = { $0.batchNumber == 0 ? [F.track(101)] : [] }
        defer { fake.releaseAll() }
        let h = await harness(fake)
        var events: [ListenEvent] = []
        h.coordinator.onListen = { events.append($0) }
        await start(h, [F.track(1)])
        await h.eventually("applied") { h.engineTitles == ["Song 1", "Song 101"] }
        for t in stride(from: 1.0, through: 180, by: 1) { h.engine.time(t) }
        h.engine.finishCurrent()
        #expect(h.coordinator.current?.track.title == "Song 101")
        try #require(!h.engine.items.isEmpty)
        for t in stride(from: 1.0, through: 180, by: 1) { h.engine.time(t) }
        await settle()
        h.engine.finishCurrent()
        #expect(events.map(\.trackID) == [F.track(1).id, F.track(101).id])
        #expect(events.map(\.kind) == [.meaningful, .meaningful])
        #expect(events.map(\.heardAll) == [true, true])
        await h.eventually("ended") { h.coordinator.status == .paused }
    }

    @Test func withoutAProviderOrWithTheSwitchOffTheQueueEndsAsToday() async {
        let none = CoordinatorHarness()
        await none.activate()
        await start(none, F.tracks(2))
        none.engine.finishCurrent()
        #expect(!none.coordinator.canSkipForward)
        none.engine.finishCurrent()
        #expect(!none.coordinator.wantsToPlay && none.coordinator.status == .paused)
        #expect(none.coordinator.elapsed == 0 && none.coordinator.delivery == nil)
        #expect(none.coordinator.current?.track.title == "Song 2")

        let fake = FakeAutoplaySource()
        defer { fake.releaseAll() }
        let off = await harness(fake)
        off.coordinator.autoplayEnabled = false
        await start(off, F.tracks(2))
        off.engine.finishCurrent()
        off.engine.finishCurrent()
        #expect(!off.coordinator.wantsToPlay && off.coordinator.status == .paused)
        #expect(off.coordinator.elapsed == 0 && off.coordinator.delivery == nil)
        #expect(off.coordinator.current?.track.title == "Song 2")
        await settle()
        #expect(fake.requests.isEmpty)
    }

    // MARK: - The playback log

    @Test func theLogHasTheAutoplayLines() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "AutoplayLog-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        let log = PlaybackEventLog(directory: folder)
        let fake = FakeAutoplaySource()
        defer { fake.releaseAll() }
        let h = await harness(fake, log: log)
        await start(h, [F.track(1)])
        await h.eventually("asked") { fake.requests.count == 1 }
        fake.answer([F.track(1), F.track(101)], server: .answered(count: 5), milliseconds: 120)
        await h.eventually("asked again") { fake.requests.count == 2 }
        h.coordinator.addToQueue([F.track(9)])
        await h.eventually("asked for the new seed at once") { fake.requests.count == 3 }
        fake.answer(Self.picked(102...102), server: .timedOut, milliseconds: 3000)  // the old seed's, late: ignored
        fake.answer([], server: .failed, milliseconds: 40)
        await handled(fake, 3, h)
        #expect(titles(h.coordinator.queue.items) == ["Song 1", "Song 9", "Song 101"])
        let last = try #require(h.coordinator.queue.items.last)
        h.coordinator.jump(to: last.id)
        await h.eventually("opened") { !h.engine.items.isEmpty }
        h.engine.finishCurrent()
        #expect(h.coordinator.status == .paused, "the seed's answer was empty: no wait")

        log.flush()
        let text = try String(contentsOf: log.fileURL, encoding: .utf8)
        let lines = text.split(separator: "\n").map { String($0.split(separator: " ", maxSplits: 1).last ?? "") }
        let autoplay = lines.filter { $0.hasPrefix("autoplay") }
        #expect(autoplay.contains("autoplay ask left 0 batch 0 offline 0"))
        #expect(autoplay.contains { $0.hasPrefix("autoplay add 1 of 2 in ") && $0.hasSuffix(" ms, server answered 5 in 120 ms") })
        #expect(autoplay.contains("autoplay ask left 1 batch 1 offline 0"))
        #expect(autoplay.filter { $0 == "autoplay drop seed" }.count == 1, "logged once, when dropped")
        #expect(!autoplay.contains { $0.contains("timedOut") }, "the dropped answer isn't logged when it comes")
        #expect(autoplay.contains("autoplay ask left 2 batch 1 offline 0"))
        #expect(autoplay.contains { $0.hasPrefix("autoplay none of 0 in ") && $0.hasSuffix(" ms, server failed in 40 ms") })
        #expect(!autoplay.contains("autoplay wait"), "no refill was out at the end: no wait")
        #expect(!autoplay.contains { $0.contains("Song") || $0.contains(F.track(1).id) })
    }

    @Test func theLogHasTheLateBatchLines() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "AutoplayLog-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        let log = PlaybackEventLog(directory: folder)
        let fake = FakeAutoplaySource()
        defer { fake.releaseAll() }
        let h = await harness(fake, log: log)
        await start(h, [F.track(1)])
        await h.eventually("asked") { fake.requests.count == 1 }
        h.engine.finishCurrent()
        await fire(fake, 0, h)
        #expect(h.coordinator.status == .paused, "the wait ran out")
        fake.answer(Self.picked(101...101))
        await h.eventually("asked again") { fake.requests.count == 2 }
        let last = try #require(h.coordinator.queue.items.last)
        h.coordinator.jump(to: last.id)
        await h.eventually("opened") { !h.engine.items.isEmpty }
        h.coordinator.autoplayEnabled = false
        h.coordinator.autoplayEnabled = true
        await h.eventually("asked again at once: the dropped call doesn't block") { fake.requests.count == 3 }
        fake.answer([])  // the second ask, dropped: the switch went off meanwhile
        await handled(fake, 2, h)
        h.engine.finishCurrent()
        #expect(h.coordinator.status == .loading)
        fake.answer(Self.picked(102...102), server: .notAsked)
        await h.eventually("started") { h.coordinator.current?.track.title == "Song 102" }

        log.flush()
        let text = try String(contentsOf: log.fileURL, encoding: .utf8)
        let lines = text.split(separator: "\n").map { String($0.split(separator: " ", maxSplits: 1).last ?? "") }
        let autoplay = lines.filter { $0.hasPrefix("autoplay") }
        #expect(autoplay.filter { $0 == "autoplay wait" }.count == 2)
        #expect(autoplay.contains("autoplay wait ended timeout"))
        #expect(autoplay.filter { $0 == "autoplay drop off" }.count == 1)
        #expect(autoplay.contains { $0.hasPrefix("autoplay add 1 of 1 in ") && $0.hasSuffix(" ms, server notAsked") })
        #expect(autoplay.contains { $0.hasPrefix("autoplay late start ") && $0.hasSuffix(" ms") })
    }
}
