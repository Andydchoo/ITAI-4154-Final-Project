import Foundation
@testable import JellyfinMusicCore
import Testing

/// The slow-link rule (Phase 36, decision 5; `EngineOptions.StartMargin`) as plain values: the
/// planner and its arrival meter driven with made-up wall times and arrivals, looked at every
/// 25 ms as the output's watch does. Mutating calls stay outside `#expect`.
@Suite("Engine start margin")
struct EngineStartMarginTests {
    typealias Feed = EnginePlanner.Feed

    static let margin = EngineOptions.StartMargin()
    static let step = 0.025
    /// What the feed has enqueued from the start position in these tests.
    static let enqueued = 0.1

    static func options(_ margin: EngineOptions.StartMargin? = margin) -> EngineOptions { EngineOptions(startMargin: margin) }

    /// Song 1 (44.1 kHz) placed at sample 0 with 0.1 s enqueued, wanting to play.
    static func placed(total seconds: Double? = nil, options: EngineOptions = options()) -> EnginePlanner {
        var planner = EnginePlannerTests.started(total: seconds.map { Int64($0 * 44_100) } ?? 0, options: options)
        _ = planner.enqueued(until: EngineTime.ticks(seconds: enqueued))
        return planner
    }

    struct Outcome: Equatable {
        let action: EnginePlanner.Action
        let at: Double
    }

    /// Looks every 25 ms from `from` to `to` (wall seconds) with `arrived(t)` song seconds
    /// arrived from the clock (enqueued plus the bytes after), the clock standing at `now`; the
    /// first action that isn't `.none`, and when.
    static func run(
        _ planner: inout EnginePlanner, from: Double = 0, to: Double, now: Int64 = 0, enqueuedAhead: Double = enqueued,
        songArrived: @escaping (Double) -> Bool = { _ in false }, arrived: (Double) -> Double
    ) -> Outcome? {
        var t = from
        while t <= to + 1e-9 {
            let feed = Feed(arrivedAhead: max(0, arrived(t) - enqueuedAhead), songArrived: songArrived(t), wallTime: t)
            let action = planner.decide(now: now, feed: feed)
            if action != .none { return Outcome(action: action, at: t) }
            t += step
        }
        return nil
    }

    /// A link that gives `rate` song seconds a second from `after` on, with `first` arrived by then.
    static func link(rate: Double, first: Double = enqueued, after: Double = 0) -> (Double) -> Double {
        { t in t < after ? first : first + rate * (t - after) }
    }

    // MARK: - The meter

    @Test func theMeterLeavesOutTheWaitForTheFirstByteAndTheFirstLump() {
        var meter = EngineArrivalMeter(generation: 1)
        // 2 s of nothing (the first byte's wait), then a lump of 1.5 s, then 0.5 s a second.
        for t in stride(from: 0.0, through: 2.0, by: 0.025) { meter.observe(0.1, at: t, window: 2) }
        #expect(meter.rate(minimumSpan: 0.5) == nil)
        meter.observe(1.6, at: 2.025, window: 2)
        #expect(meter.hasGrown)
        #expect(meter.rate(minimumSpan: 0.5) == nil, "unknown before half a second of growth")
        var t = 2.025
        var arrived = 1.6
        while t < 3.0 {
            t += 0.025
            arrived += 0.5 * 0.025
            meter.observe(arrived, at: t, window: 2)
        }
        let rate = meter.rate(minimumSpan: 0.5)
        #expect(rate.map { abs($0 - 0.5) < 1e-6 } == true, "the lump and the wait before it left out: \(String(describing: rate))")
    }

