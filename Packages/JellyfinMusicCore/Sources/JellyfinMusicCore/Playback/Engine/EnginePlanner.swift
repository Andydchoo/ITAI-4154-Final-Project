import Foundation

/// The engine's behaviour choices, in one place. The defaults are the owner's (Phase 33); they
/// may change once the iPhone has been measured.
///
/// Part of the playback engine proof (Phase 33). Values no clock can use (negative, not a
/// number, infinite, more than a minute; an `arrivalPoll` under 5 ms or over 1 s; a resume or a
/// ceiling of 0; a stall point at or past the ceiling) are replaced or clamped by `sanitized`
/// when the output is made, never trapped on.
public struct EngineOptions: Equatable, Sendable {
    /// Silences the output: set on the renderer before anything else. Tests always mute.
    public var muted: Bool
    /// Seconds of audio that have to have arrived from the start position (enqueued, plus the
    /// bytes after it) before the clock starts after a load or a seek, unless the whole song
    /// has. 0.5 s by default.
    public var startThreshold: Double
    /// The clock is stopped when it gets this close (seconds) to the end of the enqueued audio
    /// while the feed waits for bytes or for the next song. 0.25 s by default.
    public var stallLow: Double
    /// After a stall the clock runs again once this many seconds have arrived past the enqueued
    /// end (counted in bytes), or the song is complete. 2 s by default.
    public var stallResume: Double
    /// The most audio (seconds) enqueued ahead of the clock. 2 s by default; the renderer itself
    /// holds only about 1 s.
    public var maximumAhead: Double
    /// How often arrivals are looked at while a start, a stall or a read after a network error
    /// waits for bytes.
    public var arrivalPoll: Duration
    /// When the song given to follow is opened (its header fetched). `.atStart` by default (the
    /// proof's rule); the app's player uses `.whenSafe`.
    public var nextOpen: NextOpen
    /// The slow-link start (Phase 36, decision 5): a start or a resume on a link slower than the
    /// song waits for a margin set from the measured rate (`StartMargin`). Nil by default (the
    /// proof's rule, and the output tests' fake sources, whose arrivals the tests make); the app's
    /// player uses `StartMargin.app`.
    public var startMargin: StartMargin?

    /// When the next song's open may compete with the current song's fill.
    public enum NextOpen: Equatable, Sendable {
        /// As soon as the current song has started.
        case atStart
        /// Once the current song has started and either its file has arrived whole or `ahead`
        /// seconds of it have arrived past where the feed reads, or at most `nearEnd` seconds
        /// of it are left to play (so the join stays gapless on a link that never gets ahead).
        case whenSafe(ahead: Double, nearEnd: Double)

        /// The app's player (Phase 34, iPhone run 2: the next song's open, begun the moment a
        /// song started on a link giving 6 KB/s, took the bytes the current song stalled for).
        /// 30 s ahead: twice the fetcher's idle timeout (15 s), so even an open that stalls
        /// the current fill until it times out can't empty the current song. 30 s before the
        /// end: on the tailnet a first byte took up to 14 s, so the header and the first frames
        /// of the next song still arrive before the join.
        public static let safe = NextOpen.whenSafe(ahead: 30, nearEnd: 30)
    }

    public init(
        muted: Bool = false, startThreshold: Double = 0.5, stallLow: Double = 0.25, stallResume: Double = 2,
        maximumAhead: Double = 2, arrivalPoll: Duration = .milliseconds(25), nextOpen: NextOpen = .atStart,
        startMargin: StartMargin? = nil
    ) {
        self.muted = muted
        self.startThreshold = startThreshold
        self.stallLow = stallLow
        self.stallResume = stallResume
        self.maximumAhead = maximumAhead
        self.arrivalPoll = arrivalPoll
        self.nextOpen = nextOpen
        self.startMargin = startMargin
    }

