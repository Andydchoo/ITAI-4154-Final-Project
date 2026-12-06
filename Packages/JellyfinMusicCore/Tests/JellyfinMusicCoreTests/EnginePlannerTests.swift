import Foundation
@testable import JellyfinMusicCore
import Testing

/// The engine's decisions as plain values, driven with made-up clocks and arrivals: no renderer,
/// no server, no waiting. Mutating calls stay outside `#expect`, whose expansion may hand the
/// receiver to a closure as a constant.
@Suite("Engine planner")
struct EnginePlannerTests {
    typealias Feed = EnginePlanner.Feed
    typealias Refill = EnginePlanner.Refill

    static let second = EngineTime.ticksPerSecond
    /// 44.1 kHz.
    static let cdTick: Int64 = 1_280
    /// 96 kHz.
    static let highTick: Int64 = 588
    static let block: Int64 = 4096 * cdTick

    static func ticks(_ seconds: Double) -> Int64 { EngineTime.ticks(seconds: seconds) }

    /// The song and sample at `tick`, as a list (tuples don't compare inside `#expect`).
    static func at(_ timeline: EngineTimeline, _ tick: Int64) -> [Int64]? {
        timeline.position(at: tick).map { [Int64($0.song), $0.sample] }
    }

    /// A planner that wants to play song 1 (44.1 kHz) from `sample`.
    static func started(at sample: Int64 = 0, total: Int64 = 0, options: EngineOptions = EngineOptions(), playing: Bool = true) -> EnginePlanner {
        var planner = EnginePlanner(options: options)
        planner.load(playing: playing)
        planner.begin(song: 1, sampleRate: 44_100, ticksPerSample: cdTick, totalSamples: total, sample: sample, at: sample * cdTick)
        return planner
    }

    /// Records audio up to `end`; whether it was taken.
    static func enqueue(_ planner: inout EnginePlanner, until end: Int64) -> Bool {
        planner.enqueued(until: end)
    }

    // MARK: - Ticks, options and the timeline

    @Test func everyRateFrom8To384KilohertzLandsOnWholeTicks() {
        let rates = [8_000, 11_025, 12_000, 16_000, 22_050, 24_000, 32_000, 44_100, 48_000, 64_000, 88_200, 96_000, 176_400, 192_000, 352_800, 384_000]
        for rate in rates {
            let perSample = EngineTime.ticksPerSample(rate)
            #expect(perSample.map { $0 * Int64(rate) } == Self.second, "\(rate) Hz")
        }
        #expect(EngineTime.ticksPerSample(44_100) == 1_280)
        #expect(EngineTime.ticksPerSample(96_000) == 588)
        #expect(EngineTime.ticksPerSample(192_000) == 294)
        #expect(EngineTime.ticksPerSample(384_000) == 147)
        // Outside 8 to 384 kHz, even where the division would be whole; and odd rates.
        #expect(EngineTime.ticksPerSample(7_350) == nil)
        #expect(EngineTime.ticksPerSample(705_600) == nil)
        #expect(EngineTime.ticksPerSample(44_101) == nil)
        #expect(EngineTime.ticksPerSample(0) == nil)
        #expect(EngineTime.ticksPerSample(-44_100) == nil)
        #expect(EngineTime.ticks(EngineTime.time(123_456_789)) == 123_456_789)
        #expect(Self.second <= Int64(Int32.max))
    }

    @Test func secondsThatNoClockCanUseNeverTrap() {
        #expect(EngineTime.ticks(seconds: .nan) == 0)
        #expect(EngineTime.ticks(seconds: -1) == 0)
        #expect(EngineTime.ticks(seconds: .infinity) == 0)
        #expect(EngineTime.ticks(seconds: 1e300) == EngineTime.largest)
        #expect(EngineTime.ticks(seconds: 0.5) == Self.second / 2)

        let wild = EngineOptions(startThreshold: .nan, stallLow: -1, stallResume: .infinity, maximumAhead: 1e300, arrivalPoll: .zero)
        let sanitized = wild.sanitized
        #expect(sanitized.startThreshold == 0.5)
        #expect(sanitized.stallLow == 0.25)
        #expect(sanitized.stallResume == 2)
        #expect(sanitized.maximumAhead == EngineOptions.longest)
        #expect(sanitized.arrivalPoll == .milliseconds(5))
        #expect(EngineOptions(arrivalPoll: .seconds(60)).sanitized.arrivalPoll == .seconds(1))
        #expect(EngineOptions().sanitized == EngineOptions())
        // A resume or a ceiling of 0, and a stall point at or past the ceiling.
        #expect(EngineOptions(stallResume: 0).sanitized.stallResume == 2)
        #expect(EngineOptions(maximumAhead: 0).sanitized.maximumAhead == 2)
        #expect(EngineOptions(stallLow: 3, maximumAhead: 2).sanitized.stallLow == 0.25)
        #expect(EngineOptions(stallLow: 2, maximumAhead: 2).sanitized.stallLow == 0.25)
        #expect(EngineOptions(maximumAhead: 0.2).sanitized.stallLow == 0.1)
        #expect(EngineOptions(stallLow: 1, maximumAhead: 3).sanitized.stallLow == 1)

        var planner = Self.started(options: wild)
        #expect(planner.options == sanitized)
        #expect(planner.mayEnqueue(ticks: Self.block, now: 0))
        let taken = Self.enqueue(&planner, until: Self.second)
        #expect(taken)
        let start = planner.decide(now: 0, feed: Feed(arrivedAhead: 1))
        #expect(start == .start(at: 0))
    }

