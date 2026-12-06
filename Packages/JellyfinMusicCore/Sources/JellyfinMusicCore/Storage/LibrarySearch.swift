import Foundation

/// Why a result matched, shown where its row doesn't make it obvious.
public enum SearchMatchReason: Hashable, Sendable {
    /// A song's album (song rows show the title and artist only).
    case album(String)
    case albumArtist(String)
    case composer(String)
    case genre(String)
}

/// A song whose saved lyrics matched, with the line that matched best.
public struct LyricsMatch: Identifiable, Hashable, Sendable {
    public let track: Track
    public let line: String

    public var id: String { track.id }

    public init(track: Track, line: String) {
        self.track = track
        self.line = line
    }
}

/// The single best result, shown above the sections.
public enum TopHit: Hashable, Sendable {
    case artist(Artist)
    case album(Album)
    case song(Track)
    case playlist(Playlist)
}

/// The text of a song's saved lyrics for the search index.
public struct LyricsIndexEntry: Sendable, Equatable {
    public let trackID: String
    public let source: Lyrics.Source
    /// Non-empty lines joined with newlines; nil when the source has none.
    public let text: String?

    public init(trackID: String, source: Lyrics.Source, lyrics: Lyrics?) {
        self.trackID = trackID
        self.source = source
        let lines = (lyrics?.lines ?? []).map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        text = lines.isEmpty ? nil : lines.joined(separator: "\n")
    }
}

/// One typed word and what may stand for it: the word itself as a prefix (as in the FTS5
/// pass), and in the typo pass also corrected words and a split into two words ("acdc").
struct SearchWord {
    struct Alternative {
        /// One word, or two for a split.
        let terms: [String]
        let isPrefix: Bool
    }

    let typed: String
    var alternatives: [Alternative]

    init(_ typed: String) {
        self.typed = typed
        alternatives = [Alternative(terms: [typed], isPrefix: true)]
    }

    /// FTS5 syntax. Every term is quoted, so the input can't inject FTS operators.
    var expression: String {
        let parts = alternatives.map { alternative in
            "\"" + alternative.terms.map { $0.replacingOccurrences(of: "\"", with: "\"\"") }.joined(separator: " ") + "\""
                + (alternative.isPrefix ? "*" : "")
        }
        return parts.count == 1 ? parts[0] : "(" + parts.joined(separator: " OR ") + ")"
    }

    /// Whether this word matches somewhere in `words` (folded words of one field).
    func matches(_ words: [String]) -> Bool {
        alternatives.contains { alternative in
            guard let first = alternative.terms.first else { return false }
            if alternative.terms.count == 2 {
                return zip(words, words.dropFirst()).contains { $0 == first && Self.match($1, alternative.terms[1], alternative.isPrefix) }
            }
            return words.contains { Self.match($0, first, alternative.isPrefix) }
        }
    }

    /// Whether `word` is exactly what was typed (or its correction), not just its start.
    func isExactly(_ word: String) -> Bool {
        alternatives.contains { $0.terms.count == 1 && $0.terms[0] == word }
    }

    private static func match(_ word: String, _ term: String, _ isPrefix: Bool) -> Bool {
        isPrefix ? word.hasPrefix(term) : word == term
    }
}

/// The words of the library's search indexes (FTS5 `fts5vocab`, so no extra index) and the
/// genre names, for typo correction. Built on the reader when a typo pass first needs it
/// after the database changed: about 30–50 ms for 50,000 songs (benchmark).
struct SearchVocabulary {
    struct GenreName {
        let id: String
        let name: String
        let words: [String]
    }

    /// Sorted, distinct.
    private let terms: [String]
    private let scalars: [[Unicode.Scalar]]
    /// How many rows contain each term (summed over the indexes): more common words win ties.
    private let documents: [Int]
    private let byLength: [Int: [Int]]
    let genres: [GenreName]

    init(terms counted: [String: Int], genres: [GenreName]) {
        var counted = counted
        for genre in genres {
            for word in genre.words { counted[word, default: 0] += 1 }
        }
        terms = counted.keys.sorted()
        scalars = terms.map { Array($0.unicodeScalars) }
        documents = terms.map { counted[$0] ?? 0 }
        var byLength: [Int: [Int]] = [:]
        for (index, term) in scalars.enumerated() {
            byLength[term.count, default: []].append(index)
        }
        self.byLength = byLength
        self.genres = genres
    }