    @Test func theMeterTakesTheLastWindowAndCountsAgainAfterAFall() {
        var meter = EngineArrivalMeter(generation: 1)
        meter.observe(0, at: 0, window: 2)
        // 1 song second a second for 4 s, then 0.25 a second for 2 s: the window sees the slow part.
        var arrived = 0.0
        var t = 0.0
        while t < 6 {
            t += 0.025
            arrived += (t <= 4 ? 1 : 0.25) * 0.025
            meter.observe(arrived, at: t, window: 2)
        }
        let slow = meter.rate(minimumSpan: 0.5)
        #expect(slow.map { abs($0 - 0.25) < 0.02 } == true, "\(String(describing: slow))")
        // A fall of more than half a second (a source looked at anew) starts the count again.
        meter.observe(arrived - 1, at: t + 0.025, window: 2)
        #expect(!meter.hasGrown)
        #expect(meter.rate(minimumSpan: 0.5) == nil)
        // A small dip (the noise of counting by bytes) doesn't.
        var noisy = EngineArrivalMeter(generation: 1)
        noisy.observe(0, at: 0, window: 2)
        noisy.observe(0.2, at: 0.1, window: 2)
        noisy.observe(0.15, at: 0.2, window: 2)
        #expect(noisy.hasGrown)
        // A rise under the growth's least (0.1 s) in one step isn't the first growth; several are.
        var trickle = EngineArrivalMeter(generation: 1)
        trickle.observe(0, at: 0, window: 2)
        trickle.observe(0.05, at: 0.1, window: 2)
        #expect(!trickle.hasGrown)
        trickle.observe(0.1, at: 0.2, window: 2)
        #expect(trickle.hasGrown)
        // An infinite amount (the song has arrived) or a time going back is ignored.
        trickle.observe(.infinity, at: 0.3, window: 2)
        trickle.observe(5, at: 0.05, window: 2)
        #expect(trickle.samples.count == 1)
    }

    @Test func valuesTheRuleCantUseAreReplaced() {
        let wild = EngineOptions.StartMargin(horizon: .nan, cap: -1, window: 0, minimumSpan: 5, headroom: .nan, clockSpeed: .infinity).sanitized
        #expect(wild.horizon == 10)
        #expect(wild.headroom == 0.9)
        #expect(EngineOptions.StartMargin(headroom: 2).sanitized.headroom == 1)
        #expect(EngineOptions.StartMargin(headroom: 0).sanitized.headroom == 0.9)
        #expect(wild.cap == 8)
        #expect(wild.window == 2)
        #expect(wild.minimumSpan == 2, "at most the window")
        #expect(wild.clockSpeed == 1)
        #expect(EngineOptions.StartMargin(cap: 1e9).sanitized.cap == EngineOptions.longest)
        #expect(EngineOptions(startMargin: .app).sanitized.startMargin == .app)
        #expect(EngineOptions().sanitized.startMargin == nil)
    }

    // MARK: - Starts

    /// A fast link: the first byte after 0.3 s, then a lump of 3 s (or 4 song seconds a second):
    /// the start rule holds before the rate is known, at the same look as without the rule.
    @Test func aFastLinkStartsAtTheSameLookAsWithoutTheRule() {
        let links: [(Double) -> Double] = [
            { t in t < 0.3 ? 0.1 : 3.1 },
            Self.link(rate: 4, after: 0.3),
        ]
        for (index, arrived) in links.enumerated() {
            var with = Self.placed()
            var without = Self.placed(options: Self.options(nil))
            let ruled = Self.run(&with, to: 3, arrived: arrived)
            let plain = Self.run(&without, to: 3, arrived: arrived)
            #expect(ruled != nil && ruled == plain, "link \(index): \(String(describing: ruled)) \(String(describing: plain))")
            #expect(with.lastMargin?.reason == .unknown, "link \(index)")
            #expect(with.lastMargin?.waited == 0)
            #expect(without.lastMargin == nil)
        }
    }

    /// A link that speeds up (0.3 song seconds a second for 1 s, then 1.2): the rate is taken
    /// over the last 2 s, so the first slow second still counts for a while and the start comes
    /// later than by the start rule alone (1.1 s), but long before the cap, and earlier than the
    /// first second's rate would have asked (0.25 + (1 − 0.9 × 0.3) × 10 = 7.55 s arrived).
    @Test func aLinkThatSpeedsUpStartsOnceTheWindowHasMovedOn() {
        var planner = Self.placed()
        let arrived: (Double) -> Double = { t in t < 1 ? 0.1 + 0.3 * t : 0.4 + 1.2 * (t - 1) }
        let outcome = Self.run(&planner, to: 20, arrived: arrived)
        #expect(outcome?.action == .start(at: 0))
        let margin = planner.lastMargin
        #expect(margin?.reason == .fast || margin?.reason == .slow, "\(String(describing: margin))")
        let at = outcome?.at ?? 99
        #expect(at > 1.1 && at < 3, "\(String(describing: outcome)) \(String(describing: margin))")
        #expect(margin?.buffer.map { $0 < 7.25 } == true)
    }

