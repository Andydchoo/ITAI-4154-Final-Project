import Foundation

/// The slow-link start (Phase 36, decision 5; the API gotchas in `phases/36-engine-only.md` ›
/// "Read for increment 4").
///
/// **The problem** (Phase 35, iPhone run 2): on cellular a FLAC original sounded at 2.48 s and
/// stalled 0.7 s later for 9.93 s: about 40 KB/s arrived against the song's 113 KB/s, and the
/// start rule (0.5 s arrived) doesn't look at how fast the rest comes.
///
/// **The rule**, on top of the start rule and the resume rule (`EnginePlanner.decide`), which
/// stay as they were:
/// - **The rate** is how fast audio arrives from where the clock stands, as a share of how fast
///   it plays (`EngineArrivalMeter`): song seconds arrived (enqueued plus the bytes after, as the
///   start rule counts them) per second, over the last `window` seconds of the wait, from the
///   first look at which they grew (so neither the first byte's wait nor the first lump of bytes
///   counts). It is unknown until `minimumSpan` seconds of growth have been seen.
/// - **The margin:** when the rate is known and below 1, the clock waits until the audio arrived
///   ahead of it would last `horizon` seconds of playing (or to the end of the song being fed,
///   when that comes sooner) without falling to the stall point, planned with `headroom` (90 %) of
///   the measured rate: `stallLow + (1 − headroom × rate) × min(horizon, seconds left)`. The
///   headroom is for a rate that drops a little after the start (the review of increment 4 saw a
///   loaded Mac's paced link stall at song 4.3 to 5.4 s of 5.6 s with the margin planned on the
///   whole rate). Whether the link is slower than the song at all is judged on the measured rate,
///   not the planned one: a rate of 1 or more is `fast` and asks for nothing, so no link that
///   keeps up waits longer than before.
/// - **The cap:** a start or a resume never waits more than `cap` seconds past the moment its own
///   rule (0.5 s, or 2 s for a resume) first held.
/// - **Unchanged:** a whole song arrived, an unknown rate (on a fast link the start rule holds
///   before `minimumSpan` of growth has passed) and a rate of 1 or more start as before.
///
/// The same rule holds for a start after a load, a scrub's start (a seek), a refill or recovery
/// that has to start the clock again, and the resume after a stall: each of them is a clock that
/// stands and waits for bytes.
extension EngineOptions {
    public struct StartMargin: Equatable, Sendable {
        /// Song seconds of playing the audio arrived at a start must last at the measured rate.
        public var horizon: Double
        /// Seconds a start or a resume may wait for its margin past its own rule.
        public var cap: Double
        /// The rate is taken over the last `window` seconds of the wait...
        public var window: Double
        /// ...once at least `minimumSpan` seconds of growth have been seen.
        public var minimumSpan: Double
        /// The share of the measured rate the margin is planned with (below 1: room for a rate
        /// that drops after the start). 0.9, the user's choice at increment 4's review.
        public var headroom: Double
        /// Song seconds the clock plays per wall-clock second: 1 (the renderer plays at rate 1).
        /// Only the scenario tests set another (their fake clock plays 5 song seconds a second,
        /// and their links are scaled the same way: `NetworkProfile.timeScale`). Every time above
        /// is in these seconds.
        public var clockSpeed: Double

        public init(
            horizon: Double = 10, cap: Double = 8, window: Double = 2, minimumSpan: Double = 0.5, headroom: Double = 0.9,
            clockSpeed: Double = 1
        ) {
            self.horizon = horizon
            self.cap = cap
            self.window = window
            self.minimumSpan = minimumSpan
            self.headroom = headroom
            self.clockSpeed = clockSpeed
        }

        /// The app's player (`OwnPlayerEngine`).
        public static let app = StartMargin()

        /// Every value in a range the rule can use: a value that isn't a number, is negative (or
        /// 0 where a division or a window needs more) becomes the default; one past its bound is
        /// cut to it. The span is at most the window; the headroom at most 1.
        var sanitized: StartMargin {
            let defaults = StartMargin()
            func value(_ value: Double, _ fallback: Double, positive: Bool, most: Double) -> Double {
                guard value.isFinite, value >= 0, !positive || value > 0 else { return fallback }
                return min(value, most)
            }
            var margin = self
            margin.horizon = value(horizon, defaults.horizon, positive: false, most: 600)
            margin.cap = value(cap, defaults.cap, positive: false, most: EngineOptions.longest)
            margin.window = value(window, defaults.window, positive: true, most: EngineOptions.longest)
            margin.minimumSpan = min(value(minimumSpan, defaults.minimumSpan, positive: true, most: EngineOptions.longest), margin.window)
            margin.headroom = value(headroom, defaults.headroom, positive: true, most: 1)
            margin.clockSpeed = value(clockSpeed, defaults.clockSpeed, positive: true, most: 100)
            return margin
        }
    }
}

/// How a start or a resume met the slow-link rule (`EngineOptions.StartMargin`), for the log.
public struct EngineMargin: Equatable, Sendable {
    public enum Reason: String, Equatable, Sendable {
        /// Every byte of the song being fed had arrived (or its last frame was enqueued).
        case arrived
        /// The rate wasn't known yet: the clock's own rule alone (a fast link, or the first lump).
        case unknown
        /// The audio arrived at least as fast as it plays: no margin.
        case fast
        /// Slower than it plays: the margin had arrived.
        case slow
        /// Slower than it plays, and the cap ended the wait before the margin had arrived.
        case capped
    }