    var count: Int { terms.count }

    /// Whether some indexed word starts with (or, if not `prefix`, is) `word`.
    func contains(_ word: String, prefix: Bool) -> Bool {
        var low = 0
        var high = terms.count
        while low < high {
            let middle = (low + high) / 2
            if terms[middle] < word { low = middle + 1 } else { high = middle }
        }
        guard low < terms.count else { return false }
        return prefix ? terms[low].hasPrefix(word) : terms[low] == word
    }

    /// Indexed words within `FuzzyMatch.limit` edits of `word`, closest and most common
    /// first. With `prefix` (the word still being typed), the start of a longer word counts,
    /// except for a word of `FuzzyMatch.wholeWordLength` characters.
    func corrections(for word: String, prefix: Bool, maximum: Int = 8) -> [String] {
        let typed = Array(word.unicodeScalars)
        let limit = FuzzyMatch.limit(forLength: typed.count)
        guard limit > 0 else { return [] }
        let prefix = prefix && typed.count > FuzzyMatch.wholeWordLength
        var found: [(distance: Int, documents: Int, index: Int)] = []
        let lengths = byLength.keys.filter { prefix ? $0 >= typed.count - limit : abs($0 - typed.count) <= limit }
        for length in lengths {
            for index in byLength[length] ?? [] {
                if let distance = FuzzyMatch.distance(typed, scalars[index], limit: limit, prefix: prefix) {
                    found.append((distance, documents[index], index))
                }
            }
        }
        found.sort { ($0.distance, -$0.documents, $0.index) < ($1.distance, -$1.documents, $1.index) }
        return found.prefix(maximum).map { terms[$0.index] }
    }

    /// `word` as two indexed words without the space or punctuation between them ("acdc" →
    /// "ac" + "dc"); the second may be a prefix when `prefix`. The split with the longest
    /// first part wins.
    func split(_ word: String, prefix: Bool) -> (String, String)? {
        let letters = Array(word)
        guard letters.count >= 3 else { return nil }
        for cut in stride(from: letters.count - 1, through: 1, by: -1) {
            let first = String(letters[..<cut])
            let second = String(letters[cut...])
            if contains(first, prefix: false), contains(second, prefix: prefix) {
                return (first, second)
            }
        }
        return nil
    }
}

extension LibraryReader {
    /// Name results fewer than this run the typo pass.
    static let typoPassThreshold = 5
    /// Lyrics are searched from this many typed characters on (fewer match nearly every song).
    static let lyricsMinimumLength = 3
    /// Genres whose albums and songs are added, at most.
    static let genreLimit = 3
    /// More matching songs than this are listed by title instead of ranked: ranking all of
    /// them took 15–45 ms for one or two typed letters at 50,000 songs, walking the title
    /// index 5–8 ms (profiled 2026-10-29).
    static let rankedSongLimit = 1_000