    @Test func theTimelineSaysWhichSongAndSampleATickIs() {
        var timeline = EngineTimeline()
        timeline.place(song: 1, sampleRate: 44_100, ticksPerSample: Self.cdTick, totalSamples: 88_200, sample: 1_000, at: 1_000 * Self.cdTick)
        let join: Int64 = 88_200 * Self.cdTick
        timeline.close(at: join)
        timeline.place(song: 2, sampleRate: 96_000, ticksPerSample: Self.highTick, totalSamples: 96_000, sample: 0, at: join)

        #expect(Self.at(timeline, 1_000 * Self.cdTick) == [1, 1_000])
        #expect(Self.at(timeline, 5_000 * Self.cdTick + Self.cdTick - 1) == [1, 5_000])
        #expect(Self.at(timeline, join - 1) == [1, 88_199])
        #expect(Self.at(timeline, join) == [2, 0])
        #expect(Self.at(timeline, join + Self.highTick - 1) == [2, 0])
        #expect(Self.at(timeline, join + Self.highTick) == [2, 1])
        #expect(timeline.segment(of: 2)?.sample(atOrAfter: join + 1) == 1)

        // Cut inside song 1: song 2 goes, song 1's audio is no longer complete.
        var cut = timeline
        cut.cut(at: 2_000 * Self.cdTick)
        #expect(cut.segments.map(\.song) == [1])
        #expect(cut.segments[0].end == nil)
        // Cut at the join keeps song 2, which starts there.
        var atJoin = timeline
        atJoin.cut(at: join)
        #expect(atJoin.segments.map(\.song) == [1, 2])
        #expect(atJoin.segments[0].end == join)

        // Song 1 is forgotten once the clock has passed its end; the last song always stays.
        let early = timeline.dropPlayed(before: join - 1)
        #expect(early == [])
        let passed = timeline.dropPlayed(before: join)
        #expect(passed == [1])
        #expect(timeline.segments.map(\.song) == [2])
        let last = timeline.dropPlayed(before: .max)
        #expect(last == [])
    }

    // MARK: - The ceiling

    @Test func neverMoreThanTwoSecondsAheadOfTheClock() {
        var planner = Self.started()
        // Before the start: measured from the start position.
        var end: Int64 = 0
        while planner.mayEnqueue(ticks: Self.block, now: 0) {
            end += Self.block
            let taken = Self.enqueue(&planner, until: end)
            #expect(taken)
        }
        #expect(end <= 2 * Self.second)
        #expect(end > 2 * Self.second - Self.block)

        let start = planner.decide(now: 0, feed: Feed())
        #expect(start == .start(at: 0))
        #expect(!planner.mayEnqueue(ticks: Self.block, now: 0))
        // The clock at 1 s: up to 3 s.
        let now = Self.second
        while planner.mayEnqueue(ticks: Self.block, now: now) {
            end += Self.block
            let taken = Self.enqueue(&planner, until: end)
            #expect(taken)
        }
        #expect(end - now <= 2 * Self.second)
        #expect(end - now > 2 * Self.second - Self.block)
        #expect(planner.enqueueDeadline(ticks: Self.block) == end + Self.block - 2 * Self.second)
    }

    @Test func theCeilingIsMeasuredFromAStartThatWaitsNotFromTheStaleClock() {
        // A seek to 30 s while the clock stands at 5 s.
        var planner = Self.started(at: 30 * 44_100)
        let start = 30 * Self.second
        #expect(planner.mayEnqueue(ticks: Self.block, now: 5 * Self.second))
        _ = Self.enqueue(&planner, until: start + 2 * Self.second - Self.block)
        #expect(planner.mayEnqueue(ticks: Self.block, now: 5 * Self.second))
        _ = Self.enqueue(&planner, until: start + 2 * Self.second)
        #expect(!planner.mayEnqueue(ticks: Self.block, now: 5 * Self.second))
        #expect(planner.enqueuedEnd == start + 2 * Self.second)
    }