    /// The options with every value in a range the clock can use: a negative or non-number
    /// value becomes the default, a larger one than `longest` is cut to it. A resume and a
    /// ceiling must be more than 0 (a resume at 0 would end every stall at once). The stall
    /// point must be under the ceiling, or a full feed would stall: one at or past it becomes
    /// the default, or half the ceiling when that is smaller.
    var sanitized: EngineOptions {
        let defaults = EngineOptions()
        func seconds(_ value: Double, _ fallback: Double, positive: Bool = false) -> Double {
            guard value.isFinite, value >= 0, !positive || value > 0 else { return fallback }
            return min(value, Self.longest)
        }
        var options = self
        options.startThreshold = seconds(startThreshold, defaults.startThreshold)
        options.stallResume = seconds(stallResume, defaults.stallResume, positive: true)
        options.maximumAhead = seconds(maximumAhead, defaults.maximumAhead, positive: true)
        options.stallLow = seconds(stallLow, defaults.stallLow)
        if options.stallLow >= options.maximumAhead {
            options.stallLow = min(defaults.stallLow, options.maximumAhead / 2)
        }
        options.arrivalPoll = min(max(arrivalPoll, .milliseconds(5)), .seconds(1))
        if case .whenSafe(let ahead, let nearEnd) = nextOpen {
            // Not cut to `longest`: these are seconds of a song, not of the clock's margins.
            func positive(_ value: Double, _ fallback: Double) -> Double { value.isFinite && value >= 0 ? value : fallback }
            options.nextOpen = .whenSafe(ahead: positive(ahead, 30), nearEnd: positive(nearEnd, 30))
        }
        options.startMargin = startMargin?.sanitized
        return options
    }

    /// The most any of the seconds above may be.
    static let longest: Double = 60
}

/// What the output is doing, for the proof screen.
public enum EngineState: Equatable, Sendable {
    /// Nothing loaded (or stopped).
    case idle
    /// Wants to play and waits for data: a song opening, a start or seek before the start rule
    /// holds, or a stall.
    case waiting
    case playing
    case paused
    /// The last song's audio has played.
    case ended
    case failed(EngineFailure)
}

/// The output's decisions as plain values: when to enqueue, when the clock starts, stalls,
/// resumes and ends, where an automatic flush puts the feed, how two songs join. The output
/// actor tells it what happened and does what it answers; the tests drive it with made-up
/// clocks and arrivals.
///
/// All times are `EngineTime` ticks on the output's one timeline; songs are named by the output's
/// own ids. A `generation` changes with every load, seek, refill, recovery, lost renderer, stop and failure: the output
/// stamps each read with it and drops a read that comes back in a later one.
///
/// The engine keeps its own account of where the enqueued audio ends (`enqueuedEnd`): the
/// synchronizer's clock runs on past it with no error (seen on the Mac).
struct EnginePlanner: Sendable {
    /// What the feed knows when a decision is asked for.
    struct Feed: Equatable, Sendable {
        /// Seconds of audio arrived past the enqueued end (the next frame to enqueue), counted
        /// in bytes.
        var arrivedAhead: Double
        /// Every byte of the song being fed has arrived.
        var songArrived: Bool
        /// The feed waits: for the next frame's bytes, after a network error, or for the next
        /// song to open.
        var waitingForBytes: Bool
        /// Every frame of the last song is enqueued and no song follows.
        var reachedEnd: Bool
        /// Seconds on a monotonic wall clock (the output's `ContinuousClock`, from any origin),
        /// for the slow-link rule's rate and cap (`EngineOptions.StartMargin`); nil: the rule
        /// isn't applied (as before Phase 36).
        var wallTime: Double?

        init(arrivedAhead: Double = 0, songArrived: Bool = false, waitingForBytes: Bool = false, reachedEnd: Bool = false, wallTime: Double? = nil) {
            self.arrivedAhead = arrivedAhead
            self.songArrived = songArrived
            self.waitingForBytes = waitingForBytes
            self.reachedEnd = reachedEnd
            self.wallTime = wallTime
        }
    }

    enum StopReason: Equatable, Sendable {
        case pause, stall, end, failure
    }

    /// What the output does with the clock.
    enum Action: Equatable, Sendable {
        case none
        /// Set the clock to this tick and run it.
        case start(at: Int64)
        /// Run the clock from where it stands.
        case resume
        case stop(StopReason)
    }

    /// Where the feed starts again after an automatic flush.
    struct Refill: Equatable, Sendable {
        let song: Int
        let sample: Int64
        let tick: Int64
    }

