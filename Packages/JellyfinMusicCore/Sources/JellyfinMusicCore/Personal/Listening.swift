import Foundation

/// The one model of "how much was this listened to", read from the local listening history
/// (`listen_event`). Smart Cache (`SmartCachePolicy`) and the listening insights (Home,
/// Smart Playlists) both build on it, each with its own thresholds and half-lives.
enum ListeningHistory {
    /// How long local listening history is kept. Smart Cache looks at the last 90 days
    /// (`SmartCachePolicy.historyLimit`); Forgotten Favorites and Most Played need more.
    static let retention: TimeInterval = 400 * 86_400

    /// One song's history: its meaningful listens (`ListenTracker`) and its skips.
    struct Song: Equatable, Sendable {
        var listens: [Date] = []
        var skips: [Date] = []
        var last: Date? { listens.max() }
    }

    /// Groups events by song; each song's dates stay in the events' order.
    static func bySong(_ events: [ListenEvent]) -> [String: Song] {
        var result: [String: Song] = [:]
        for event in events {
            switch event.kind {
            case .meaningful: result[event.trackID, default: Song()].listens.append(event.date)
            case .skip: result[event.trackID, default: Song()].skips.append(event.date)
            }
        }
        return result
    }

    /// How much a listen (or skip) at `date` still counts at `now`: it halves every
    /// `halfLife`. A date after `now` counts fully.
    static func weight(of date: Date, now: Date, halfLife: TimeInterval) -> Double {
        pow(0.5, max(0, now.timeIntervalSince(date)) / halfLife)
    }
}