    /// Half the song's rate on a song with 6 s left: the margin, planned with 90 % of the rate, is
    /// 0.25 + (1 − 0.45) × 6 = 3.55 s, and the clock starts at the first look with that much
    /// arrived, not before. The log's rate is the measured one (0.5).
    @Test func aSlowLinkWaitsForTheMarginThatLastsToTheSongsEnd() {
        var planner = Self.placed(total: 6)
        let arrived = Self.link(rate: 0.5)
        let outcome = Self.run(&planner, to: 20, arrived: arrived)
        let margin = planner.lastMargin
        #expect(outcome?.action == .start(at: 0))
        #expect(margin?.reason == .slow, "\(String(describing: margin))")
        #expect(margin?.needed.map { abs($0 - 3.55) < 0.01 } == true, "\(String(describing: margin))")
        #expect(margin?.rate.map { abs($0 - 0.5) < 0.01 } == true)
        #expect(margin?.buffer.map { $0 >= 3.55 && $0 < 3.55 + 0.5 * Self.step + 1e-9 } == true, "\(String(describing: margin))")
        // The start rule (0.5 s) held at 0.8 s: the margin waited the rest.
        let at = outcome?.at ?? 0
        #expect(abs(at - 6.9) < Self.step + 1e-9, "\(at)")
        #expect(margin.map { abs($0.waited - (at - 0.8)) < Self.step + 1e-9 } == true, "\(String(describing: margin))")
    }

    /// With no total (or a long song), the horizon: 0.25 + (1 − 0.9 × 0.25) × 10 = 8 s at a quarter
    /// of the song's rate, more than the cap lets arrive: the cap ends the wait 8 s after the start
    /// rule.
    @Test func aLinkThatNeverKeepsUpStartsAtTheCap() {
        var planner = Self.placed()
        let outcome = Self.run(&planner, to: 30, arrived: Self.link(rate: 0.25))
        let margin = planner.lastMargin
        #expect(outcome?.action == .start(at: 0))
        #expect(margin?.reason == .capped, "\(String(describing: margin))")
        #expect(margin?.needed.map { abs($0 - 8) < 0.01 } == true)
        // The start rule held at 1.6 s; the cap 8 s after it.
        let at = outcome?.at ?? 0
        #expect(at >= 9.6 - 1e-9 && at < 9.6 + 2 * Self.step, "\(at)")
        #expect(margin.map { $0.waited >= 8 && $0.waited < 8 + 2 * Self.step } == true, "\(String(describing: margin))")
        #expect(margin?.buffer.map { abs($0 - (0.1 + 0.25 * at)) < 1e-6 } == true)
    }

    @Test func aSongThatHasArrivedStartsAtOnceWhateverTheRate() {
        var planner = Self.placed()
        // Slow for 3 s (the rate known, below 1), then every byte is there.
        let outcome = Self.run(&planner, to: 10, songArrived: { $0 >= 3 }, arrived: Self.link(rate: 0.2))
        #expect(outcome?.action == .start(at: 0))
        #expect(outcome.map { abs($0.at - 3) < Self.step + 1e-9 } == true, "\(String(describing: outcome))")
        let margin = planner.lastMargin
        #expect(margin?.reason == .arrived)
        #expect(margin?.buffer == nil)
        #expect(margin?.rate.map { abs($0 - 0.2) < 0.01 } == true)
    }

    /// The rate unknown when the start rule holds (a first growth less than half a second before):
    /// the start rule alone, as before.
    @Test func aRateNotYetKnownLeavesTheStartRuleAlone() {
        var planner = Self.placed()
        // 0.9 song seconds a second: 0.5 s arrived 0.44 s after the first byte.
        let outcome = Self.run(&planner, to: 5, arrived: Self.link(rate: 0.9))
        #expect(outcome?.action == .start(at: 0))
        #expect(planner.lastMargin?.reason == .unknown)
        #expect(planner.lastMargin?.rate == nil)
        #expect((outcome?.at ?? 99) < 0.5)
    }

    /// The stall rule holds a start back while the feed reads (0.1 s enqueued, under the stall
    /// point): that time isn't the margin's, and the pass made at the first look holds.
    @Test func aStartHeldBackByTheStallRuleKeepsTheMarginsPass() {
        var planner = Self.placed()
        let reading = planner.decide(now: 0, feed: Feed(arrivedAhead: 3, waitingForBytes: true, wallTime: 0))
        #expect(reading == .none)
        let still = planner.decide(now: 0, feed: Feed(arrivedAhead: 3, waitingForBytes: true, wallTime: 0.2))
        #expect(still == .none)
        let start = planner.decide(now: 0, feed: Feed(arrivedAhead: 3, wallTime: 0.4))
        #expect(start == .start(at: 0))
        #expect(planner.lastMargin?.reason == .unknown)
        #expect(planner.lastMargin?.waited == 0)
    }