    let options: EngineOptions
    private(set) var timeline = EngineTimeline()
    private(set) var generation: UInt64 = 0
    private(set) var isIdle = true
    private(set) var wantsToPlay = false
    /// A song is opening: its start position isn't known yet.
    private(set) var isOpening = false
    /// The tick the clock starts at once the start rule holds.
    private(set) var pendingStart: Int64?
    /// The clock was told to run (and wasn't stopped since).
    private(set) var isRunning = false
    private(set) var isStalled = false
    private(set) var hasEnded = false
    private(set) var failure: EngineFailure?
    /// The tick after the last enqueued sample.
    private(set) var enqueuedEnd: Int64 = 0
    /// After an automatic flush while the clock runs: the stall check waits until the refill's
    /// first buffer is in, or the clock reaches this tick (the refill point plus `stallLow`),
    /// so that a refill from cached bytes doesn't stop the clock and report a stall.
    private(set) var refillHold: Int64?
    /// The renderer was lost with the audio server (`rendererLost()`): the clock stands and
    /// nothing is fed or started until `recover(now:)` (a new renderer). Not a failure: the
    /// wish to play is kept, and a start that waited still waits.
    private(set) var awaitsRenderer = false
    /// The arrivals of the start or the stall that waits (the slow-link rule); nil while the
    /// clock runs, and before the first look of a wait.
    private(set) var meter: EngineArrivalMeter?
    /// How the last start or resume met the slow-link rule; nil without the rule (or the wall
    /// time), and after a reset.
    private(set) var lastMargin: EngineMargin?

    init(options: EngineOptions = EngineOptions()) {
        self.options = options.sanitized
    }

    var state: EngineState {
        if let failure { return .failed(failure) }
        if isIdle { return .idle }
        if hasEnded { return .ended }
        if !wantsToPlay { return .paused }
        if isOpening || pendingStart != nil || isStalled || awaitsRenderer { return .waiting }
        return .playing
    }

    /// Feeding and deciding make sense: a song is placed and nothing has failed.
    var isActive: Bool { !isIdle && failure == nil && !isOpening }

    private var maximumAheadTicks: Int64 { EngineTime.ticks(seconds: options.maximumAhead) }
    private var stallLowTicks: Int64 { EngineTime.ticks(seconds: options.stallLow) }

    // MARK: - Requests

    /// A new song: everything before goes and the clock stands; `begin` follows once it is open.
    mutating func load(playing: Bool) {
        reset(idle: false)
        wantsToPlay = playing
        isOpening = true
    }

    /// A start or a seek: `sample` of `song` is at `tick`, nothing is enqueued, and the clock
    /// starts there by the start rule. The timeline holds only this song from here.
    mutating func begin(song: Int, sampleRate: Int, ticksPerSample: Int64, totalSamples: Int64, sample: Int64, at tick: Int64) {
        let playing = wantsToPlay
        reset(idle: false)
        wantsToPlay = playing
        pendingStart = tick
        enqueuedEnd = tick
        timeline.place(song: song, sampleRate: sampleRate, ticksPerSample: ticksPerSample, totalSamples: totalSamples, sample: sample, at: tick)
    }

    /// The next song follows on the same timeline, without a flush: its sample 0 is at the tick
    /// after the last enqueued sample. Returns that tick.
    @discardableResult
    mutating func join(song: Int, sampleRate: Int, ticksPerSample: Int64, totalSamples: Int64) -> Int64 {
        timeline.close(at: enqueuedEnd)
        timeline.place(song: song, sampleRate: sampleRate, ticksPerSample: ticksPerSample, totalSamples: totalSamples, sample: 0, at: enqueuedEnd)
        return enqueuedEnd
    }

    /// The renderer dropped what was enqueued from `tick` on (a joined song swapped for another,
    /// `EngineOutput.replaceNext`): the feed goes on from there. `tick` is a song's start.
    mutating func cutEnqueued(at tick: Int64) {
        guard tick < enqueuedEnd else { return }
        timeline.removeSongs(from: tick)
        generation &+= 1
        enqueuedEnd = tick
    }

    /// The feed enqueued the last song's last sample.
    mutating func feedEnded() {
        timeline.close(at: enqueuedEnd)
    }

    mutating func stop() {
        reset(idle: true)
    }

    /// Ends playback with `failure`; the clock stops.
    mutating func fail(_ failure: EngineFailure) -> Action {
        guard self.failure == nil, !isIdle else { return .none }
        self.failure = failure
        generation &+= 1
        isOpening = false
        pendingStart = nil
        isRunning = false
        isStalled = false
        refillHold = nil
        return .stop(.failure)
    }

    /// A resume from a pause isn't held by the stall rule as a start is (`decide`): at worst a
    /// real stall follows in the same pump. Returning `.none` here would leave the clock neither
    /// running nor stalled, and nothing would start it again.
    mutating func play() -> Action {
        guard !isIdle, failure == nil, !hasEnded else { return .none }
        wantsToPlay = true
        guard !isOpening, !awaitsRenderer, pendingStart == nil, !isStalled, !isRunning else { return .none }
        isRunning = true
        return .resume
    }