    /// As-you-type search of the saved library.
    ///
    /// 1. Every typed word must match the start of a word (case-, accent- and
    ///    punctuation-insensitive) in a song's title, artist, album, album artist or composer,
    ///    an album's title or artist, an artist's or a playlist's name, or in the item's other
    ///    names (v8: Latin readings and sort-name words, `OtherNames`). FTS5, best first, other
    ///    names below names.
    /// 2. Albums and songs of genres whose name matches, below those, labeled with the genre.
    /// 3. When that finds fewer than `typoPassThreshold` names, typed words that no indexed word
    ///    starts with are corrected (`SearchVocabulary`; a word of three letters gets one typo
    ///    and only whole words), and the results of the corrected words follow the others. If
    ///    nothing matched before, `correctedText` says what was searched.
    /// 4. Also when 1 and 2 found fewer than `typoPassThreshold` names: two typed neighbors that
    ///    together start one word of the library are searched as that word ("tidepool records" for
    ///    a name written "TidepoolRecords", the other direction of "acdc"). Those results come
    ///    last, and `correctedText` names the joined word if nothing matched before.
    /// 5. Saved lyrics, in their own list: exact word starts only, provider lyrics only when
    ///    `includeProviderLyrics`.
    /// 6. When 1 to 5 found nothing at all and more than one word was typed, the last word is
    ///    left out once and 1 to 4 run for the words before it (a mistyped word still being
    ///    typed, "marlow w"). `correctedText` says what was searched.
    /// 7. A Top Hit from how exactly the names match.
    public func search(
        _ text: String, songLimit: Int = 50, otherLimit: Int = 20, includeProviderLyrics: Bool = false
    ) throws -> LibrarySearchResults {
        let typed = FuzzyMatch.words(text)
        guard !typed.isEmpty else { return LibrarySearchResults() }
        var results = LibrarySearchResults()
        if text.trimmingCharacters(in: .whitespacesAndNewlines).count >= Self.lyricsMinimumLength {
            results.lyrics = try lyricsMatches(typed.map(SearchWord.init), includeProviderLyrics: includeProviderLyrics, limit: otherLimit)
        }
        try addNames(typed, to: &results, songLimit: songLimit, otherLimit: otherLimit)
        if results.isEmpty, typed.count > 1 {
            let before = Array(typed.dropLast())
            try addNames(before, to: &results, songLimit: songLimit, otherLimit: otherLimit)
            if !results.isEmpty, results.correctedText == nil {
                results.correctedText = before.joined(separator: " ")
            }
        }
        return results
    }

    /// Steps 1 to 4 and the Top Hit for the folded words `typed`, added to `results`, which
    /// holds the lyrics matches (if any) and nothing else yet.
    private func addNames(_ typed: [String], to results: inout LibrarySearchResults, songLimit: Int, otherLimit: Int) throws {
        var words = typed.map(SearchWord.init)
        var found = Found()
        try addNameMatches(words, to: &results, found: &found, songLimit: songLimit, otherLimit: otherLimit)
        try addGenreMatches(words, to: &results, found: &found, songLimit: songLimit, otherLimit: otherLimit)
        let foundBefore = !results.isEmpty

        if found.names < Self.typoPassThreshold, let corrected = try correct(typed) {
            words = corrected.words
            var typoFound = Found(ids: found.ids)
            try addNameMatches(words, to: &results, found: &typoFound, songLimit: songLimit, otherLimit: otherLimit)
            try addGenreMatches(words, to: &results, found: &typoFound, songLimit: songLimit, otherLimit: otherLimit)
            found.corrected = typoFound.ids.subtracting(found.ids)
            found.ids = typoFound.ids
            if !foundBefore, !results.isEmpty {
                results.correctedText = corrected.text
            }
        }
        var joinedWords: [[SearchWord]] = []
        if found.names < Self.typoPassThreshold {
            for joined in try joins(typed) {
                let list = joined.map(SearchWord.init)
                var joinedFound = Found(ids: found.ids)
                try addNameMatches(list, to: &results, found: &joinedFound, songLimit: songLimit, otherLimit: otherLimit)
                try addGenreMatches(list, to: &results, found: &joinedFound, songLimit: songLimit, otherLimit: otherLimit)
                guard joinedFound.ids.count > found.ids.count else { continue }
                found.corrected.formUnion(joinedFound.ids.subtracting(found.ids))
                found.ids = joinedFound.ids
                joinedWords.append(list)
                if !foundBefore, results.correctedText == nil {
                    results.correctedText = joined.joined(separator: " ")
                }
            }
        }
        results.topHit = Self.topHit(results, words: words, joined: joinedWords, corrected: found.corrected)
    }

    /// IDs already listed, so later passes don't repeat them.
    struct Found {
        var ids: Set<String> = []
        var names = 0
        /// Results that only the typo pass found.
        var corrected: Set<String> = []
    }

