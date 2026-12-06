import Foundation

/// What the widgets show, written by the app to the App Group container (a few KB). It holds
/// display text, the play state, an opaque scope ID and deep links, and never a token, a
/// server address or a raw server/user ID: the widget doesn't sign in, reach the network or
/// open the library database.
public struct WidgetSnapshot: Codable, Equatable, Sendable {
    /// Bumped on any change the previous widget build couldn't read. A widget that finds
    /// another version shows "Open FinMusic" until the app writes its own.
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    /// When the app wrote it; `nowPlaying.elapsed` is the position at this time.
    public var updatedAt: Date
    /// The signed-in account, nil when signed out.
    public var scope: WidgetScopeID?
    public var nowPlaying: NowPlaying?

    public struct NowPlaying: Codable, Equatable, Sendable {
        public var title: String
        public var artist: String
        public var album: String?
        /// What the play button shows (the user wants music playing).
        public var isPlaying: Bool
        /// Seconds into the song at `updatedAt`.
        public var elapsed: Double
        public var duration: Double?
        /// The thumbnail's file name next to the snapshot (`WidgetSnapshotStore.isArtworkName`).
        public var artwork: String?
        /// "Playing from" with a link to the album or playlist, when there is one.
        public var playingFrom: PlayingFrom?

        public init(title: String, artist: String, album: String?, isPlaying: Bool, elapsed: Double,
                    duration: Double?, artwork: String?, playingFrom: PlayingFrom?) {
            self.title = title
            self.artist = artist
            self.album = album
            self.isPlaying = isPlaying
            self.elapsed = elapsed
            self.duration = duration
            self.artwork = artwork
            self.playingFrom = playingFrom
        }
    }

    public struct PlayingFrom: Codable, Equatable, Sendable {
        /// Album title or playlist name.
        public var name: String?
        public var link: DeepLink?

        public init(name: String?, link: DeepLink?) {
            self.name = name
            self.link = link
        }
    }

    public init(updatedAt: Date, scope: WidgetScopeID?, nowPlaying: NowPlaying?,
                schemaVersion: Int = WidgetSnapshot.currentSchemaVersion) {
        self.schemaVersion = schemaVersion
        self.updatedAt = updatedAt
        self.scope = scope
        self.nowPlaying = nowPlaying
    }

    /// The favorites link of the signed-in account.
    public var favoritesLink: DeepLink? { scope.map { .favorites(scope: $0) } }

    /// Whether writing `self` over `previous` changes what a widget shows: the time it was
    /// written and the normal progress of a playing song don't count; a seek, a song change,
    /// play/pause, new artwork or another account do.
    public func differsMeaningfully(from previous: WidgetSnapshot?) -> Bool {
        guard let previous else { return true }
        guard schemaVersion == previous.schemaVersion, scope == previous.scope else { return true }
        switch (nowPlaying, previous.nowPlaying) {
        case (nil, nil):
            return false
        case (let new?, let old?):
            var a = new, b = old
            a.elapsed = 0
            b.elapsed = 0
            guard a == b else { return true }
            if new.isPlaying {
                // Same song start time (now − position) within a tolerance.
                let start = updatedAt.addingTimeInterval(-new.elapsed)
                let previousStart = previous.updatedAt.addingTimeInterval(-old.elapsed)
                return abs(start.timeIntervalSince(previousStart)) > Self.positionTolerance
            }
            return abs(new.elapsed - old.elapsed) > Self.positionTolerance
        default:
            return true
        }
    }

    /// Position differences below this aren't worth a widget reload.
    public static let positionTolerance: Double = 2
}
