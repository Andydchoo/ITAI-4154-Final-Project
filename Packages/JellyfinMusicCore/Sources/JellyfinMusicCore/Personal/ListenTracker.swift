import Foundation

/// Measures how much of a song was actually heard (not where the playhead is), and turns a
/// finished play into a listening event.
///
/// - **Meaningful:** heard for at least half the song or 4 minutes, whichever is shorter
///   (at least 10 s; 60 s when the length is unknown).
/// - **Whole** (`ListenEvent.heardAll`, what Smart Cache counts; the user's rule of Phase 29):
///   the song played to its end by itself and at least nine tenths of its length were heard.
///   A jump over more than a tenth, moving on before the end, or an unknown length: not whole.
/// - **Skip:** the user moved on (next, previous, jump) after less than 30 s and not
///   meaningfully. Plays that end because the queue was replaced or playback stopped are neither.
struct ListenTracker: Equatable, Sendable {
    enum Ending: Sendable {
        /// Played to its end.
        case completed
        /// The user moved to another song.
        case skipped
        /// Replaced queue, sign-out, stop: no judgement.
        case interrupted
    }

    static let skipThreshold: Double = 30

    private(set) var entryID: UUID?
    private(set) var trackID: String?
    private(set) var duration: Double?
    private(set) var listened: Double = 0
    private var lastPosition: Double?

    init() {}

    static func meaningfulThreshold(duration: Double?) -> Double {
        guard let duration, duration > 0 else { return 60 }
        return max(10, min(240, duration / 2))
    }

    /// How much of a song must have been heard for a whole listen; nil when its length isn't known.
    static func wholeThreshold(duration: Double?) -> Double? {
        guard let duration, duration > 0 else { return nil }
        return duration * 0.9
    }

    mutating func start(entryID: UUID, trackID: String, duration: Double?, at position: Double) {
        self.entryID = entryID
        self.trackID = trackID
        self.duration = duration
        listened = 0
        lastPosition = position
    }

    /// A time report while playing. Only small forward steps count as listening; jumps
    /// (seeks, resumed positions) just move the reference point.
    mutating func observe(position: Double, entryID: UUID) {
        guard entryID == self.entryID, position.isFinite else { return }
        if let last = lastPosition {
            let delta = position - last
            if delta > 0, delta <= 3 { listened += delta }
        }
        lastPosition = position
    }

    /// The playhead jumped (a seek): the next report continues from there.
    mutating func moved(to position: Double) {
        lastPosition = position
    }

    mutating func updateDuration(_ duration: Double?, entryID: UUID) {
        guard entryID == self.entryID, let duration, duration > 0 else { return }
        self.duration = duration
    }

    /// Ends the current play; returns the event to record, if any.
    mutating func finish(_ ending: Ending, at date: Date) -> ListenEvent? {
        defer {
            entryID = nil
            trackID = nil
            duration = nil
            listened = 0
            lastPosition = nil
        }
        guard let trackID else { return nil }
        if listened >= Self.meaningfulThreshold(duration: duration) {
            let heardAll = ending == .completed && Self.wholeThreshold(duration: duration).map { listened >= $0 } == true
            return ListenEvent(trackID: trackID, kind: .meaningful, date: date, heardAll: heardAll)
        }
        if ending == .skipped, listened < Self.skipThreshold {
            return ListenEvent(trackID: trackID, kind: .skip, date: date)
        }
        return nil
    }
}