    private func addNameMatches(
        _ words: [SearchWord], to results: inout LibrarySearchResults, found: inout Found, songLimit: Int, otherLimit: Int
    ) throws {
        let match = words.map(\.expression).joined(separator: " AND ")
        // bm25 weights in `LibrarySchema.trackSearchColumns` order: the fields a song row shows
        // count more than album artist and composer. In every index the last column is
        // `other_names` (v8), weighted far below the names, so a name as written ranks first.
        let matching = try connection.scalar(
            "SELECT count(*) FROM (SELECT 1 FROM track_fts WHERE track_fts MATCH ? LIMIT \(Self.rankedSongLimit + 1))",
            [.text(match)]
        )
        let songSQL = matching > Self.rankedSongLimit
            ? """
                SELECT \(Self.trackColumns(prefix: "t.")), t.album_artist, t.composer, t.sort_name FROM track t
                WHERE t.removed_at IS NULL AND t.rowid IN (SELECT rowid FROM track_fts WHERE track_fts MATCH ?)
                ORDER BY t.sort_name COLLATE NOCASE, t.id LIMIT ?
                """
            : """
                SELECT \(Self.trackColumns(prefix: "t.")), t.album_artist, t.composer, t.sort_name
                FROM track_fts JOIN track t ON t.rowid = track_fts.rowid
                WHERE track_fts MATCH ? AND t.removed_at IS NULL ORDER BY bm25(track_fts, 4, 2, 2, 1, 1, 0.1) LIMIT ?
                """
        let songs = try connection.query(songSQL, [.text(match), .int(songLimit)]) { row in
            (Self.track(row, from: 0), row.optionalText(12), row.optionalText(13), row.text(14))
        }
        let reader = LatinReader()
        for (track, albumArtist, composer, sortName) in songs where results.songs.count < songLimit && found.ids.insert(track.id).inserted {
            results.songs.append(track)
            found.names += 1
            if let reason = Self.reason(words, visible: [track.title, track.artistName], sortName: sortName, album: track.albumTitle,
                                        albumArtist: albumArtist, composer: composer, reader: reader) {
                results.reasons[track.id] = reason
            }
        }
        let albums = try connection.query("""
            SELECT \(Self.albumColumns(prefix: "a.")) FROM album_fts JOIN album a ON a.rowid = album_fts.rowid
            WHERE album_fts MATCH ? ORDER BY bm25(album_fts, 1, 1, 0.1) LIMIT ?
            """, [.text(match), .int(otherLimit)], row: Self.album)
        for album in albums where results.albums.count < otherLimit && found.ids.insert(album.id).inserted {
            results.albums.append(album)
            found.names += 1
        }
        let artists = try connection.query("""
            SELECT a.id, a.name, a.image_tag FROM artist_fts JOIN artist a ON a.rowid = artist_fts.rowid
            WHERE artist_fts MATCH ? ORDER BY bm25(artist_fts, 1, 0.1) LIMIT ?
            """, [.text(match), .int(otherLimit)]) { Artist(id: $0.text(0), name: $0.text(1), imageTag: $0.optionalText(2)) }
        for artist in artists where results.artists.count < otherLimit && found.ids.insert(artist.id).inserted {
            results.artists.append(artist)
            found.names += 1
        }
        let playlists = try connection.query("""
            SELECT p.id, p.name, p.track_count, p.image_tag FROM playlist_fts JOIN playlist p ON p.rowid = playlist_fts.rowid
            WHERE playlist_fts MATCH ? ORDER BY bm25(playlist_fts, 1, 0.1) LIMIT ?
            """, [.text(match), .int(otherLimit)], row: Self.playlist)
        for playlist in playlists where results.playlists.count < otherLimit && found.ids.insert(playlist.id).inserted {
            results.playlists.append(playlist)
            found.names += 1
        }
    }

    /// Albums of genres whose name has every typed word, then those albums' songs, after the
    /// name matches and labeled with the genre.
    private func addGenreMatches(
        _ words: [SearchWord], to results: inout LibrarySearchResults, found: inout Found, songLimit: Int, otherLimit: Int
    ) throws {
        let genres = try vocabulary().genres.filter { genre in words.allSatisfy { $0.matches(genre.words) } }
        for genre in genres.prefix(Self.genreLimit) {
            let albums = try connection.query("""
                SELECT \(Self.albumColumns(prefix: "a.")) FROM album_genre l JOIN album a ON a.id = l.album_id
                WHERE l.genre_id = ? ORDER BY a.sort_name COLLATE NOCASE, a.id LIMIT ?
                """, [.text(genre.id), .int(otherLimit)], row: Self.album)
            for album in albums where results.albums.count < otherLimit && found.ids.insert(album.id).inserted {
                results.albums.append(album)
                results.reasons[album.id] = .genre(genre.name)
            }
            guard results.songs.count < songLimit else { continue }
            let songs = try connection.query("""
                SELECT \(Self.trackColumns(prefix: "t.")) FROM album_genre l JOIN track t ON t.album_id = l.album_id
                WHERE l.genre_id = ? AND t.removed_at IS NULL
                ORDER BY t.album_title COLLATE NOCASE, coalesce(t.disc_number, 1), t.track_number, t.sort_name COLLATE NOCASE
                LIMIT ?
                """, [.text(genre.id), .int(songLimit - results.songs.count)]) { Self.track($0, from: 0) }
            for track in songs where found.ids.insert(track.id).inserted {
                results.songs.append(track)
                results.reasons[track.id] = .genre(genre.name)
            }
        }
    }

