import Foundation

/// The kind of network the proof runs on, as the screen and the log say it. For display only:
/// whether the proof may run goes by the app's rule for a metered network (see
/// `EngineProofGate.evaluate`), since a Personal Hotspot is Wi-Fi and Low Data Mode is any kind.
public enum EngineProofNetwork: String, Equatable, Sendable {
    case wifi, wired, cellular, other
    /// Named so it can't be taken for `Optional.none`; its word in the log is `none`.
    case noNetwork = "none"

    /// From what a path monitor's path says: whether it is satisfied and which interface types
    /// it uses. Cellular counts only when no Wi-Fi or wired interface is in use too.
    public static func kind(isSatisfied: Bool, usesWiFi: Bool, usesWired: Bool, usesCellular: Bool) -> EngineProofNetwork {
        guard isSatisfied else { return .noNetwork }
        if usesWiFi { return .wifi }
        if usesWired { return .wired }
        if usesCellular { return .cellular }
        return .other
    }

    public var text: String {
        switch self {
        case .wifi: "Wi-Fi"
        case .wired: "Wired"
        case .cellular: "Cellular"
        case .other: "Other"
        case .noNetwork: "No network"
        }
    }
}

/// Why the proof doesn't run, or doesn't take the next song: said plainly on the screen.
public enum EngineProofNotice: String, Equatable, Sendable {
    case noSong, noAccount, metered, offline, notFLAC, notDirect
    /// The next song of the queue isn't FLAC or its original isn't delivered directly: the
    /// current one plays alone.
    case nextNotFLAC, nextNotDirect, nextUnavailable
    /// The output's clock didn't move after a rebuild of its renderer (the watchdog gave up).
    case outputNotStarted

    /// The one word the log carries.
    public var word: String { rawValue }

    public var text: String {
        switch self {
        case .noSong: "Nothing is current in the player. Start a song in the app, then come back."
        case .noAccount: "No account is signed in."
        case .metered: "On a metered network (cellular, a Personal Hotspot or Low Data Mode). The proof runs only on Wi-Fi or a wired network."
        case .offline: "No network."
        case .notFLAC: "This song isn't FLAC. The proof plays only FLAC originals."
        case .notDirect: "The server doesn't deliver this song's original as it is, so the proof doesn't run."
        case .nextNotFLAC: "The next song in the queue isn't FLAC; the proof plays the first one alone."
        case .nextNotDirect: "The next song's original isn't delivered as it is; the proof plays the first one alone."
        case .nextUnavailable: "There is no next song in the queue, or it couldn't be prepared; the proof plays the first one alone."
        case .outputNotStarted: "The output didn't start after a rebuild of its renderer. Stop and start the proof again."
        }
    }
}

/// Whether the proof may run for a song, in the order the screen would say it.
public enum EngineProofGate {
    /// Nil when it may run. `container` is the song's own file type from the library (nil when
    /// the server didn't say: the engine finds out when it reads the header, see
    /// `notice(for:)`); `delivery` is nil until the source is known. `isMetered` is the app's
    /// rule (`PlaybackSystem`): the path is expensive or constrained.
    public static func evaluate(
        hasSong: Bool, hasAccount: Bool, container: String?, delivery: StreamDelivery?, network: EngineProofNetwork, isMetered: Bool
    ) -> EngineProofNotice? {
        guard hasSong else { return .noSong }
        guard hasAccount else { return .noAccount }
        if network == .noNetwork { return .offline }
        if isMetered || network == .cellular { return .metered }
        if let container, container.lowercased() != "flac" { return .notFLAC }
        if let delivery, delivery != .direct { return .notDirect }
        return nil
    }

    /// For the song that follows: FLAC by the library's word, and an original as it is.
    public static func evaluateNext(container: String?, delivery: StreamDelivery?) -> EngineProofNotice? {
        if let container, container.lowercased() != "flac" { return .nextNotFLAC }
        if let delivery, delivery != .direct { return .nextNotDirect }
        return nil
    }

    /// The notice for an engine failure that is about the song rather than a fault: the file
    /// isn't FLAC at all (whatever the library's container said).
    public static func notice(for failure: EngineFailure) -> EngineProofNotice? {
        if case .reader(.notFLAC) = failure { return .notFLAC }
        return nil
    }
}