    @Test func withoutAWallTimeTheRuleIsntApplied() {
        var planner = Self.placed()
        let start = planner.decide(now: 0, feed: Feed(arrivedAhead: 0.4))
        #expect(start == .start(at: 0))
        #expect(planner.lastMargin == nil)
        #expect(planner.meter == nil)
    }

    /// The rule's times are song seconds: at 5 song seconds a wall second (the scenario tests'
    /// clock) the cap of 8 s is 1.6 wall seconds.
    @Test func theClockSpeedScalesTheRateAndTheCap() {
        var planner = Self.placed(options: Self.options(EngineOptions.StartMargin(clockSpeed: 5)))
        // A quarter of the song's rate at that speed: 1.25 song seconds a wall second.
        let outcome = Self.run(&planner, to: 10, arrived: Self.link(rate: 1.25))
        let margin = planner.lastMargin
        #expect(margin?.reason == .capped, "\(String(describing: margin))")
        #expect(margin?.rate.map { abs($0 - 0.25) < 0.01 } == true)
        // The start rule at 0.32 wall seconds, the cap 1.6 after it.
        let at = outcome?.at ?? 0
        #expect(at >= 1.92 - 1e-9 && at < 1.92 + 2 * Self.step, "\(at)")
    }

    /// A seek is a new wait: what the link did before doesn't count.
    @Test func aSeekMeasuresAgain() {
        var planner = Self.placed()
        _ = Self.run(&planner, to: 2, arrived: Self.link(rate: 0.1))
        #expect(planner.meter?.rate(minimumSpan: 0.5) != nil)
        planner.begin(song: 1, sampleRate: 44_100, ticksPerSample: EnginePlannerTests.cdTick, totalSamples: 0, sample: 44_100, at: 44_100 * EnginePlannerTests.cdTick)
        _ = planner.enqueued(until: 44_100 * EnginePlannerTests.cdTick + EngineTime.ticks(seconds: Self.enqueued))
        // A lump: the start rule at once, the rate unknown again.
        let outcome = Self.run(&planner, from: 2, to: 3, arrived: { t in t < 2.1 ? 0.1 : 2 })
        #expect(outcome?.action == .start(at: 44_100 * EnginePlannerTests.cdTick))
        #expect(planner.lastMargin?.reason == .unknown)
    }

    // MARK: - Resumes

    /// Started, 1 s enqueued, stalled with the clock at 0.8 s (0.2 s enqueued ahead of it).
    static func stalled() -> EnginePlanner {
        var planner = placed()
        _ = planner.enqueued(until: EngineTime.ticksPerSecond)
        _ = planner.decide(now: 0, feed: Feed(arrivedAhead: 1, wallTime: 0))
        _ = planner.decide(now: EngineTime.ticks(seconds: 0.8), feed: Feed(waitingForBytes: true, wallTime: 0.1))
        return planner
    }

    /// A stall on a link at half the song's rate: the resume rule (2 s arrived past the enqueued
    /// end) holds first, then the margin (0.25 + (1 − 0.45) × 10 = 5.75 s ahead of the clock).
    @Test func aResumeOnASlowLinkWaitsForTheMarginToo() {
        var planner = Self.stalled()
        #expect(planner.isStalled)
        let now = EngineTime.ticks(seconds: 0.8)
        // Ahead of the clock: the 0.2 s enqueued, plus what arrives past it.
        let arrived = { (t: Double) in 0.2 + 0.5 * (t - 0.1) }
        let outcome = Self.run(&planner, from: 0.1, to: 30, now: now, enqueuedAhead: 0.2, arrived: arrived)
        #expect(outcome?.action == .resume)
        let margin = planner.lastMargin
        #expect(margin?.reason == .slow, "\(String(describing: margin))")
        #expect(margin?.needed.map { abs($0 - 5.75) < 0.01 } == true)
        // The resume rule at 4.1 s (2 s past the enqueued end), the margin at 11.2 s.
        let at = outcome?.at ?? 0
        #expect(abs(at - 11.2) < Self.step + 1e-9, "\(at)")
        #expect(margin.map { abs($0.waited - 7.1) < Self.step + 1e-9 } == true, "\(String(describing: margin))")

        // At a tenth of the song's rate: the cap, 8 s after the resume rule (20.1 s).
        var capped = Self.stalled()
        let slow = Self.run(&capped, from: 0.1, to: 60, now: now, enqueuedAhead: 0.2) { t in 0.2 + 0.1 * (t - 0.1) }
        #expect(slow?.action == .resume)
        #expect(capped.lastMargin?.reason == .capped)
        #expect(slow.map { $0.at >= 28.1 - 1e-9 && $0.at < 28.1 + 2 * Self.step } == true, "\(String(describing: slow))")

        // Bytes that come back fast after a pause in the link (a retry): the resume rule alone.
        var retried = Self.stalled()
        let back = Self.run(&retried, from: 0.1, to: 10, now: now, enqueuedAhead: 0.2) { t in t < 3 ? 0.2 : 0.2 + 3 }
        #expect(back.map { abs($0.at - 3) < Self.step + 1e-9 } == true, "\(String(describing: back))")
        #expect(retried.lastMargin?.reason == .unknown)
    }