    @Test func aCeilingSmallerThanABlockStillLetsTheFeedMove() {
        var planner = Self.started(options: EngineOptions(maximumAhead: 0.01))
        #expect(planner.mayEnqueue(ticks: Self.block, now: 0))
        _ = Self.enqueue(&planner, until: Self.block)
        #expect(!planner.mayEnqueue(ticks: Self.block, now: 0))
    }

    @Test func audioThatDoesNotFollowOnIsRefused() {
        var planner = Self.started()
        let first = Self.enqueue(&planner, until: Self.second)
        #expect(first)
        let same = Self.enqueue(&planner, until: Self.second)
        #expect(!same)
        let earlier = Self.enqueue(&planner, until: Self.second / 2)
        #expect(!earlier)
        #expect(planner.enqueuedEnd == Self.second)
    }

    // MARK: - The start rule

    @Test func theClockStartsOnlyByTheStartRule() {
        let start: Int64 = 10 * 44_100
        let at = start * Self.cdTick
        var planner = Self.started(at: start)
        #expect(planner.state == .waiting)
        // Nothing enqueued at the start position: no start, even with the whole song arrived.
        let empty = planner.decide(now: 0, feed: Feed(arrivedAhead: 5, songArrived: true))
        #expect(empty == .none)

        _ = Self.enqueue(&planner, until: at + Self.ticks(0.1))
        // 0.1 s enqueued and 0.3 s more arrived: less than 0.5 s.
        let few = planner.decide(now: 0, feed: Feed(arrivedAhead: 0.3))
        #expect(few == .none)
        let enough = planner.decide(now: 0, feed: Feed(arrivedAhead: 0.45))
        #expect(enough == .start(at: at))
        #expect(planner.state == .playing)
        let again = planner.decide(now: at, feed: Feed(arrivedAhead: 0.45))
        #expect(again == .none)

        // The whole song has arrived: a start with 0.1 s enqueued.
        var complete = Self.started(at: start)
        _ = Self.enqueue(&complete, until: at + Self.ticks(0.1))
        let byCompletion = complete.decide(now: 0, feed: Feed(songArrived: true))
        #expect(byCompletion == .start(at: at))
        // And every frame of the song enqueued (a song shorter than the threshold).
        var short = Self.started(at: start)
        _ = Self.enqueue(&short, until: at + Self.ticks(0.1))
        let byEnd = short.decide(now: 0, feed: Feed(reachedEnd: true))
        #expect(byEnd == .start(at: at))
    }

    @Test func aStartWithNothingToPlayIsTheEnd() {
        // A seek past the end of a song without a total, and no song after it.
        var planner = Self.started(at: 10 * 44_100)
        planner.feedEnded()
        let end = planner.decide(now: 0, feed: Feed(reachedEnd: true))
        #expect(end == .stop(.end))
        #expect(planner.state == .ended)
        let again = planner.decide(now: 0, feed: Feed(reachedEnd: true))
        #expect(again == .none)
    }

    @Test func aSongLoadedPausedStartsOnlyAfterPlay() {
        var planner = Self.started(playing: false)
        _ = Self.enqueue(&planner, until: Self.second)
        let paused = planner.decide(now: 0, feed: Feed(songArrived: true))
        #expect(paused == .none)
        #expect(planner.state == .paused)
        let play = planner.play()
        #expect(play == .none)
        let start = planner.decide(now: 0, feed: Feed(songArrived: true))
        #expect(start == .start(at: 0))
    }

    @Test func pauseAndPlayStopAndRunTheClock() {
        var planner = Self.started()
        _ = Self.enqueue(&planner, until: Self.second)
        let start = planner.decide(now: 0, feed: Feed(arrivedAhead: 1))
        #expect(start == .start(at: 0))
        let pause = planner.pause()
        #expect(pause == .stop(.pause))
        #expect(planner.state == .paused)
        let secondPause = planner.pause()
        #expect(secondPause == .none)
        let whilePaused = planner.decide(now: 0, feed: Feed(waitingForBytes: true))
        #expect(whilePaused == .none)
        let play = planner.play()
        #expect(play == .resume)
        #expect(planner.state == .playing)
        let secondPlay = planner.play()
        #expect(secondPlay == .none)
    }

    // MARK: - Stalls