    /// Stops the clock where it is; a start or a stall that waits keeps waiting for `play()`.
    mutating func pause() -> Action {
        wantsToPlay = false
        guard isRunning else { return .none }
        isRunning = false
        return .stop(.pause)
    }

    private mutating func reset(idle: Bool) {
        generation &+= 1
        isIdle = idle
        wantsToPlay = false
        isOpening = false
        pendingStart = nil
        isRunning = false
        isStalled = false
        hasEnded = false
        failure = nil
        enqueuedEnd = 0
        refillHold = nil
        awaitsRenderer = false
        meter = nil
        lastMargin = nil
        timeline.removeAll()
    }

    /// The renderer was lost with the audio server (the output saw `AVErrorMediaServicesWereReset`):
    /// the clock stops where it is, as a stop that isn't a failure, and waits for `recover(now:)`.
    /// The wish to play, a start that waits and a stall are kept (the recovery makes each a start
    /// at the clock). False when nothing plays (stopped, opening, failed, ended) or it waits already.
    mutating func rendererLost() -> Bool {
        guard isActive, !hasEnded, !awaitsRenderer else { return false }
        awaitsRenderer = true
        generation &+= 1
        isRunning = false
        refillHold = nil
        return true
    }

    // MARK: - The feed

    /// Whether a buffer of up to `ticks` may be enqueued: never more than `maximumAhead` ahead of
    /// the clock (of the start position while a start waits). With nothing ahead it always may,
    /// so a ceiling smaller than one block can't stop the feed.
    func mayEnqueue(ticks: Int64, now: Int64) -> Bool {
        guard isActive, !hasEnded, !awaitsRenderer else { return false }
        let ahead = enqueuedEnd - (pendingStart ?? now)
        return ahead <= 0 || ahead + ticks <= maximumAheadTicks
    }

    /// The clock tick from which a buffer of `ticks` may be enqueued again; nil while the clock
    /// stands (then only a start or a resume changes it).
    func enqueueDeadline(ticks: Int64) -> Int64? {
        guard isRunning else { return nil }
        return enqueuedEnd + ticks - maximumAheadTicks
    }

    /// The feed enqueued audio up to `end`, right after what was enqueued before. False when
    /// that can't be (a failure, or an end not after the last): the output treats it as its own
    /// inconsistency.
    mutating func enqueued(until end: Int64) -> Bool {
        guard failure == nil, end > enqueuedEnd else { return false }
        enqueuedEnd = end
        // A refill's hold ends once more than the stall point is enqueued past it (`hold` is the
        // refill's tick plus `stallLow`), not at its first buffer: that one can be the landing
        // frame's tail, and the next frame's read of cached bytes would then stall the clock at
        // once (the review of Phase 34's increment 1).
        if let hold = refillHold, end > hold { refillHold = nil }
        return true
    }