    private func lyricsMatches(_ words: [SearchWord], includeProviderLyrics: Bool, limit: Int) throws -> [LyricsMatch] {
        let match = words.map(\.expression).joined(separator: " AND ")
        return try connection.query("""
            SELECT \(Self.trackColumns(prefix: "t.")), l.text FROM lyrics_fts JOIN lyrics l ON l.rowid = lyrics_fts.rowid
            JOIN track t ON t.id = l.track_id
            WHERE lyrics_fts MATCH ? AND t.removed_at IS NULL AND (l.source = 'server' OR ?)
            ORDER BY rank LIMIT ?
            """, [.text(match), .int(includeProviderLyrics ? 1 : 0), .int(limit)]) { row in
            LyricsMatch(track: Self.track(row, from: 0), line: Self.bestLine(row.text(12), words))
        }
    }

    /// The line with the most typed words (the first such line).
    static func bestLine(_ text: String, _ words: [SearchWord]) -> String {
        let lines = text.split(separator: "\n").map(String.init)
        var best = (count: -1, line: "")
        for line in lines {
            let lineWords = FuzzyMatch.words(line)
            let count = words.filter { $0.matches(lineWords) }.count
            if count > best.count { best = (count, line) }
        }
        return best.line
    }

    /// The typed words with corrections for those no indexed word starts with, or nil when
    /// none needs one or a word can't be corrected (then nothing more can match).
    private func correct(_ typed: [String]) throws -> (words: [SearchWord], text: String)? {
        let vocabulary = try vocabulary()
        var words: [SearchWord] = []
        var text: [String] = []
        var changed = false
        for (index, word) in typed.enumerated() {
            var searchWord = SearchWord(word)
            if vocabulary.contains(word, prefix: true) {
                text.append(word)
            } else {
                let isLast = index == typed.count - 1
                let corrections = vocabulary.corrections(for: word, prefix: isLast)
                let split = vocabulary.split(word, prefix: isLast)
                guard !corrections.isEmpty || split != nil else { return nil }
                searchWord.alternatives += corrections.map { SearchWord.Alternative(terms: [$0], isPrefix: false) }
                if let split {
                    searchWord.alternatives.append(SearchWord.Alternative(terms: [split.0, split.1], isPrefix: isLast))
                }
                text.append(corrections.first ?? "\(split!.0) \(split!.1)")
                changed = true
            }
            words.append(searchWord)
        }
        return changed ? (words, text.joined(separator: " ")) : nil
    }

    /// The typed words with two neighbors joined into one, once for each pair whose joined
    /// text starts a word of the library: a name the library writes as one word and the user
    /// typed as two.
    private func joins(_ typed: [String]) throws -> [[String]] {
        guard typed.count > 1 else { return [] }
        let vocabulary = try vocabulary()
        return typed.indices.dropLast().compactMap { index in
            let joined = typed[index] + typed[index + 1]
            guard vocabulary.contains(joined, prefix: true) else { return nil }
            return Array(typed[..<index]) + [joined] + Array(typed[(index + 2)...])
        }
    }