    @Test func theClockStallsNearTheEnqueuedEndOnlyWhenTheFeedWaits() {
        var planner = Self.started()
        _ = Self.enqueue(&planner, until: Self.second)
        let start = planner.decide(now: 0, feed: Feed(arrivedAhead: 1))
        #expect(start == .start(at: 0))

        // 0.3 s left: no stall yet.
        let early = planner.decide(now: Self.ticks(0.7), feed: Feed(waitingForBytes: true))
        #expect(early == .none)
        // 0.24 s left, but the next frame's bytes are there (the feed just hasn't enqueued them).
        let bytesThere = planner.decide(now: Self.ticks(0.76), feed: Feed())
        #expect(bytesThere == .none)
        let point = Self.second - Self.ticks(0.25)
        #expect(planner.nextCheck(now: Self.ticks(0.7), feed: Feed(waitingForBytes: true)) == point)
        // Exactly at the point the watch was set for, waiting for bytes: the clock stops.
        let stall = planner.decide(now: point, feed: Feed(waitingForBytes: true))
        #expect(stall == .stop(.stall))
        #expect(planner.state == .waiting)
        let again = planner.decide(now: point, feed: Feed(waitingForBytes: true))
        #expect(again == .none)
    }

    /// Seen in the tests under load (Phase 34): a seek's start with one partial frame enqueued
    /// (16 ms) and the next frame's cached bytes being read, then a stall in the same millisecond.
    /// Neither a start nor a resume while the stall rule would stop the clock again at once.
    @Test func aStartOrResumeWaitsWhileTheStallRuleWouldStopItAgain() {
        let start: Int64 = 10 * 44_100
        let at = start * Self.cdTick
        var planner = Self.started(at: start)
        _ = Self.enqueue(&planner, until: at + 704 * Self.cdTick)
        // Plenty arrived, but the feed is reading and at most the stall point is enqueued.
        let reading = planner.decide(now: 0, feed: Feed(arrivedAhead: 20, waitingForBytes: true))
        #expect(reading == .none)
        #expect(planner.state == .waiting)
        // Also with the whole song arrived.
        let complete = planner.decide(now: 0, feed: Feed(arrivedAhead: 20, songArrived: true, waitingForBytes: true))
        #expect(complete == .none)
        // The read is in: the clock starts (with as little enqueued, when the feed doesn't wait,
        // for example because the renderer is full).
        let read = planner.decide(now: 0, feed: Feed(arrivedAhead: 20))
        #expect(read == .start(at: at))
        // The same start once more than the stall point is enqueued, while the feed reads.
        var more = Self.started(at: start)
        _ = Self.enqueue(&more, until: at + Self.ticks(0.26))
        let enqueued = more.decide(now: 0, feed: Feed(arrivedAhead: 20, waitingForBytes: true))
        #expect(enqueued == .start(at: at))
        // Exactly the stall point enqueued, while the feed reads: no start.
        var point = Self.started(at: start)
        _ = Self.enqueue(&point, until: at + Self.ticks(0.25))
        let atPoint = point.decide(now: 0, feed: Feed(arrivedAhead: 20, waitingForBytes: true))
        #expect(atPoint == .none)

        // A stall with 2 s arrived past the enqueued end resumes only once the feed doesn't
        // wait or more than the stall point is enqueued past the clock.
        var stalled = Self.stalled()
        let stillReading = stalled.decide(now: Self.ticks(0.8), feed: Feed(arrivedAhead: 2, waitingForBytes: true))
        #expect(stillReading == .none)
        #expect(stalled.isStalled)
        _ = Self.enqueue(&stalled, until: Self.ticks(1.1))
        let resumed = stalled.decide(now: Self.ticks(0.8), feed: Feed(arrivedAhead: 2, waitingForBytes: true))
        #expect(resumed == .resume)
    }

    /// Started, 1 s enqueued, and stalled with the clock at 0.8 s.
    static func stalled() -> EnginePlanner {
        var planner = started()
        _ = enqueue(&planner, until: second)
        _ = planner.decide(now: 0, feed: Feed(arrivedAhead: 1))
        _ = planner.decide(now: ticks(0.8), feed: Feed(waitingForBytes: true))
        return planner
    }

    @Test func aStallResumesByWhatArrivedPastTheEnqueuedEndOrCompletion() {
        var planner = Self.stalled()
        #expect(planner.isStalled)
        // More was enqueued meanwhile (0.7 s ahead of the clock): that doesn't count, only what
        // arrived past the enqueued end does.
        _ = Self.enqueue(&planner, until: Self.ticks(1.5))
        let few = planner.decide(now: Self.ticks(0.8), feed: Feed(arrivedAhead: 1.9))
        #expect(few == .none)
        let enough = planner.decide(now: Self.ticks(0.8), feed: Feed(arrivedAhead: 2))
        #expect(enough == .resume)
        #expect(planner.state == .playing)

        var complete = Self.stalled()
        let byCompletion = complete.decide(now: Self.ticks(0.8), feed: Feed(songArrived: true))
        #expect(byCompletion == .resume)

        // Paused during the stall: no resume until play, then by the same rule.
        var paused = Self.stalled()
        let pause = paused.pause()
        #expect(pause == .none)
        let whilePaused = paused.decide(now: Self.ticks(0.8), feed: Feed(songArrived: true))
        #expect(whilePaused == .none)
        let play = paused.play()
        #expect(play == .none)
        let resume = paused.decide(now: Self.ticks(0.8), feed: Feed(songArrived: true))
        #expect(resume == .resume)
    }

