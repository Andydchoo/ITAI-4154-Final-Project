import Foundation

/// Playlists made on this device from the listening history. They are never sent to the
/// server and are shown apart from the server's playlists.
public enum SmartPlaylistKind: String, CaseIterable, Identifiable, Hashable, Sendable {
    case onRepeat, mostPlayed, recentlyPlayed, forgottenFavorites, favorites

    public var id: Self { self }

    public var title: String {
        switch self {
        case .onRepeat: "On Repeat"
        case .mostPlayed: "Most Played"
        case .recentlyPlayed: "Recently Played"
        case .forgottenFavorites: "Forgotten Favorites"
        case .favorites: "Favorite Songs"
        }
    }

    /// How the list is made, for the screen's footer.
    public var explanation: String {
        let rules = ListeningInsights.Rules()
        return switch self {
        case .onRepeat:
            "Songs you listened to at least \(rules.onRepeatMinimum) times in the last \(rules.onRepeatDays) days, most recent first."
        case .mostPlayed:
            "Songs you listened to at least \(rules.mostPlayedMinimum) times, most listened first."
        case .recentlyPlayed:
            "The songs you listened to last."
        case .forgottenFavorites:
            "Favorites and songs you listened to often, but not in the last \(rules.forgottenDays) days."
        case .favorites:
            "Songs you marked as favorites, newest first."
        }
    }
}

/// Deterministic, explainable rules over the local listening history (`listen_event`) for
/// Home and the Smart Playlists. A "listen" is a meaningful listen (`ListenTracker`); skips
/// only lower a song's standing. Thresholds are tunable proposals, not guarantees.
enum ListeningInsights {
    struct Rules: Sendable {
        var limit = 50
        var shelfLimit = 20
        var mostPlayedMinimum = 2
        var onRepeatDays = 14
        var onRepeatMinimum = 3
        var onRepeatHalfLife: TimeInterval = 7 * 86_400
        var forgottenDays = 45
        var forgottenMinimum = 3
        var heavyRotationDays = 30
        var heavyRotationMinimum = 3
        var heavyRotationHalfLife: TimeInterval = 14 * 86_400
        var recommendationDays = 90
        var recommendationHalfLife: TimeInterval = 30 * 86_400
        /// Recommended albums weren't listened to for this long.
        var notPlayedDays = 30
        var topArtists = 10
        var topGenres = 3

        init() {}
    }

    // MARK: - Smart Playlists (song IDs, in order)

    static func smartPlaylist(
        _ kind: SmartPlaylistKind, events: [ListenEvent], favorites: [String: Date], now: Date, rules: Rules = Rules()
    ) -> [String] {
        let songs = ListeningHistory.bySong(events)
        switch kind {
        case .recentlyPlayed:
            return songs.compactMap { id, history in history.last.map { (id, $0) } }
                .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0 < $1.0 }
                .prefix(rules.limit).map(\.0)

        case .mostPlayed:
            return songs.filter { $0.value.listens.count >= rules.mostPlayedMinimum }
                .sorted { a, b in
                    if a.value.listens.count != b.value.listens.count { return a.value.listens.count > b.value.listens.count }
                    if a.value.last != b.value.last { return (a.value.last ?? .distantPast) > (b.value.last ?? .distantPast) }
                    return a.key < b.key
                }
                .prefix(rules.limit).map(\.key)

        case .onRepeat:
            let since = now.addingTimeInterval(-Double(rules.onRepeatDays) * 86_400)
            let scored: [(String, Double)] = songs.compactMap { id, history in
                let listens = history.listens.filter { $0 >= since }
                let skips = history.skips.filter { $0 >= since }
                guard listens.count >= rules.onRepeatMinimum, skips.count < listens.count else { return nil }
                let score = listens.reduce(0) { $0 + ListeningHistory.weight(of: $1, now: now, halfLife: rules.onRepeatHalfLife) }
                    - 0.5 * skips.reduce(0) { $0 + ListeningHistory.weight(of: $1, now: now, halfLife: rules.onRepeatHalfLife) }
                return (id, score)
            }
            return scored.sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0 < $1.0 }.prefix(rules.limit).map(\.0)

        case .forgottenFavorites:
            let before = now.addingTimeInterval(-Double(rules.forgottenDays) * 86_400)
            var candidates: [(id: String, count: Int, last: Date)] = []
            for id in Set(songs.keys).union(favorites.keys) {
                let history = songs[id] ?? ListeningHistory.Song()
                let isFavorite = favorites[id] != nil
                guard isFavorite || history.listens.count >= rules.forgottenMinimum else { continue }
                // Not heard lately; a favorite never heard here counts once it's been one for a while.
                let last = history.last ?? favorites[id] ?? now
                guard last < before else { continue }
                candidates.append((id, history.listens.count, last))
            }
            return candidates.sorted { a, b in
                if a.count != b.count { return a.count > b.count }
                if a.last != b.last { return a.last < b.last }
                return a.id < b.id
            }.prefix(rules.limit).map(\.id)

