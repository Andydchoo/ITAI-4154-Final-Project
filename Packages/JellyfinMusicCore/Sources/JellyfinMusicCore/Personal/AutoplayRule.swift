import Foundation

/// Picks the next batch of autoplayed songs (Phase 38): which of the candidates may be added at
/// all, and which of those come first. Pure: the same inputs (the clock, `now`, and the draw's
/// `salt` are inputs too) always give the same batch, and nothing here reads a database, the
/// network or a random generator. The candidates come from `LibraryReader.autoplayCandidates`
/// (the saved library) and, when the server answered in time, from its Instant Mix.
///
/// **Filters** (the user's answers; a song failing one is never added):
/// - it is already in the queue;
/// - any event of the history (a listen or a skip) is dated within `recentWindow` before `now`, or
///   after it;
/// - it was skipped at least `skipLimit` times and never listened to (a meaningful listen) in the
///   history given. "Listened to" is not `heardAll`: that is 0 for all history from before schema v7;
/// - it is longer than `maxDuration` (a song with no known length is allowed);
/// - offline (`downloadedOnly` is not nil): it isn't in that set.
///
/// **Score** of a song that passes (the facts add up):
/// artist shared with the seed +3, genre shared +3, suggested by the server +2, favourite +2,
/// same decade as the seed +0.5, and +0.2 for each of its first five listens (at most +1).
///
/// **The draw.** Playing the ten highest scores would be one artist's songs most of the time, so
/// the batch is drawn: each song gets the key `score + jitter`, where the jitter is a number
/// between 0 and `Rules.jitter` (4) taken from a stable hash of `salt` and the song's ID, and the
/// batch is the `batchSize` songs with the highest keys. A song whose score is `d` higher than
/// another's comes first with a probability of `1 - (4 - d)² / 32` (for `d < 4`): 97% for `d = 3`
/// (a shared artist or genre against nothing), 87.5% for `d = 2` (a favourite or a server
/// suggestion), 62% for the weak decade's `d = 0.5`; equal songs are a fair coin. A different
/// `salt` (each refill uses its own) reshuffles the equals and now and then lets a weaker song
/// in; the same salt always gives the same batch, whatever the input order (ties go by ID).
/// There is deliberately no limit per album or artist.
public enum AutoplayRule {
    public struct Rules: Sendable {
        public var batchSize = 10
        /// A song listened to within this long before `now` is not added again.
        public var recentWindow: TimeInterval = 2 * 3_600
        /// Skipped this often (and never listened to) a song is not added.
        public var skipLimit = 3
        public var maxDuration: Duration = .seconds(15 * 60)

        public var sharedArtistScore = 3.0
        public var sharedGenreScore = 3.0
        public var serverSuggestionScore = 2.0
        public var favoriteScore = 2.0
        public var sameDecadeScore = 0.5
        public var listenScore = 0.2
        /// Listens beyond this many add nothing.
        public var listenCap = 5
        /// The width of the draw's jitter, in score points.
        public var jitter = 4.0

        public init() {}
    }

    /// Up to `rules.batchSize` songs to add, best first. A song that is in `candidates` twice
    /// (the library and the server) counts once, with the facts of both.
    ///
    /// - Parameters:
    ///   - serverIDs: the song IDs the server suggested (a bonus; the song must still be in `candidates`).
    ///   - seedYear: the seed song's year, for the decade tie-break.
    ///   - queued: song IDs already in the queue.
    ///   - events: the listening history (`LibraryReader.listenEvents(since:)`).
    ///   - downloadedOnly: offline, the IDs with a downloaded file; nil online.
    ///   - salt: varies per batch so that refills differ.
    public static func pick(
        candidates: [AutoplayCandidate],
        serverIDs: Set<String>,
        seedYear: Int?,
        queued: Set<String>,
        events: [ListenEvent],
        favorites: Set<String>,
        downloadedOnly: Set<String>?,
        now: Date,
        salt: UInt64,
        rules: Rules = Rules()
    ) -> [Track] {
        guard rules.batchSize > 0 else { return [] }
        let history = ListeningHistory.bySong(events)
        let windowStart = now.addingTimeInterval(-rules.recentWindow)

        // One entry per song, with the facts of every copy. The track and the year are the first copy's
        // (the first non-nil year): both copies come from the same library database.
        var merged: [String: (track: Track, genre: Bool, artist: Bool, year: Int?)] = [:]
        for candidate in candidates {
            let id = candidate.track.id
            if let known = merged[id] {
                merged[id] = (known.track, known.genre || candidate.sharesGenre, known.artist || candidate.sharesArtist,
                              known.year ?? candidate.year)
            } else {
                merged[id] = (candidate.track, candidate.sharesGenre, candidate.sharesArtist, candidate.year)
            }
        }

        var ranked: [(track: Track, key: Double)] = []
        for (id, song) in merged {
            if queued.contains(id) { continue }
            if let downloadedOnly, !downloadedOnly.contains(id) { continue }
            if let duration = song.track.duration, duration > rules.maxDuration { continue }
            let heard = history[id]
            if let heard {
                if heard.listens.contains(where: { $0 >= windowStart }) || heard.skips.contains(where: { $0 >= windowStart }) { continue }
                if heard.skips.count >= rules.skipLimit, heard.listens.isEmpty { continue }
            }

            var score = 0.0
            if song.artist { score += rules.sharedArtistScore }
            if song.genre { score += rules.sharedGenreScore }
            if serverIDs.contains(id) { score += rules.serverSuggestionScore }
            if favorites.contains(id) { score += rules.favoriteScore }
            if let seedYear, let year = song.year, year / 10 == seedYear / 10 { score += rules.sameDecadeScore }
            score += rules.listenScore * Double(min(heard?.listens.count ?? 0, rules.listenCap))
            ranked.append((song.track, score + rules.jitter * unit(salt: salt, id: id)))
        }
        ranked.sort { $0.key != $1.key ? $0.key > $1.key : $0.track.id < $1.track.id }
        return ranked.prefix(rules.batchSize).map(\.track)
    }

    /// A number in [0, 1) that depends only on the salt and the song.
    private static func unit(salt: UInt64, id: String) -> Double {
        Double(stableHash("\(salt)/\(id)") >> 11) / Double(1 << 53)
    }

    /// FNV-1a over the text's UTF-8 bytes, mixed once more (as `ListeningInsights.stableHash`, which
    /// is private there): the same in every run, unlike `Hasher`.
    private static func stableHash(_ text: String) -> UInt64 {
        var x = text.utf8.reduce(14_695_981_039_346_656_037) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }
        x = (x ^ (x >> 30)) &* 0xbf58_476d_1ce4_e5b9
        x = (x ^ (x >> 27)) &* 0x94d0_49bb_1331_11eb
        return x ^ (x >> 31)
    }
}
