import Foundation

/// A song of the saved library that may follow a seed song when autoplay goes on (Phase 38),
/// with the facts `AutoplayRule` ranks it by.
public struct AutoplayCandidate: Equatable, Sendable {
    public let track: Track
    /// The song's album shares at least one genre with the seed's album.
    public let sharesGenre: Bool
    /// The song's album shares an album artist with the seed's album; or, for a song without an
    /// album, its album artist or artist text equals the seed's (ignoring case).
    public let sharesArtist: Bool
    /// The song's own year, else its album's.
    public let year: Int?

    public init(track: Track, sharesGenre: Bool, sharesArtist: Bool, year: Int?) {
        self.track = track
        self.sharesGenre = sharesGenre
        self.sharesArtist = sharesArtist
        self.year = year
    }
}

/// What the candidate queries know about the seed song.
private struct AutoplaySeed {
    let id: String
    let albumID: String?
    let year: Int?
    /// The seed album's artists; for a seed without an album (or an album without artists) the
    /// artists whose name equals the seed's artist text, ignoring case.
    let artistIDs: [String]
    let genreIDs: [String]
    /// The seed's artist and album artist texts, folded (`fold`): what songs without an album match by.
    let texts: Set<String>

    func matchesText(artist: String, albumArtist: String?) -> Bool {
        texts.contains(Self.fold(artist)) || albumArtist.map { texts.contains(Self.fold($0)) } == true
    }

    /// How two artist texts are compared everywhere here: trimmed, lowercased (Unicode, unlike
    /// SQLite's NOCASE, which folds ASCII only).
    static func fold(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
}

/// One query of the candidate routes, with the values it binds.
private struct AutoplayStatement {
    enum Route: String { case artist, noAlbum = "no album", genre }

    let route: Route
    let sql: String
    let bindings: [SQLiteValue]
}

extension LibraryReader {
    /// Library songs related to `trackID`, at most `limit`: songs on albums that share an album
    /// artist with the seed's album (and songs without an album by the same artist text), then
    /// songs on albums that share a genre with it. Songs the server removed and the seed are never
    /// listed. When more fit than `limit`, the cut is the same every time and doesn't favour the
    /// start of the alphabet: artist songs first, each group in song ID order (IDs are hex, so
    /// effectively random). An unknown seed, or one with no album and no artist text, gives `[]`.
    ///
    /// The artist and genre routes start from `album_artist_artist` / `album_genre_genre` and reach
    /// the songs through `track_album`; songs without an album are read through the same index
    /// (`album_id IS NULL`). The song table is never scanned (`autoplayQueryPlans` shows it).
    ///
    /// A known limit, not fixed: when the seed's album artist is a catch-all (a compilations artist
    /// such as "Various Artists"), every song on that artist's albums counts as sharing the artist.
    public func autoplayCandidates(forSeed trackID: String, limit: Int) throws -> [AutoplayCandidate] {
        guard limit > 0, let seed = try autoplaySeed(trackID) else { return [] }
        let statements = autoplayStatements(for: seed, limit: limit)
        var result = try autoplayRows(statements.filter { $0.route != .genre }, seed: seed)
        result.sort { $0.track.id < $1.track.id }
        result = Array(result.prefix(limit))
        if result.count < limit {
            // Songs that also share an artist are artist songs only: the genre statement leaves them out itself.
            result += try autoplayRows(statements.filter { $0.route == .genre }, seed: seed, limit: limit - result.count)
        }
        return result
    }