    /// A link faster than the song after a stall: the resume rule holds after the rate is known
    /// (2 s arrived at 1.5 song seconds a second), so the margin says `fast`, at the same look
    /// as without the rule.
    /// Also at 1.05, where 90 % of the rate (the margin's headroom) would be below 1: whether the
    /// link keeps up is judged on the measured rate, so no link that keeps up waits longer.
    @Test(arguments: [1.5, 1.05])
    func aResumeOnALinkFasterThanTheSongIsTheResumeRule(_ rate: Double) {
        let now = EngineTime.ticks(seconds: 0.8)
        let arrived = { (t: Double) in 0.2 + rate * (t - 0.1) }
        var with = Self.stalled()
        let ruled = Self.run(&with, from: 0.1, to: 10, now: now, enqueuedAhead: 0.2, arrived: arrived)
        var without = EnginePlannerTests.stalled()
        let plain = Self.run(&without, from: 0.1, to: 10, now: now, enqueuedAhead: 0.2, arrived: arrived)
        #expect(ruled?.action == .resume)
        #expect(ruled == plain, "\(String(describing: ruled)) \(String(describing: plain))")
        #expect(with.lastMargin?.reason == .fast, "\(String(describing: with.lastMargin))")
        #expect(with.lastMargin?.rate.map { abs($0 - rate) < 0.01 } == true)
    }

    // MARK: - New waits

    /// A refill of a clock that stood (an automatic flush) and a recovery change the generation
    /// but not the position: the count starts again there (the review of increment 4 kept that:
    /// a start right after one goes by the start rule alone). Before the flush the link's rate of
    /// 0.1 was known and the start waited for its margin; afterwards, with the same link, the rate
    /// is unknown, so the start rule (0.5 s arrived) starts the clock at the first look. A meter
    /// carried across would have kept the start waiting.
    @Test(arguments: [false, true])
    func aRefillOrARecoveryMeasuresAgain(_ recovery: Bool) {
        var planner = Self.placed()
        let arrived = Self.link(rate: 0.1)
        let before = Self.run(&planner, to: 6, arrived: arrived)
        #expect(before == nil, "still waiting for the margin: \(String(describing: planner.lastMargin))")
        #expect(planner.meter?.rate(minimumSpan: 0.5) != nil)
        let refill = recovery ? planner.recover(now: 0) : planner.automaticFlush(at: nil, now: 0)
        #expect(refill?.tick == 0)
        #expect(planner.pendingStart == 0)
        _ = planner.enqueued(until: EngineTime.ticks(seconds: Self.enqueued))
        let after = Self.run(&planner, from: 6.025, to: 7, arrived: arrived)
        #expect(after?.action == .start(at: 0))
        #expect(after.map { abs($0.at - 6.025) < 1e-9 } == true, "\(String(describing: after))")
        #expect(planner.lastMargin?.reason == .unknown)
    }

    // MARK: - The app's player

    /// The app's player has the rule on (and opens the next song when safe); the proof's and the
    /// output tests' default has it off.
    @Test func theAppsPlayerHasTheRuleOn() {
        let options = OwnPlayerEngine.appOptions(EngineOptions(muted: true))
        #expect(options.startMargin == .app)
        #expect(options.nextOpen == .safe)
        #expect(options.muted)
        #expect(EngineOptions().startMargin == nil)
    }
}
