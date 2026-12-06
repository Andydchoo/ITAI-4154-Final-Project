import Foundation

/// The proof's watchdog for an output whose clock doesn't move (the iPhone's first timer test:
/// after an interruption and an automatic flush, Play started the clock and it never moved, with
/// no failure and no stall). A pure decision over the output's snapshots and times; the proof
/// player arms it, looks with every poll and does what it answers.
///
/// - **Armed** after each Play and each start of the engine's clock (any reason). A user's Play,
///   pick or scrub arms it afresh; the engine's own starts (a refill, a recovery) don't undo a
///   recovery already tried or a "gave up".
/// - **Stuck** when the output says it plays with audio enqueued (`secondsAhead > 0`) while the
///   proof wants to play, and the clock's song and sample haven't changed for `limit`. A stall
///   (the engine stopped the clock itself), a start that waits, a pause: none is stuck, and each
///   starts the count again.
/// - **Once per Play or start:** the first stuck answers `.stuck` (the proof logs it and calls
///   `EngineOutput.recover()`). Stuck again before the clock has moved answers
///   `.stuckAfterRecovery`, and the watchdog gives up until the next user's arm.
/// - **The clock moved** (another sample under the same conditions): disarmed, and a recovery
///   tried before counts as done.
public struct EngineProofWatchdog: Equatable, Sendable {
    public enum Verdict: Equatable, Sendable {
        /// Not armed (never, the clock moved since, or it gave up).
        case idle
        /// Armed, nothing decided yet.
        case watching
        /// The clock moved: disarmed.
        case moving
        /// Recover now.
        case stuck
        /// Still stuck after the recovery: given up.
        case stuckAfterRecovery
    }

    /// How long the clock may stand while it should run, by default.
    public static let limit = Duration.seconds(1)
    /// This watchdog's (the app's engine takes it from its options; tests shorten it).
    public let stuckAfter: Duration

    public private(set) var isArmed = false
    /// A recovery was asked since the clock last moved (the next stuck gives up).
    public private(set) var hasRecovered = false
    public private(set) var hasGivenUp = false
    private var seen: Seen?

    private struct Seen: Equatable, Sendable {
        let song: Int?
        let sample: Int64
        let since: ContinuousClock.Instant
    }

    public init(limit: Duration = Self.limit) {
        stuckAfter = limit
    }

    /// After a Play or a start. `byUser` (a Play, a pick, a scrub) starts over: one more
    /// recovery may be tried. The engine's own starts arm it only while it hasn't given up.
    public mutating func arm(byUser: Bool) {
        if byUser {
            hasRecovered = false
            hasGivenUp = false
        }
        guard !hasGivenUp else { return }
        isArmed = true
        seen = nil
    }

    public mutating func disarm() {
        isArmed = false
        seen = nil
    }

    /// One look at the output at `now`.
    public mutating func look(_ snapshot: EngineOutput.Snapshot, wantsToPlay: Bool, at now: ContinuousClock.Instant) -> Verdict {
        guard isArmed else { return .idle }
        guard wantsToPlay, snapshot.state == .playing, snapshot.secondsAhead > 0, let sample = snapshot.sample else {
            seen = nil
            return .watching
        }
        guard let seen else {
            self.seen = Seen(song: snapshot.song, sample: sample, since: now)
            return .watching
        }
        if seen.song != snapshot.song || seen.sample != sample {
            disarm()
            hasRecovered = false
            return .moving
        }
        guard now - seen.since >= stuckAfter else { return .watching }
        disarm()
        if hasRecovered {
            hasGivenUp = true
            return .stuckAfterRecovery
        }
        hasRecovered = true
        return .stuck
    }
}