    // MARK: - The end

    @Test func theEndOfTheLastSongIsReportedOnce() {
        var planner = Self.started(total: 44_100)
        _ = Self.enqueue(&planner, until: Self.second)
        planner.feedEnded()
        let start = planner.decide(now: 0, feed: Feed(reachedEnd: true))
        #expect(start == .start(at: 0))
        #expect(planner.nextCheck(now: Self.ticks(0.5), feed: Feed(reachedEnd: true)) == Self.second)
        let before = planner.decide(now: Self.ticks(0.5), feed: Feed(reachedEnd: true))
        #expect(before == .none)
        let end = planner.decide(now: Self.second, feed: Feed(reachedEnd: true))
        #expect(end == .stop(.end))
        #expect(planner.state == .ended)
        let again = planner.decide(now: Self.second + 1, feed: Feed(reachedEnd: true))
        #expect(again == .none)
        let play = planner.play()
        #expect(play == .none)
        #expect(!planner.mayEnqueue(ticks: Self.block, now: Self.second))
        // A seek starts it again.
        planner.begin(song: 1, sampleRate: 44_100, ticksPerSample: Self.cdTick, totalSamples: 44_100, sample: 0, at: 0)
        #expect(planner.state == .waiting)
    }

    // MARK: - Generations

    @Test func everyLoadSeekRefillAndFailureStartsANewGeneration() {
        var planner = Self.started()
        var seen = [planner.generation]
        planner.begin(song: 1, sampleRate: 44_100, ticksPerSample: Self.cdTick, totalSamples: 0, sample: 220_500, at: 5 * Self.second)
        seen.append(planner.generation)
        #expect(planner.enqueuedEnd == 5 * Self.second)
        _ = Self.enqueue(&planner, until: 5 * Self.second + Self.block)
        _ = planner.automaticFlush(at: nil, now: 5 * Self.second)
        seen.append(planner.generation)
        planner.load(playing: true)
        seen.append(planner.generation)
        #expect(planner.state == .waiting)
        #expect(!planner.mayEnqueue(ticks: Self.block, now: 0))
        planner.begin(song: 2, sampleRate: 44_100, ticksPerSample: Self.cdTick, totalSamples: 0, sample: 0, at: 0)
        seen.append(planner.generation)
        _ = planner.fail(.playback(.server))
        seen.append(planner.generation)
        #expect(Set(seen).count == seen.count)
    }

    // MARK: - Two songs and automatic flushes

    /// Song 1 (44.1 kHz, 2 s) fully enqueued, song 2 (96 kHz) joined and 0.5 s of it enqueued,
    /// the clock started at 0.
    static func twoSongs() -> (planner: EnginePlanner, join: Int64) {
        var planner = started(total: 88_200)
        let join: Int64 = 88_200 * cdTick
        _ = enqueue(&planner, until: join)
        let at = planner.join(song: 2, sampleRate: 96_000, ticksPerSample: highTick, totalSamples: 96_000)
        precondition(at == join)
        _ = enqueue(&planner, until: join + 48_000 * highTick)
        _ = planner.decide(now: 0, feed: Feed(arrivedAhead: 1))
        return (planner, join)
    }

    /// Phase 34 (`EngineOutput.replaceNext`): the renderer flushed from the join tick; the joined
    /// song leaves the timeline and the feed goes on from the join, the first song still closed there.
    @Test func cuttingTheEnqueuedAudioAtTheJoinLeavesTheFirstSongAlone() {
        var (planner, join) = Self.twoSongs()
        let generation = planner.generation
        planner.cutEnqueued(at: join)
        let songs = planner.timeline.segments.map(\.song)
        #expect(songs == [1])
        #expect(planner.timeline.segments.first?.end == join)
        #expect(planner.enqueuedEnd == join)
        #expect(planner.generation != generation, "reads from before are stale")
        #expect(planner.state == .playing)
        // At or past the enqueued end: nothing to cut.
        planner.cutEnqueued(at: join)
        #expect(planner.timeline.segments.count == 1)
        #expect(planner.enqueuedEnd == join)
    }

    @Test func theNextSongJoinsOnTheTickAfterTheLastSample() {
        let (planner, join) = Self.twoSongs()
        #expect(join == 2 * Self.second)
        #expect(planner.state == .playing)
        #expect(planner.timeline.segments.map(\.song) == [1, 2])
        #expect(planner.timeline.segments[0].end == join)
        #expect(planner.timeline.segments[1].start == join)
        #expect(planner.timeline.segments[1].origin == join)
        #expect(Self.at(planner.timeline, join - 1) == [1, 88_199])
        #expect(Self.at(planner.timeline, join) == [2, 0])
        // The check before the join, to report the song at the clock.
        #expect(planner.nextCheck(now: Self.second, feed: Feed()) == join)
        var passed = planner
        let early = passed.clockPassed(join - 1)
        #expect(early == [])
        let atJoin = passed.clockPassed(join)
        #expect(atJoin == [1])
    }