    /// What the clock should do now.
    /// - The start rule: audio at the start position is enqueued, and either `startThreshold`
    ///   seconds have arrived from there (enqueued plus bytes) or the whole song has. A start
    ///   with nothing to play (a seek past the end of a song without a total, no song after it)
    ///   is the end.
    /// - A stall: the clock is at most `stallLow` before the enqueued end and the feed waits; not
    ///   while a refill after an automatic flush has at most `stallLow` enqueued past it and the
    ///   clock hasn't reached that point yet (`refillHold`).
    /// - The resume: `stallResume` seconds have arrived past the enqueued end (counted in bytes),
    ///   or the song is complete.
    /// - The slow-link rule (`EngineOptions.StartMargin`), on top of the start rule and the resume
    ///   rule: once the rate is known and below 1, the clock waits for the margin, or for the cap.
    /// - The end: every frame of the last song is enqueued and the clock has reached their end.
    /// - Neither a start nor a resume while the stall rule would stop the clock again at once
    ///   (the feed waits and at most `stallLow` is enqueued past where the clock would run):
    ///   the read that is under way, of bytes arrived already, finishes first. Seen in the tests
    ///   under load (Phase 34): a seek's start with one partial frame enqueued, then a stall in
    ///   the same millisecond while the next frame's cached bytes were being read.
    mutating func decide(now: Int64, feed: Feed) -> Action {
        guard isActive, !hasEnded, wantsToPlay, !awaitsRenderer else { return .none }
        let complete = feed.songArrived || feed.reachedEnd
        if let start = pendingStart {
            if feed.reachedEnd, enqueuedEnd <= start {
                pendingStart = nil
                hasEnded = true
                return .stop(.end)
            }
            observeArrivals(from: start, feed: feed)
            guard enqueuedEnd > start else { return .none }
            guard complete || EngineTime.seconds(enqueuedEnd - start) + feed.arrivedAhead >= options.startThreshold else { return .none }
            guard case .pass(let margin) = checkMargin(from: start, complete: complete, feed: feed) else { return .none }
            guard !wouldStall(from: start, feed: feed) else { return .none }
            pendingStart = nil
            isRunning = true
            meter = nil
            lastMargin = margin
            return .start(at: start)
        }
        if isStalled {
            observeArrivals(from: now, feed: feed)
            guard complete || feed.arrivedAhead >= options.stallResume else { return .none }
            guard case .pass(let margin) = checkMargin(from: now, complete: complete, feed: feed) else { return .none }
            guard !wouldStall(from: now, feed: feed) else { return .none }
            isStalled = false
            isRunning = true
            meter = nil
            lastMargin = margin
            return .resume
        }
        guard isRunning else { return .none }
        if feed.reachedEnd {
            guard now >= enqueuedEnd else { return .none }
            isRunning = false
            hasEnded = true
            return .stop(.end)
        }
        if let hold = refillHold {
            guard now >= hold else { return .none }
            refillHold = nil
        }
        if wouldStall(from: now, feed: feed) {
            isRunning = false
            isStalled = true
            return .stop(.stall)
        }
        return .none
    }

    // MARK: - The slow-link rule (`EngineOptions.StartMargin`)

    private enum MarginCheck {
        /// The clock may start or resume; how the rule was met (nil: the rule isn't applied).
        case pass(EngineMargin?)
        case wait
    }

    /// Song seconds arrived from `tick` on: enqueued past it, plus the bytes after (the start
    /// rule's count). Infinite once the song being fed has arrived.
    private func arrived(from tick: Int64, feed: Feed) -> Double {
        EngineTime.seconds(enqueuedEnd - tick) + feed.arrivedAhead
    }

    /// One look at the arrivals of the wait under way, on the rule's clock (the wall time at its
    /// `clockSpeed`). A new wait counts anew: a stall's, because the meter is let go when the clock
    /// starts or resumes; one in another generation, because what the meter saw may no longer be
    /// what is counted from the clock.
    ///
    /// The generation also changes where the position doesn't: a song joined ahead and replaced
    /// (`cutEnqueued`), a refill after an automatic flush of a clock that stood, a recovery, a lost
    /// renderer. The count starts again there too, so a start or a resume right after one goes by
    /// the start or resume rule alone (`unknown`) until half a second of growth has been seen:
    /// today's rule, kept on purpose (the review of increment 4) rather than carrying a rate
    /// across a flush whose enqueued audio was dropped.
    private mutating func observeArrivals(from tick: Int64, feed: Feed) {
        guard let margin = options.startMargin, let wall = feed.wallTime else { return }
        if meter?.generation != generation {
            meter = EngineArrivalMeter(generation: generation)
        }
        let have = arrived(from: tick, feed: feed)
        meter?.observe(have, at: wall * margin.clockSpeed, window: margin.window)
    }

    /// Asked once the start rule (or the resume rule) holds: whether the margin lets the clock
    /// run from `tick` now.
    private mutating func checkMargin(from tick: Int64, complete: Bool, feed: Feed) -> MarginCheck {
        guard let margin = options.startMargin, let wall = feed.wallTime, var meter else { return .pass(nil) }
        if let passed = meter.passed { return .pass(passed) }
        let time = wall * margin.clockSpeed
        let held = meter.ruleHeldAt ?? time
        meter.ruleHeldAt = held
        let waited = max(0, time - held)
        let rate = meter.rate(minimumSpan: margin.minimumSpan)
        let have = arrived(from: tick, feed: feed)
        let report: EngineMargin?
        if complete || !have.isFinite {
            report = EngineMargin(reason: .arrived, rate: rate, buffer: nil, needed: nil, waited: waited)
        } else if let rate {
            if rate >= 1 {
                report = EngineMargin(reason: .fast, rate: rate, buffer: have, needed: nil, waited: waited)
            } else {
                // Slower than the song by the measured rate; the margin planned with the headroom.
                let planned = margin.headroom * rate
                let needed = options.stallLow + (1 - planned) * min(margin.horizon, secondsLeft(from: tick) ?? margin.horizon)
                if have >= needed {
                    report = EngineMargin(reason: .slow, rate: rate, buffer: have, needed: needed, waited: waited)
                } else if waited >= margin.cap {
                    report = EngineMargin(reason: .capped, rate: rate, buffer: have, needed: needed, waited: waited)
                } else {
                    report = nil
                }
            }
        } else {
            report = EngineMargin(reason: .unknown, rate: nil, buffer: have, needed: nil, waited: waited)
        }
        meter.passed = report
        self.meter = meter
        return report.map { .pass($0) } ?? .wait
    }

