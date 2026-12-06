import Foundation

/// What a widget shows at a given time, worked out from the snapshot alone (no app, network
/// or database). WidgetKit renders timeline entries ahead of time and the app may not be
/// running, so a snapshot that says "playing" is only trusted until shortly after its song
/// would have ended; after that, or a day after it was written, it shows as last played.
public enum WidgetContent: Equatable, Sendable {
    /// Nothing written yet, or no App Group: "Open FinMusic".
    case notSetUp
    /// The file exists but can't be read yet: before the first unlock after a restart.
    case locked
    /// Written by another app version: "Open FinMusic" until the app writes its own.
    case needsUpdate
    /// Signed in (or not) with nothing queued.
    case nothingPlaying(favorites: DeepLink?)
    case track(Track)

    public struct Track: Equatable, Sendable {
        public var title: String
        public var artist: String
        public var album: String?
        /// Thumbnail file name (see `WidgetSnapshotStore.artworkURL`).
        public var artwork: String?
        public var playback: Playback
        public var playingFrom: WidgetSnapshot.PlayingFrom?
        public var favorites: DeepLink?

        public init(title: String, artist: String, album: String?, artwork: String?, playback: Playback,
                    playingFrom: WidgetSnapshot.PlayingFrom?, favorites: DeepLink?) {
            self.title = title
            self.artist = artist
            self.album = album
            self.artwork = artwork
            self.playback = playback
            self.playingFrom = playingFrom
            self.favorites = favorites
        }
    }

    public enum Playback: Equatable, Sendable {
        /// Playing; with a known length, the song runs from `start` to `end` (for a progress bar).
        case playing(start: Date, end: Date?)
        case paused(elapsed: Double, duration: Double?)
        /// Possibly out of date: the app stopped writing while playing, or it's old.
        case lastPlayed
    }

    public var isTrack: Bool {
        if case .track = self { true } else { false }
    }
}

/// Builds widget timelines from the stored snapshot. Pure, so the stale rules are tested.
public enum WidgetTimeline {
    /// A playing song is trusted until this long after its expected end. The app writes a new
    /// snapshot at each song change while it plays, also in the background.
    public static let endGrace: TimeInterval = 60
    /// A playing song without a known length is trusted this long.
    public static let unknownLengthLimit: TimeInterval = 15 * 60
    /// Anything older shows as last played.
    public static let maximumAge: TimeInterval = 24 * 60 * 60

    public struct Entry: Equatable, Sendable {
        public let date: Date
        public let content: WidgetContent
    }

    public static func content(_ result: WidgetSnapshotStore.ReadResult, at date: Date) -> WidgetContent {
        switch result {
        case .missing: return .notSetUp
        case .unreadable: return .locked
        case .incompatible: return .needsUpdate
        case .snapshot(let snapshot): return content(snapshot, at: date)
        }
    }

    public static func content(_ snapshot: WidgetSnapshot, at date: Date) -> WidgetContent {
        guard let item = snapshot.nowPlaying else { return .nothingPlaying(favorites: snapshot.favoritesLink) }
        let playback: WidgetContent.Playback
        if date >= staleDate(snapshot) {
            playback = .lastPlayed
        } else if item.isPlaying {
            let start = snapshot.updatedAt.addingTimeInterval(-item.elapsed)
            playback = .playing(start: start, end: item.duration.map { start.addingTimeInterval($0) })
        } else {
            playback = .paused(elapsed: item.elapsed, duration: item.duration)
        }
        return .track(WidgetContent.Track(
            title: item.title, artist: item.artist, album: item.album, artwork: item.artwork,
            playback: playback, playingFrom: item.playingFrom, favorites: snapshot.favoritesLink
        ))
    }

    /// When the snapshot's song stops being trusted.
    public static func staleDate(_ snapshot: WidgetSnapshot) -> Date {
        let aged = snapshot.updatedAt.addingTimeInterval(maximumAge)
        guard let item = snapshot.nowPlaying, item.isPlaying else { return aged }
        let remaining = item.duration.map { max(0, $0 - item.elapsed) + endGrace } ?? unknownLengthLimit
        return min(aged, snapshot.updatedAt.addingTimeInterval(remaining))
    }

    /// The entry for now, plus one when the song turns stale. The timeline then waits for
    /// the app's next reload (policy `.never`); nothing is polled.
    public static func entries(_ result: WidgetSnapshotStore.ReadResult, now: Date) -> [Entry] {
        var entries = [Entry(date: now, content: content(result, at: now))]
        if case .snapshot(let snapshot) = result, snapshot.nowPlaying != nil {
            let stale = staleDate(snapshot)
            if stale > now {
                entries.append(Entry(date: stale, content: content(snapshot, at: stale)))
            }
        }
        return entries
    }
}

/// The widgets' kinds, which the app names when it asks WidgetKit to reload them.
public enum WidgetKinds {
    /// Home Screen (small, medium).
    public static let nowPlaying = "FinMusicNowPlaying"
    /// Lock Screen (circular, rectangular, inline).
    public static let lockScreen = "FinMusicLockScreen"
    public static let all = [nowPlaying, lockScreen]
}