    @Test func anAutomaticFlushRefillsFromTheClock() {
        // In song 1, the clock running at 1 s: from the clock, whatever the flush time.
        var inFirst = Self.twoSongs().planner
        let generation = inFirst.generation
        let first = inFirst.automaticFlush(at: Self.ticks(1.5), now: Self.second)
        #expect(first == Refill(song: 1, sample: 44_100, tick: 44_100 * Self.cdTick))
        #expect(inFirst.generation != generation)
        #expect(inFirst.enqueuedEnd == 44_100 * Self.cdTick)
        #expect(inFirst.timeline.segments.map(\.song) == [1])
        #expect(inFirst.state == .playing)
        #expect(inFirst.pendingStart == nil)

        // A flush time the notification doesn't give, and one before the clock: the same.
        var unknown = Self.twoSongs().planner
        let fromClock = unknown.automaticFlush(at: nil, now: Self.second)
        #expect(fromClock == first)
        var early = Self.twoSongs().planner
        let beforeClock = early.automaticFlush(at: Self.ticks(0.2), now: Self.second)
        #expect(beforeClock == first)

        // The clock between two samples: the next whole one.
        var between = Self.twoSongs().planner
        let next = between.automaticFlush(at: 0, now: 100 * Self.cdTick + 1)
        #expect(next == Refill(song: 1, sample: 101, tick: 101 * Self.cdTick))

        // The clock in song 2.
        let pair = Self.twoSongs()
        var inSecond = pair.planner
        let second = inSecond.automaticFlush(at: nil, now: pair.join + 1_000)
        #expect(second == Refill(song: 2, sample: 2, tick: pair.join + 2 * Self.highTick))
        #expect(inSecond.timeline.segments.map(\.song) == [1, 2])
        #expect(inSecond.timeline.segments[0].end == pair.join)
        #expect(inSecond.timeline.segments[1].end == nil)
    }

    @Test func anAutomaticFlushThatLostNothingOrCameAfterTheEndIsIgnored() {
        var planner = Self.twoSongs().planner
        let generation = planner.generation
        let end = planner.enqueuedEnd
        let past = planner.automaticFlush(at: end, now: Self.second)
        #expect(past == nil)
        #expect(planner.generation == generation)
        #expect(planner.enqueuedEnd == end)

        var ended = Self.started(total: 44_100)
        _ = Self.enqueue(&ended, until: Self.second)
        ended.feedEnded()
        _ = ended.decide(now: 0, feed: Feed(reachedEnd: true))
        _ = ended.decide(now: Self.second, feed: Feed(reachedEnd: true))
        #expect(ended.state == .ended)
        let afterEnd = ended.automaticFlush(at: 0, now: Self.second)
        #expect(afterEnd == nil)
    }

    @Test func anAutomaticFlushWhileTheClockStandsStartsAgainThereByTheStartRule() {
        var planner = Self.twoSongs().planner
        let pause = planner.pause()
        #expect(pause == .stop(.pause))
        // The clock stands at 1 s.
        let refill = planner.automaticFlush(at: Self.ticks(0.9), now: Self.second)
        #expect(refill == Refill(song: 1, sample: 44_100, tick: 44_100 * Self.cdTick))
        #expect(planner.pendingStart == 44_100 * Self.cdTick)
        #expect(planner.state == .paused)
        let play = planner.play()
        #expect(play == .none)
        let nothingYet = planner.decide(now: Self.second, feed: Feed(songArrived: true))
        #expect(nothingYet == .none)
        _ = Self.enqueue(&planner, until: 44_100 * Self.cdTick + Self.block)
        let start = planner.decide(now: Self.second, feed: Feed(songArrived: true))
        #expect(start == .start(at: 44_100 * Self.cdTick))

        // Stalled: the stall becomes a start at the clock.
        var stalled = Self.stalled()
        let fromStall = stalled.automaticFlush(at: nil, now: Self.ticks(0.8))
        #expect(fromStall?.sample == 35_280)
        #expect(!stalled.isStalled)
        #expect(stalled.pendingStart == 35_280 * Self.cdTick)
        #expect(stalled.state == .waiting)

        // A start that waits: from the start position.
        var waiting = Self.started(at: 44_100)
        _ = Self.enqueue(&waiting, until: 44_100 * Self.cdTick + Self.block)
        let fromStart = waiting.automaticFlush(at: nil, now: 0)
        #expect(fromStart == Refill(song: 1, sample: 44_100, tick: 44_100 * Self.cdTick))
        #expect(waiting.pendingStart == 44_100 * Self.cdTick)
        #expect(waiting.enqueuedEnd == 44_100 * Self.cdTick)
    }