        case .favorites:
            return favorites.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.map(\.key)
        }
    }

    // MARK: - Home shelves

    /// Songs listened to in the last `notPlayedDays` days.
    static func songsPlayedLately(events: [ListenEvent], now: Date, rules: Rules = Rules()) -> Set<String> {
        let recent = now.addingTimeInterval(-Double(rules.notPlayedDays) * 86_400)
        return Set(events.lazy.filter { $0.kind == .meaningful && $0.date >= recent }.map(\.trackID))
    }

    /// The number of a calendar day (the same all day, one more each day) for the day seed of
    /// `recommendedSongs`.
    static func dayNumber(of date: Date, calendar: Calendar = .current) -> Int {
        calendar.ordinality(of: .day, in: .era, for: date) ?? 0
    }

    /// Albums listened to most in the last weeks (recent listens weigh more).
    static func heavyRotation(events: [ListenEvent], songs: [String: SongFacts], now: Date, rules: Rules = Rules()) -> [String] {
        let since = now.addingTimeInterval(-Double(rules.heavyRotationDays) * 86_400)
        var counts: [String: Int] = [:]
        var scores: [String: Double] = [:]
        for event in events where event.kind == .meaningful && event.date >= since {
            guard let album = songs[event.trackID]?.albumID else { continue }
            counts[album, default: 0] += 1
            scores[album, default: 0] += ListeningHistory.weight(of: event.date, now: now, halfLife: rules.heavyRotationHalfLife)
        }
        return scores.filter { counts[$0.key, default: 0] >= rules.heavyRotationMinimum }
            .sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            .prefix(rules.shelfLimit).map(\.key)
    }

    /// Albums by the artists (then in the genres) listened to most in the last months, that
    /// weren't listened to lately: the newest additions of each artist first.
    static func recommendedAlbums(
        events: [ListenEvent], songs: [String: SongFacts], albums: [AlbumFacts], now: Date, rules: Rules = Rules()
    ) -> [String] {
        let since = now.addingTimeInterval(-Double(rules.recommendationDays) * 86_400)
        let recent = now.addingTimeInterval(-Double(rules.notPlayedDays) * 86_400)
        let albumsByID = Dictionary(albums.map { ($0.albumID, $0) }, uniquingKeysWith: { a, _ in a })
        var artistScores: [String: Double] = [:]
        var genreScores: [String: Double] = [:]
        var playedLately = Set<String>()
        for event in events where event.kind == .meaningful && event.date >= since {
            guard let facts = songs[event.trackID] else { continue }
            let weight = ListeningHistory.weight(of: event.date, now: now, halfLife: rules.recommendationHalfLife)
            if let artist = facts.artistID { artistScores[artist, default: 0] += weight }
            if let album = facts.albumID {
                for genre in albumsByID[album]?.genreIDs ?? [] { genreScores[genre, default: 0] += weight }
                if event.date >= recent { playedLately.insert(album) }
            }
        }
        func ranked(_ scores: [String: Double], _ count: Int) -> [String] {
            scores.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.prefix(count).map(\.key)
        }
        func newestFirst(_ a: AlbumFacts, _ b: AlbumFacts) -> Bool {
            if a.dateAdded != b.dateAdded { return (a.dateAdded ?? .distantPast) > (b.dateAdded ?? .distantPast) }
            return a.albumID < b.albumID
        }
        var result: [String] = []
        var taken = playedLately
        for artist in ranked(artistScores, rules.topArtists) {
            for album in albums.filter({ $0.artistID == artist && !taken.contains($0.albumID) }).sorted(by: newestFirst) {
                result.append(album.albumID)
                taken.insert(album.albumID)
            }
        }
        for genre in ranked(genreScores, rules.topGenres) {
            for album in albums.filter({ $0.genreIDs.contains(genre) && !taken.contains($0.albumID) }).sorted(by: newestFirst) {
                result.append(album.albumID)
                taken.insert(album.albumID)
            }
        }
        return Array(result.prefix(rules.shelfLimit))
    }
}

extension ListeningInsights {
    /// The songs of the Recommended for You shelf: a few of each recommended album, so that one
    /// album doesn't fill it. The albums are visited in their order, one song from each per
    /// round, until the shelf (`shelfLimit` songs) is full or no album has a song left.
    ///
    /// Which songs of an album come first is a stable shuffle seeded by the album and the
    /// calendar day (`day`, see `dayNumber(of:)`): the same all day, different on another day.
    /// A song in `playedLately` comes after the album's other songs. A song of `songs`
    /// (an album's songs by album ID) that isn't in the library must be left out by the
    /// caller; an album without songs is skipped.
    static func recommendedSongs(
        albums: [String], songs: [String: [String]], playedLately: Set<String>, day: Int, rules: Rules = Rules()
    ) -> [String] {
        var seenAlbums = Set<String>()
        let queues: [[String]] = albums.filter { seenAlbums.insert($0).inserted }.map { album in
            let ordered = (songs[album] ?? []).sorted { a, b in
                let (x, y) = (stableHash("\(day)/\(album)/\(a)"), stableHash("\(day)/\(album)/\(b)"))
                return x != y ? x < y : a < b
            }
            return ordered.filter { !playedLately.contains($0) } + ordered.filter { playedLately.contains($0) }
        }
        var result: [String] = []
        var seen = Set<String>()
        var round = 0
        while result.count < rules.shelfLimit, queues.contains(where: { round < $0.count }) {
            for queue in queues where round < queue.count && result.count < rules.shelfLimit {
                if seen.insert(queue[round]).inserted { result.append(queue[round]) }
            }
            round += 1
        }
        return result
    }

    /// FNV-1a over the text's UTF-8 bytes, mixed once more (names that differ in the last
    /// character would otherwise sort alike on every day): the same in every run (`Hasher` is
    /// seeded per process).
    private static func stableHash(_ text: String) -> UInt64 {
        var x = text.utf8.reduce(14_695_981_039_346_656_037) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }
        x = (x ^ (x >> 30)) &* 0xbf58_476d_1ce4_e5b9
        x = (x ^ (x >> 27)) &* 0x94d0_49bb_1331_11eb
        return x ^ (x >> 31)
    }
}
