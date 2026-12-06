import Foundation

/// When the proof asks the output to rebuild its renderer (`EngineOutput.recover()`) after the
/// audio server went away: a pure decision, so the rules are tested on the Mac; the proof player
/// tells it what happened and asks when it answers true.
///
/// - **One rebuild at a time:** a rebuild asked is claimed until its `recovered` comes (or the
///   output did nothing); nothing else is asked meanwhile.
/// - **While the media services are lost** (between `mediaServicesWereLost` and
///   `...WereReset`), a renderer made would fail again: the engine's `rendererNeedsRebuild`
///   only logs, and the reset does the one rebuild.
/// - **Without a lost notification**, the engine's `rendererNeedsRebuild` rebuilds once; another
///   one rebuilds only after a reset or a user's Play (like the watchdog's once-rule). A reset
///   that follows within `resetWindow` of that rebuild belongs to it: it only sets the session
///   up again. One later than that rebuilds.
/// - **A reset whose activation failed while playing** doesn't rebuild into an inactive session:
///   the proof pauses, and the next Play (once the session is active) rebuilds.
/// - The watchdog's stuck rebuilds when nothing is claimed and the services aren't lost (its own
///   once-rule is `EngineProofWatchdog`'s).
public struct EngineProofRebuild: Equatable, Sendable {
    /// How long after a rebuild of the engine's `rendererNeedsRebuild` a reset still belongs to it.
    public static let resetWindow = Duration.seconds(5)

    /// A rebuild was asked and its `recovered` hasn't come yet.
    public private(set) var isClaimed = false
    public private(set) var servicesLost = false
    /// The engine's `rendererNeedsRebuild` rebuilt since the last reset or user's Play.
    public private(set) var eventRebuilt = false
    /// A reset's rebuild waits for the next Play (its activation failed while playing).
    public private(set) var rebuildsAtPlay = false
    /// When the engine's `rendererNeedsRebuild` last rebuilt, for the reset that may follow.
    private var eventRebuiltAt: ContinuousClock.Instant?

    public init() {}

    /// `AVAudioSession.mediaServicesWereLostNotification`.
    public mutating func servicesWereLost() {
        servicesLost = true
    }

    /// `AVAudioSession.mediaServicesWereResetNotification`: true when the reset rebuilds (then
    /// claimed). It also lets the engine's next `rendererNeedsRebuild` rebuild again.
    public mutating func servicesWereReset(at now: ContinuousClock.Instant) -> Bool {
        servicesLost = false
        eventRebuilt = false
        let belongsToEvent = eventRebuiltAt.map { now - $0 < Self.resetWindow } ?? false
        eventRebuiltAt = nil
        guard !belongsToEvent else { return false }
        return claim()
    }

    /// The engine's `rendererNeedsRebuild`: true when the proof rebuilds now (then claimed).
    public mutating func rendererNeedsRebuild(at now: ContinuousClock.Instant) -> Bool {
        guard !servicesLost, !rebuildsAtPlay, !eventRebuilt, claim() else { return false }
        eventRebuilt = true
        eventRebuiltAt = now
        return true
    }

    /// The watchdog found the clock stuck: true when the proof rebuilds now (then claimed).
    public mutating func watchdogStuck() -> Bool {
        guard !servicesLost, !rebuildsAtPlay else { return false }
        return claim()
    }

    /// The reset's activation failed while playing: its claimed rebuild waits for the next Play.
    public mutating func activationFailedWhilePlaying(rebuilding: Bool) {
        guard rebuilding else { return }
        isClaimed = false
        rebuildsAtPlay = true
    }

    /// The user's Play (at the tap): the engine's `rendererNeedsRebuild` may rebuild once more.
    public mutating func userPlayed() {
        eventRebuilt = false
    }

    /// Audio played on the rebuilt renderer (its clock moved): the next `rendererNeedsRebuild` is
    /// a new loss and may rebuild once more (the app's engine; the proof waits for a Play).
    public mutating func audioPlayed() {
        eventRebuilt = false
    }

    /// After the Play's activation: true when the rebuild a failed activation put off goes now
    /// (then claimed).
    public mutating func playActivated() -> Bool {
        guard rebuildsAtPlay else { return false }
        rebuildsAtPlay = false
        return claim()
    }

    /// The output's `recovered`, or `recover()` answered that it did nothing: the claim ends.
    public mutating func rebuildEnded() {
        isClaimed = false
    }

    private mutating func claim() -> Bool {
        guard !isClaimed else { return false }
        isClaimed = true
        return true
    }
}