    @Test func aRefillWhileTheClockRunsHoldsTheStallCheckUntilItsFirstBuffer() throws {
        let stallLow = Self.ticks(0.25)
        var planner = Self.started()
        _ = Self.enqueue(&planner, until: Self.second)
        let start = planner.decide(now: 0, feed: Feed(arrivedAhead: 1))
        #expect(start == .start(at: 0))
        let now = Self.second / 2
        let flushed = planner.automaticFlush(at: nil, now: now)
        let refill = try #require(flushed)
        #expect(refill == Refill(song: 1, sample: 22_050, tick: 22_050 * Self.cdTick))
        #expect(planner.refillHold == refill.tick + stallLow)

        // Nothing enqueued yet and the feed waits for its read: no stall, the clock runs on.
        let waiting = planner.decide(now: now, feed: Feed(waitingForBytes: true))
        #expect(waiting == .none)
        #expect(planner.state == .playing)
        #expect(planner.nextCheck(now: now, feed: Feed(waitingForBytes: true)) == refill.tick + stallLow)

        // Only the landing frame's tail is in (16 ms) and the next frame is being read: the hold
        // stays, no stall (the review of Phase 34's increment 1).
        var tail = planner
        _ = Self.enqueue(&tail, until: refill.tick + 704 * Self.cdTick)
        #expect(tail.refillHold == refill.tick + stallLow)
        let reading = tail.decide(now: now, feed: Feed(waitingForBytes: true))
        #expect(reading == .none)
        #expect(tail.state == .playing)
        // Exactly the stall point enqueued past the refill: still held; one tick more ends it.
        var point = planner
        _ = Self.enqueue(&point, until: refill.tick + stallLow)
        #expect(point.refillHold == refill.tick + stallLow)
        _ = Self.enqueue(&point, until: refill.tick + stallLow + 1)
        #expect(point.refillHold == nil)

        // The first buffers are in: the stall rule as always (here, plenty is enqueued).
        var filled = planner
        _ = Self.enqueue(&filled, until: refill.tick + Self.second)
        #expect(filled.refillHold == nil)
        let plenty = filled.decide(now: now, feed: Feed(waitingForBytes: true))
        #expect(plenty == .none)

        // No buffer by the hold's tick: then the feed really lacks bytes, a stall.
        var late = planner
        let stall = late.decide(now: refill.tick + stallLow, feed: Feed(waitingForBytes: true))
        #expect(stall == .stop(.stall))
    }

    @Test func aFailureStopsTheClockOnceAndASeekRecovers() {
        var planner = Self.started()
        _ = Self.enqueue(&planner, until: Self.second)
        _ = planner.decide(now: 0, feed: Feed(arrivedAhead: 1))
        let failure = planner.fail(.playback(.network))
        #expect(failure == .stop(.failure))
        #expect(planner.state == .failed(.playback(.network)))
        let second = planner.fail(.playback(.server))
        #expect(second == .none)
        #expect(planner.state == .failed(.playback(.network)))
        let play = planner.play()
        #expect(play == .none)
        #expect(!planner.mayEnqueue(ticks: Self.block, now: 0))
        let refused = Self.enqueue(&planner, until: 2 * Self.second)
        #expect(!refused)
        planner.begin(song: 1, sampleRate: 44_100, ticksPerSample: Self.cdTick, totalSamples: 0, sample: 0, at: 0)
        #expect(planner.state == .waiting)
        planner.stop()
        #expect(planner.state == .idle)
        let whenIdle = planner.fail(.playback(.network))
        #expect(whenIdle == .none)
    }

