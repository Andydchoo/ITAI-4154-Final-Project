import Foundation

/// Why a song couldn't be played.
public enum PlaybackFailure: Error, Equatable, Sendable {
    /// No connection or the transfer broke off.
    case network
    /// The file opened but isn't audio the player can decode.
    case unsupportedFormat
    /// The server answered with an error (e.g. the song is gone).
    case server
    /// The account must sign in again.
    case sessionExpired
    /// No signed-in account or no verified server address.
    case noServer
    case other

    public static func classify(_ error: any Error) -> PlaybackFailure {
        if let failure = error as? PlaybackFailure { return failure }
        if let connection = error as? ConnectionError {
            switch connection {
            case .sessionExpired, .invalidCredentials: return .sessionExpired
            // Unavailable secure storage is retried like a server error, as it always was.
            case .serverError, .accessDenied, .notJellyfin, .invalidResponse, .storageFailure: return .server
            case .cancelled, .notCurrentAccount, .unknownServer: return .other
            default: return connection.isConnectivityFailure ? .network : .noServer
            }
        }
        // AVFoundation wraps the cause; look through the underlying-error chain.
        var current: NSError? = error as NSError
        var depth = 0
        while let ns = current, depth < 8 {
            switch ns.domain {
            case NSURLErrorDomain:
                return ns.code == NSURLErrorUserAuthenticationRequired ? .sessionExpired : .network
            case "AVFoundationErrorDomain":
                // -11828 cannot open, -11829 can't decode/parse, -11849 incompatible, -11838 unsupported.
                if [-11828, -11829, -11849, -11838].contains(ns.code) { return .unsupportedFormat }
            case "CoreMediaErrorDomain":
                // -12938 HTTP 404, -12939 other HTTP errors, -12660 HTTP 403.
                if [-12938, -12939, -12660].contains(ns.code) { return .server }
            case NSOSStatusErrorDomain:
                // Core Audio's file parser, which AVFoundation uses with precise timing:
                // 'dta?' unsupported data format (measured: -11800 wrapping it, macOS 27), 'typ?'
                // unsupported file type.
                if [1_685_348_671, 1_954_115_647].contains(ns.code) { return .unsupportedFormat }
            default:
                break
            }
            current = ns.userInfo[NSUnderlyingErrorKey] as? NSError
            depth += 1
        }
        return .other
    }
}

/// What to do after a failure. Pure, so every transition is unit-tested.
///
/// Rules (product requirement: never skip an unavailable song to keep music going):
/// - A direct file that isn't decodable is tried once more as a transcode, at once.
/// - Network, server and unknown failures are retried with backoff from the last position.
///   The retry asks for the delivery the current network's quality calls for: a transcode
///   that was only chosen for cellular quality becomes the original file on Wi-Fi (retrying as a
///   transcode cost 20 s per attempt on the iPhone). A transcode
///   forced because the original can't be decoded stays forced (the coordinator keeps it).
///   From the second retry the server's addresses are verified again (`ServerId` check), so
///   playback can move to another verified alias (e.g. LAN → Tailscale).
/// - An expired session, no server, or running out of attempts stops: playback pauses on
///   the same song with an error, and the queue stays as it is.
public struct RecoveryPolicy: Equatable, Sendable {
    public var delays: [Duration]
    /// A stall longer than this while the user wants playback counts as a network failure.
    public var stallTimeout: Duration

    public init(delays: [Duration] = [.seconds(1), .seconds(2), .seconds(4), .seconds(8), .seconds(16)],
                stallTimeout: Duration = .seconds(20)) {
        self.delays = delays
        self.stallTimeout = stallTimeout
    }

    public var maxAttempts: Int { delays.count }

    public enum Decision: Equatable, Sendable {
        /// Retry attempt `attempt` (1-based) after `delay`.
        case retry(attempt: Int, after: Duration, reverify: Bool, forceTranscode: Bool)
        case giveUp(PlaybackFailure)
    }

    /// - Parameters:
    ///   - attempt: retries already made for this song since it last played.
    ///   - wasDirect: whether the failed source was the original file.
    ///   - transcodeTried: whether a transcode already failed with a format error.
    public func decide(_ failure: PlaybackFailure, attempt: Int, wasDirect: Bool, transcodeTried: Bool) -> Decision {
        switch failure {
        case .sessionExpired, .noServer:
            return .giveUp(failure)
        case .unsupportedFormat:
            guard wasDirect, !transcodeTried else { return .giveUp(.unsupportedFormat) }
            return .retry(attempt: attempt + 1, after: .zero, reverify: false, forceTranscode: true)
        case .network, .server, .other:
            guard attempt < maxAttempts else { return .giveUp(failure) }
            return .retry(attempt: attempt + 1, after: delays[attempt], reverify: attempt >= 1, forceTranscode: false)
        }
    }
}

/// The lowest quality as a last resort for a slow connection (Phase 36, decision 6; the user's
/// answers "After two tries" and "This song only"). Pure, so every condition is unit-tested.
///
/// From the third try on (the first open is try 1, retry attempt 1 try 2, retry attempt 2 try 3,
/// the first retry whose addresses are verified again), a song whose tries failed because of the
/// connection is asked for as the server's conversion at `quality`. "The connection" means all of:
/// - every failed try since the song last played was `PlaybackFailure.network` (a timeout, 0 bytes,
///   a stall), none of them from a download (`.local`);
/// - the server's address check of this try answered (server up, session valid);
/// - the phone isn't offline (offline waits for the network, no tries spent);
/// - the song isn't already asked for at `quality`.
public enum ConnectionFallback {
    public static let quality = AudioQuality.aac128
    /// The first try that may fall back.
    public static let fromTry = 3

    /// What the coordinator knows of the current song's failed tries since it last played.
    public struct Streak: Equatable, Sendable {
        /// Every failure was `.network`.
        public var onlyNetwork = true
        /// A failure came from a downloaded file.
        public var fromDownload = false

        public init(onlyNetwork: Bool = true, fromDownload: Bool = false) {
            self.onlyNetwork = onlyNetwork
            self.fromDownload = fromDownload
        }

        public mutating func note(_ failure: PlaybackFailure, fromDownload download: Bool) {
            if failure != .network { onlyNetwork = false }
            if download { fromDownload = true }
        }
    }

    /// Whether retry attempt `attempt` (1-based, as `RecoveryPolicy.Decision.retry`) is asked for at
    /// `quality`. `asked` is the quality the song is asked for without the fallback.
    public static func applies(
        attempt: Int, streak: Streak, addressAnswered: Bool, networkAvailable: Bool, asked: AudioQuality
    ) -> Bool {
        attempt + 1 >= fromTry && streak.onlyNetwork && !streak.fromDownload && addressAnswered && networkAvailable
            && asked != quality
    }
}
