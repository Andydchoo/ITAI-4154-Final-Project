import JellyfinMusicCore
import SwiftUI

extension PlaybackFailure {
    var message: String {
        switch self {
        case .network: "Can't reach your server. Check your connection, then try again."
        case .unsupportedFormat: "This song's format can't be played."
        case .server: "The server couldn't play this song."
        case .sessionExpired: "Your session ended. Sign in again in Settings."
        case .noServer: "No server is available. Check Settings."
        case .other: "This song couldn't be played."
        }
    }
}

extension PlaybackCoordinator.Status {
    /// A short line for the player, or nil when nothing needs saying.
    var note: String? {
        switch self {
        case .loading, .buffering: "Loading…"
        case .recovering(let attempt, let max): "Reconnecting… (\(attempt) of \(max))"
        case .waitingForNetwork: "Offline · not downloaded"
        case .failed(let failure): failure.message
        case .idle, .paused, .playing: nil
        }
    }

}

extension PlaybackCoordinator {
    /// The big player's line while the current song is asked for at the lowest quality because
    /// its tries failed for the connection (Phase 36, decision 6), nil otherwise. The mini player
    /// doesn't show it.
    var fallbackQualityNote: String? {
        playsAtFallbackQuality ? "Lower quality · slow connection" : nil
    }
}