    /// Song seconds from `tick` to the end of the song being fed (the last placed); nil while its
    /// total isn't known.
    private func secondsLeft(from tick: Int64) -> Double? {
        guard let last = timeline.segments.last, last.totalSamples > 0 else { return nil }
        return max(0, EngineTime.seconds(last.tick(of: last.totalSamples) - tick))
    }

    /// The stall rule: the feed waits and the clock at `tick` is at most `stallLow` before the
    /// end of the enqueued audio.
    private func wouldStall(from tick: Int64, feed: Feed) -> Bool {
        feed.waitingForBytes && enqueuedEnd - tick <= stallLowTicks
    }

    /// The clock tick at which `decide` may answer differently with the same feed: the stall
    /// point, the end, or the next song's start (to report it). Nil when only an arrival can.
    func nextCheck(now: Int64, feed: Feed) -> Int64? {
        guard isRunning, wantsToPlay, failure == nil else { return nil }
        var checks: [Int64] = []
        if feed.reachedEnd {
            checks.append(enqueuedEnd)
        } else if let hold = refillHold {
            checks.append(hold)
        } else if feed.waitingForBytes {
            checks.append(enqueuedEnd - stallLowTicks)
        }
        if let join = timeline.segments.dropFirst().first(where: { $0.start > now }) {
            checks.append(join.start)
        }
        return checks.min()
    }

    /// The renderer flushed by itself (a new route, for example), from `flushTick` on when the
    /// notification says it. The output then flushes it all and enqueues again from the clock
    /// (from the start position while a start waits): the audio the clock hasn't played yet.
    /// A clock that stands (paused or stalled) starts again there by the start rule; one that
    /// runs goes on, with the stall check held off until the refill's first buffer is in
    /// (`refillHold`). Nil when nothing enqueued was lost (a flush time at or past the enqueued
    /// end) or nothing plays.
    mutating func automaticFlush(at flushTick: Int64?, now: Int64) -> Refill? {
        guard isActive, !hasEnded else { return nil }
        if let flushTick, flushTick >= enqueuedEnd { return nil }
        let first = timeline.segments.first?.start ?? enqueuedEnd
        let tick = min(max(pendingStart ?? now, first), enqueuedEnd)
        guard var segment = timeline.segment(at: tick) else { return nil }
        var sample = max(0, segment.sample(atOrAfter: tick))
        if segment.totalSamples > 0, sample >= segment.totalSamples,
           let following = timeline.segments.first(where: { $0.start > segment.start }) {
            segment = following
            sample = 0
        }
        let resume = segment.tick(of: sample)
        timeline.cut(at: resume)
        generation &+= 1
        enqueuedEnd = resume
        if isRunning {
            refillHold = resume + stallLowTicks
        } else {
            pendingStart = resume
            isStalled = false
        }
        return Refill(song: segment.song, sample: sample, tick: resume)
    }

    /// The output replaced its renderer (`EngineOutput.recover`): the feed starts again from the
    /// clock (from the start position while a start waits), as after an automatic flush. Unlike
    /// one, the clock doesn't run on: the new renderer's clock stands, so the start rule starts
    /// it there, whether the old clock ran, stalled, was paused (a pause stays a pause) or waited
    /// for a new renderer (`rendererLost()`). Nil when nothing plays (stopped, opening, failed,
    /// ended).
    mutating func recover(now: Int64) -> Refill? {
        guard let refill = automaticFlush(at: nil, now: now) else { return nil }
        pendingStart = refill.tick
        isRunning = false
        isStalled = false
        refillHold = nil
        awaitsRenderer = false
        return refill
    }

    /// The clock is at `now`: the songs whose audio has played are forgotten. Returns their ids.
    mutating func clockPassed(_ now: Int64) -> [Int] {
        timeline.dropPlayed(before: now)
    }
}