    /// The same facts for the given song IDs (the server's suggestions): in the order given, each
    /// song once; unknown and removed IDs and the seed are left out. A song that shares nothing
    /// with the seed is still returned, with both facts false (so is every song if the seed isn't
    /// in the library).
    public func autoplayCandidates(ids: [String], forSeed trackID: String) throws -> [AutoplayCandidate] {
        var seen: Set<String> = [trackID]
        let wanted = ids.filter { seen.insert($0).inserted }
        guard !wanted.isEmpty else { return [] }
        let seed = try autoplaySeed(trackID)
        let genreIDs = seed?.genreIDs ?? []
        let artistIDs = seed?.artistIDs ?? []
        var found: [String: AutoplayCandidate] = [:]
        let chunkSize = 500
        for start in stride(from: 0, to: wanted.count, by: chunkSize) {
            var chunk = Array(wanted[start..<min(start + chunkSize, wanted.count)])
            // Always `chunkSize` values (the last ID repeated), so every chunk is the same statement
            // text and the connection prepares and keeps one statement, not one per remainder size.
            chunk += Array(repeating: chunk[chunk.count - 1], count: chunkSize - chunk.count)
            let genreFlag = genreIDs.isEmpty ? "0" : """
                EXISTS (SELECT 1 FROM album_genre g WHERE g.album_id = t.album_id AND g.genre_id IN (\(Self.marks(genreIDs.count))))
                """
            let artistFlag = artistIDs.isEmpty ? "0" : """
                EXISTS (SELECT 1 FROM album_artist a WHERE a.album_id = t.album_id AND a.artist_id IN (\(Self.marks(artistIDs.count))))
                """
            let rows = try connection.query("""
                SELECT \(Self.trackColumns(prefix: "t.")), coalesce(t.year, al.year), t.album_artist, \(genreFlag), \(artistFlag)
                FROM track t LEFT JOIN album al ON al.id = t.album_id
                WHERE t.id IN (\(Self.marks(chunk.count))) AND t.removed_at IS NULL
                """, (genreIDs + artistIDs + chunk).map(SQLiteValue.text)) { row -> AutoplayCandidate in
                let track = Self.track(row, from: 0)
                let byText = track.albumID == nil && (seed?.matchesText(artist: track.artistName, albumArtist: row.optionalText(13)) ?? false)
                return AutoplayCandidate(track: track, sharesGenre: row.int(14) != 0, sharesArtist: row.int(15) != 0 || byText,
                                         year: row.optionalInt(12))
            }
            for candidate in rows { found[candidate.track.id] = candidate }
        }
        return wanted.compactMap { found[$0] }
    }

    /// The seed's year: its own, else its album's.
    public func autoplaySeedYear(_ trackID: String) throws -> Int? {
        try autoplaySeed(trackID)?.year
    }

    /// `EXPLAIN QUERY PLAN` lines of every statement `autoplayCandidates(forSeed:limit:)` runs
    /// (for the tests: none may scan the song table).
    func autoplayQueryPlans(forSeed trackID: String, limit: Int) throws -> [(statement: String, lines: [String])] {
        guard let seed = try autoplaySeed(trackID) else { return [] }
        return try autoplayStatements(for: seed, limit: limit).map { statement in
            (statement.route.rawValue, try connection.query("EXPLAIN QUERY PLAN \(statement.sql)", statement.bindings) { $0.text(3) })
        }
    }

    // MARK: - Private

    private static func marks(_ count: Int) -> String { Array(repeating: "?", count: count).joined(separator: ",") }

    private func autoplaySeed(_ trackID: String) throws -> AutoplaySeed? {
        let rows = try connection.query("""
            SELECT t.album_id, t.artist_name, t.album_artist, coalesce(t.year, al.year)
            FROM track t LEFT JOIN album al ON al.id = t.album_id WHERE t.id = ?
            """, [.text(trackID)]) { ($0.optionalText(0), $0.text(1), $0.optionalText(2), $0.optionalInt(3)) }
        guard let (albumID, artistName, albumArtist, year) = rows.first else { return nil }
        let texts = Set([artistName, albumArtist].compactMap { $0 }.map(AutoplaySeed.fold).filter { !$0.isEmpty })
        var artistIDs: [String] = []
        var genreIDs: [String] = []
        if let albumID {
            artistIDs = try connection.query("SELECT artist_id FROM album_artist WHERE album_id = ? ORDER BY position",
                                             [.text(albumID)]) { $0.text(0) }
            genreIDs = try connection.query("SELECT genre_id FROM album_genre WHERE album_id = ? ORDER BY genre_id",
                                            [.text(albumID)]) { $0.text(0) }
        }
        if artistIDs.isEmpty, !texts.isEmpty {
            // No album to ask: the artists of that name, compared as the texts are (the artist table is
            // small; it is not the song table).
            artistIDs = try connection.query("SELECT id, name FROM artist ORDER BY id") { ($0.text(0), $0.text(1)) }
                .filter { texts.contains(AutoplaySeed.fold($0.1)) }.map(\.0)
        }
        return AutoplaySeed(id: trackID, albumID: albumID, year: year, artistIDs: artistIDs, genreIDs: genreIDs,
                            texts: texts)
    }