    @Test func aRecoveryStartsTheNewClockByTheStartRuleWhereTheOldOneWas() {
        // Running: unlike an automatic flush, the clock doesn't run on (the new one stands).
        var running = Self.started()
        _ = Self.enqueue(&running, until: Self.second)
        let start = running.decide(now: 0, feed: Feed(arrivedAhead: 1))
        #expect(start == .start(at: 0))
        let refill = running.recover(now: Self.second / 2)
        #expect(refill == Refill(song: 1, sample: 22_050, tick: 22_050 * Self.cdTick))
        #expect(running.pendingStart == 22_050 * Self.cdTick)
        #expect(running.enqueuedEnd == 22_050 * Self.cdTick)
        #expect(!running.isRunning)
        #expect(running.refillHold == nil)
        #expect(running.state == .waiting)
        let nothingYet = running.decide(now: 0, feed: Feed(songArrived: true))
        #expect(nothingYet == .none)
        _ = Self.enqueue(&running, until: 22_050 * Self.cdTick + Self.block)
        let again = running.decide(now: 0, feed: Feed(songArrived: true))
        #expect(again == .start(at: 22_050 * Self.cdTick))

        // Paused stays paused; playing again starts it by the start rule.
        var paused = Self.started()
        _ = Self.enqueue(&paused, until: Self.second)
        _ = paused.decide(now: 0, feed: Feed(arrivedAhead: 1))
        _ = paused.pause()
        let fromPause = paused.recover(now: Self.second / 2)
        #expect(fromPause?.sample == 22_050)
        #expect(paused.state == .paused)
        let play = paused.play()
        #expect(play == .none)
        _ = Self.enqueue(&paused, until: 22_050 * Self.cdTick + Self.block)
        let played = paused.decide(now: 0, feed: Feed(songArrived: true))
        #expect(played == .start(at: 22_050 * Self.cdTick))

        // Stalled: the stall becomes a start at the clock.
        var stalled = Self.stalled()
        let fromStall = stalled.recover(now: Self.ticks(0.8))
        #expect(fromStall?.sample == 35_280)
        #expect(!stalled.isStalled)
        #expect(stalled.state == .waiting)

        // Nothing plays: stopped, opening, failed, ended.
        var idle = EnginePlanner()
        let whenIdle = idle.recover(now: 0)
        #expect(whenIdle == nil)
        var opening = EnginePlanner()
        opening.load(playing: true)
        let whenOpening = opening.recover(now: 0)
        #expect(whenOpening == nil)
        var failed = Self.started()
        _ = failed.fail(.playback(.network))
        let whenFailed = failed.recover(now: 0)
        #expect(whenFailed == nil)
        var ended = Self.started(total: 100)
        _ = Self.enqueue(&ended, until: 100 * Self.cdTick)
        ended.feedEnded()
        _ = ended.decide(now: 0, feed: Feed(reachedEnd: true))
        _ = ended.decide(now: 100 * Self.cdTick, feed: Feed(reachedEnd: true))
        #expect(ended.state == .ended)
        let whenEnded = ended.recover(now: 100 * Self.cdTick)
        #expect(whenEnded == nil)
    }

    @Test func aRendererLostWithTheMediaServicesStandsUntilTheRecovery() {
        // Running: the clock stops without a failure; the wish to play stays.
        var running = Self.started()
        _ = Self.enqueue(&running, until: Self.second)
        _ = running.decide(now: 0, feed: Feed(arrivedAhead: 1))
        #expect(running.isRunning)
        let generation = running.generation
        let runningLost = running.rendererLost()
        #expect(runningLost)
        #expect(running.generation != generation)
        #expect(!running.isRunning)
        #expect(running.awaitsRenderer)
        #expect(running.failure == nil)
        #expect(running.wantsToPlay)
        #expect(running.state == .waiting)
        // Once: a second loss changes nothing; nothing starts, resumes or is fed meanwhile.
        let lostAgain = running.rendererLost()
        #expect(!lostAgain)
        let play = running.play()
        #expect(play == .none)
        let decided = running.decide(now: Self.second / 2, feed: Feed(songArrived: true))
        #expect(decided == .none)
        #expect(!running.mayEnqueue(ticks: Self.block, now: Self.second / 2))
        // The recovery starts the new clock where the old one was, by the start rule.
        let refill = running.recover(now: Self.second / 2)
        #expect(refill?.sample == 22_050)
        #expect(!running.awaitsRenderer)
        #expect(running.pendingStart == 22_050 * Self.cdTick)
        _ = Self.enqueue(&running, until: 22_050 * Self.cdTick + Self.block)
        let start = running.decide(now: 0, feed: Feed(songArrived: true))
        #expect(start == .start(at: 22_050 * Self.cdTick))

        // Paused stays paused; Play doesn't start it before the recovery.
        var paused = Self.started()
        _ = Self.enqueue(&paused, until: Self.second)
        _ = paused.decide(now: 0, feed: Feed(arrivedAhead: 1))
        _ = paused.pause()
        let pausedLost = paused.rendererLost()
        #expect(pausedLost)
        #expect(paused.state == .paused)
        let playPaused = paused.play()
        #expect(playPaused == .none)
        #expect(paused.state == .waiting)
        _ = paused.recover(now: Self.second / 2)
        #expect(!paused.awaitsRenderer)

        // A load or a stop forgets it; nothing plays: no loss.
        var loaded = Self.started()
        _ = loaded.rendererLost()
        loaded.load(playing: true)
        #expect(!loaded.awaitsRenderer)
        var idle = EnginePlanner()
        let idleLost = idle.rendererLost()
        #expect(!idleLost)
        var failed = Self.started()
        _ = failed.fail(.playback(.network))
        let failedLost = failed.rendererLost()
        #expect(!failedLost)
    }
}