    /// A song's label when some words matched only its album, album artist or composer, which
    /// its row doesn't show. The field with all those words wins, then one with some. A field's
    /// words include its Latin readings (v8 other names), and the shown ones the title's sort
    /// name, so a word matched by the title's reading gets no label.
    static func reason(
        _ words: [SearchWord], visible: [String], sortName: String? = nil, album: String?, albumArtist: String?,
        composer: String?, reader: LatinReader = LatinReader()
    ) -> SearchMatchReason? {
        func fieldWords(_ value: String) -> [String] { FuzzyMatch.words(value) + reader.spellings(of: value).joined() }
        let written = visible.flatMap(FuzzyMatch.words)
        var missing = words.filter { !$0.matches(written) }
        guard !missing.isEmpty else { return nil }
        let shown = visible.flatMap(fieldWords) + (sortName.map(fieldWords) ?? [])
        missing = missing.filter { !$0.matches(shown) }
        guard !missing.isEmpty else { return nil }
        let fields: [(String, (String) -> SearchMatchReason)] = [
            (album, { .album($0) }), (albumArtist, { .albumArtist($0) }), (composer, { .composer($0) }),
        ].compactMap { value, reason in value.flatMap { $0.isEmpty ? nil : ($0, reason) } }
        let fieldWordLists = fields.map { fieldWords($0.0) }
        for (index, (value, reason)) in fields.enumerated() where missing.allSatisfy({ $0.matches(fieldWordLists[index]) }) {
            return reason(value)
        }
        for (index, (value, reason)) in fields.enumerated() where missing.contains(where: { $0.matches(fieldWordLists[index]) }) {
            return reason(value)
        }
        return nil
    }

    /// The result whose name matches best: the whole name, then its start, then all words
    /// anywhere in it. A name's Latin reading (v8 other names) counts too, just below the same
    /// match of a name as written. Typo-pass results rank after every exact one; genre-labeled
    /// items and results matched only by other fields aren't Top Hits. Ties: artist, album,
    /// song, playlist, then section order. `joined` are the word lists of the join pass: a name
    /// may match one of them instead of `words`.
    static func topHit(
        _ results: LibrarySearchResults, words: [SearchWord], joined: [[SearchWord]] = [], corrected: Set<String>,
        reader: LatinReader = LatinReader()
    ) -> TopHit? {
        func base(_ nameWords: [String], _ words: [SearchWord]) -> Int? {
            if nameWords.count == words.count, zip(words, nameWords).allSatisfy({ $0.isExactly($1) }) { return 0 }
            if nameWords.count >= words.count, zip(words, nameWords).allSatisfy({ $0.matches([$1]) }) { return 1 }
            return words.allSatisfy({ $0.matches(nameWords) }) ? 2 : nil
        }
        /// Twice the base, plus one when only a reading matches that well.
        func score(_ name: String, id: String) -> Int? {
            guard results.reasons[id] == nil else { return nil }
            let lists = [words] + joined
            let nameWords = FuzzyMatch.words(name)
            let written = lists.compactMap { base(nameWords, $0) }.min().map { $0 * 2 }
            let spellings = reader.spellings(of: name)
            var read = lists.flatMap { list in spellings.compactMap { base($0, list) } }.min()
            // All words among the reading's forms, typed mixed ("tokyo yakou").
            let readingWords = Array(spellings.joined())
            if read == nil, !readingWords.isEmpty, lists.contains(where: { list in list.allSatisfy { $0.matches(readingWords) } }) {
                read = 2
            }
            guard let best = [written, read.map { $0 * 2 + 1 }].compactMap({ $0 }).min() else { return nil }
            return best + (corrected.contains(id) ? 6 : 0)
        }
        let window = 5
        var candidates: [(score: Int, kind: Int, position: Int, hit: TopHit)] = []
        for (position, artist) in results.artists.prefix(window).enumerated() {
            if let s = score(artist.name, id: artist.id) { candidates.append((s, 0, position, .artist(artist))) }
        }
        for (position, album) in results.albums.prefix(window).enumerated() {
            if let s = score(album.title, id: album.id) { candidates.append((s, 1, position, .album(album))) }
        }
        for (position, song) in results.songs.prefix(window).enumerated() {
            if let s = score(song.title, id: song.id) { candidates.append((s, 2, position, .song(song))) }
        }
        for (position, playlist) in results.playlists.prefix(window).enumerated() {
            if let s = score(playlist.name, id: playlist.id) { candidates.append((s, 3, position, .playlist(playlist))) }
        }
        return candidates.min { ($0.score, $0.kind, $0.position) < ($1.score, $1.kind, $1.position) }?.hit
    }
}