    private func autoplayStatements(for seed: AutoplaySeed, limit: Int) -> [AutoplayStatement] {
        var statements: [AutoplayStatement] = []
        let columns = Self.trackColumns(prefix: "t.")
        let genreMarks = Self.marks(seed.genreIDs.count)
        let artistMarks = Self.marks(seed.artistIDs.count)
        let genres = seed.genreIDs.map(SQLiteValue.text)
        let artists = seed.artistIDs.map(SQLiteValue.text)
        // CROSS JOIN fixes the order: the index of the route's table first, then the songs of each
        // album (`track_album`); otherwise the planner may walk every song in ID order.
        if !seed.artistIDs.isEmpty {
            let genreFlag = seed.genreIDs.isEmpty ? "0" : """
                EXISTS (SELECT 1 FROM album_genre g WHERE g.album_id = t.album_id AND g.genre_id IN (\(genreMarks)))
                """
            statements.append(AutoplayStatement(route: .artist, sql: """
                SELECT DISTINCT \(columns), coalesce(t.year, al.year), \(genreFlag), 1
                FROM album_artist a CROSS JOIN track t ON t.album_id = a.album_id LEFT JOIN album al ON al.id = t.album_id
                WHERE a.artist_id IN (\(artistMarks)) AND t.removed_at IS NULL AND t.id != ?
                ORDER BY t.id LIMIT ?
                """, bindings: genres + artists + [.text(seed.id), .int(limit)]))
        }
        if !seed.texts.isEmpty {
            statements.append(AutoplayStatement(route: .noAlbum, sql: """
                SELECT \(columns), t.year, 0, 1, t.album_artist FROM track t
                WHERE t.album_id IS NULL AND t.removed_at IS NULL AND t.id != ?
                """, bindings: [.text(seed.id)]))
        }
        if !seed.genreIDs.isEmpty {
            let notArtist = seed.artistIDs.isEmpty ? "" : """
                AND NOT EXISTS (SELECT 1 FROM album_artist a WHERE a.album_id = t.album_id AND a.artist_id IN (\(artistMarks)))
                """
            statements.append(AutoplayStatement(route: .genre, sql: """
                SELECT DISTINCT \(columns), coalesce(t.year, al.year), 1, 0
                FROM album_genre g CROSS JOIN track t ON t.album_id = g.album_id LEFT JOIN album al ON al.id = t.album_id
                WHERE g.genre_id IN (\(genreMarks)) AND t.removed_at IS NULL AND t.id != ? \(notArtist)
                ORDER BY t.id LIMIT ?
                """, bindings: genres + [.text(seed.id)] + artists + [.int(limit)]))
        }
        return statements
    }

    /// Runs the statements, each song once. A statement's columns after the 12 song columns: year,
    /// shares genre, shares artist, and (the songs-without-an-album statement) the album artist
    /// text, which must equal one of the seed's texts. `limit` cuts the result (the statements are
    /// already ordered by song ID).
    private func autoplayRows(_ statements: [AutoplayStatement], seed: AutoplaySeed, limit: Int? = nil) throws -> [AutoplayCandidate] {
        var result: [AutoplayCandidate] = []
        var seen = Set<String>()
        for statement in statements {
            let byText = statement.route == .noAlbum
            let rows = try connection.query(statement.sql, statement.bindings) { row -> (AutoplayCandidate, String?) in
                (AutoplayCandidate(track: Self.track(row, from: 0), sharesGenre: row.int(13) != 0, sharesArtist: row.int(14) != 0,
                                   year: row.optionalInt(12)), byText ? row.optionalText(15) : nil)
            }
            for (candidate, albumArtist) in rows where seen.insert(candidate.track.id).inserted {
                if byText, !seed.matchesText(artist: candidate.track.artistName, albumArtist: albumArtist) { continue }
                result.append(candidate)
            }
        }
        return limit.map { Array(result.prefix($0)) } ?? result
    }
}