    public let reason: Reason
    /// Song seconds arrived per second of playing, as measured (below 1: slower than the song
    /// plays; the margin was planned with `StartMargin.headroom` of it); nil when not measured.
    public let rate: Double?
    /// Song seconds arrived ahead of the clock at the start; nil when the whole song had.
    public let buffer: Double?
    /// The margin asked (song seconds, planned with the headroom); nil when none was (`arrived`,
    /// `unknown`, `fast`).
    public let needed: Double?
    /// Seconds waited past the clock's own rule (0 when the margin asked for no wait).
    public let waited: Double
    /// The song's own bytes per second (its reader's), filled in by the output for the log.
    public internal(set) var songBytesPerSecond: Double?

    init(reason: Reason, rate: Double?, buffer: Double?, needed: Double?, waited: Double, songBytesPerSecond: Double? = nil) {
        self.reason = reason
        self.rate = rate
        self.buffer = buffer
        self.needed = needed
        self.waited = waited
        self.songBytesPerSecond = songBytesPerSecond
    }

    /// The log's words and numbers: `margin <reason>: rate <r|?>, song <KB/s|?> KB/s, buffer
    /// <s|whole> s, margin <s|-> s, waited <s> s`.
    public var words: String {
        func number(_ value: Double?, _ format: String, _ none: String) -> String { value.map { String(format: format, $0) } ?? none }
        return "margin \(reason.rawValue): rate \(number(rate, "%.2f", "?")), song \(number(songBytesPerSecond.map { $0 / 1_000 }, "%.1f", "?")) KB/s, buffer \(number(buffer, "%.2f", "whole")) s, margin \(number(needed, "%.2f", "-")) s, waited \(String(format: "%.2f", waited)) s"
    }
}

/// The rate at which audio arrives while the clock stands (`EngineOptions.StartMargin`): song
/// seconds arrived from the clock, looked at on each decision, against the time of each look.
///
/// Why from the first growth: a delivery has no promised size or time (`NSURLSession.h`), a fast
/// link's first lump can hold seconds of audio (measured: up to 639 KB in one delivery on
/// loopback), and the wait for the first byte isn't the link's rate. So the count starts at the
/// first look whose arrived audio is more than the one before, with that look's amount: what came
/// in the first lump is left out with the time it took.
struct EngineArrivalMeter: Equatable, Sendable {
    struct Sample: Equatable, Sendable {
        let at: Double
        let arrived: Double
    }

    /// The wait it measures: the planner's generation. A stall after a start in the same
    /// generation is a new wait too: the planner lets the meter go whenever the clock starts or
    /// resumes (`EnginePlanner.decide`), and a stall only comes to a running clock.
    let generation: UInt64
    /// Before the first growth, the lowest look since the last fall (so a rise made of small
    /// steps still counts); after it, the looks of the last window (and
    /// the one just before it, so the span reaches the window).
    private(set) var samples: [Sample] = []
    private(set) var hasGrown = false
    /// When the clock's own rule (the start rule, or the resume rule) first held in this wait.
    var ruleHeldAt: Double?
    /// How the margin let the clock run, once it has in this wait: it holds until the clock runs
    /// (the stall rule may hold a start back a look or two, `EnginePlanner.wouldStall`), so that
    /// time isn't the margin's and a later look doesn't take the pass back.
    var passed: EngineMargin?

    /// A fall of more than this many song seconds in what has arrived (a source looked at anew,
    /// what follows a song that ended) starts the count again; a smaller one is the noise of
    /// counting seconds from bytes at a song's average rate while whole frames are enqueued.
    static let restartBelow = 0.5
    /// The least rise (song seconds) that counts as the first growth: less is that same noise
    /// (a FLAC frame of 4,096 samples is 0.09 s, and its bytes differ from the average by a part of
    /// that). A false first growth would put the wait for a request's first byte into the rate.
    static let growth = 0.1

    init(generation: UInt64) {
        self.generation = generation
    }

    /// One look: `arrived` song seconds at `time`. Not a number, infinite (the song has arrived)
    /// or a time before the last look: ignored.
    mutating func observe(_ arrived: Double, at time: Double, window: Double) {
        guard arrived.isFinite, time.isFinite else { return }
        let sample = Sample(at: time, arrived: arrived)
        guard let last = samples.last else {
            samples = [sample]
            return
        }
        guard time >= last.at else { return }
        if arrived < last.arrived - Self.restartBelow {
            samples = [sample]
            hasGrown = false
            return
        }
        guard hasGrown else {
            if arrived >= last.arrived + Self.growth {
                hasGrown = true
                samples = [sample]
            } else if arrived < last.arrived {
                samples = [sample]
            }
            return
        }
        samples.append(sample)
        while samples.count > 2, samples[1].at <= time - window { samples.removeFirst() }
    }

    /// Song seconds arrived per second over the samples kept; nil before `minimumSpan` seconds of
    /// growth. Never negative.
    func rate(minimumSpan: Double) -> Double? {
        guard hasGrown, let first = samples.first, let last = samples.last else { return nil }
        let span = last.at - first.at
        guard span >= minimumSpan, span > 0 else { return nil }
        return max(0, (last.arrived - first.arrived) / span)
    }
}
