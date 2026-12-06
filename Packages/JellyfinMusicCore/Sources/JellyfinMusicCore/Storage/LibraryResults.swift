import Foundation

public struct LibraryCounts: Equatable, Sendable {
    public var artists = 0
    public var albums = 0
    public var songs = 0
    public var playlists = 0
    public var genres = 0

    public init(artists: Int = 0, albums: Int = 0, songs: Int = 0, playlists: Int = 0, genres: Int = 0) {
        self.artists = artists
        self.albums = albums
        self.songs = songs
        self.playlists = playlists
        self.genres = genres
    }

    public var isEmpty: Bool { artists + albums + songs + playlists == 0 }
}

public struct LibrarySearchResults: Equatable, Sendable {
    public var songs: [Track] = []
    public var albums: [Album] = []
    public var artists: [Artist] = []
    public var playlists: [Playlist] = []
    /// Songs whose saved lyrics matched, shown in their own section.
    public var lyrics: [LyricsMatch] = []
    /// Why a song or album matched, by ID, where its row doesn't show it.
    public var reasons: [String: SearchMatchReason] = [:]
    public var topHit: TopHit?
    /// What was searched instead, when nothing matched as typed and every result comes from
    /// corrected words ("Showing results for …").
    public var correctedText: String?

    public init() {}

    public var isEmpty: Bool { songs.isEmpty && albums.isEmpty && artists.isEmpty && playlists.isEmpty && lyrics.isEmpty }
}

public struct RecentSearch: Identifiable, Hashable, Sendable {
    /// Folded text; one entry per distinct search regardless of case and accents.
    public let id: String
    public let text: String
    public let date: Date

    public init(text: String, date: Date) {
        self.id = Self.key(for: text)
        self.text = text
        self.date = date
    }

    /// Up to `limit` recent searches that start with `text` (folded), most recent first,
    /// leaving out the one equal to it (suggestions while typing).
    public static func suggestions(for text: String, in recent: [RecentSearch], limit: Int = 3) -> [RecentSearch] {
        let key = key(for: text)
        guard !key.isEmpty else { return [] }
        return Array(recent.filter { $0.id != key && $0.id.hasPrefix(key) }.prefix(limit))
    }

    static func key(for text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }
}
