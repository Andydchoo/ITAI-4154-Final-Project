import Foundation

/// A read-only connection to one library database. WAL lets it read while the writer is in
/// a sync transaction, so queries never wait for sync and never run on the main actor.
/// Songs the server removed but the user retained are hidden everywhere here.
public actor LibraryReader {
    let connection: SQLiteConnection
    /// Typo-correction words, with the writer's `searchRevision` they were read at; they are
    /// read again when a name changed.
    private var vocabularyCache: (revision: String?, vocabulary: SearchVocabulary)?

    /// The search indexes that typo correction reads words from.
    static let vocabularyTables = ["track_fts", "album_fts", "artist_fts", "playlist_fts"]

    init(url: URL) throws {
        connection = try SQLiteConnection(url: url)
        // Read-only views of the FTS5 indexes' words, on this connection only (before
        // query_only, which also refuses temporary tables).
        for table in Self.vocabularyTables {
            try connection.execute("CREATE VIRTUAL TABLE IF NOT EXISTS temp.\(table)_vocab USING fts5vocab(main, \(table), row)")
        }
        try connection.execute("PRAGMA query_only = 1")
    }

    /// Reads the typo-correction words now if names changed, so a keystroke doesn't wait for
    /// it (30–50 ms at 50,000 songs). Called when a library opens and after a sync.
    public func prepareSearch() throws {
        _ = try vocabulary()
    }

    func vocabulary() throws -> SearchVocabulary {
        let revision = try connection.query("SELECT value FROM meta WHERE key = 'searchRevision'") { $0.text(0) }.first
        if let vocabularyCache, vocabularyCache.revision == revision { return vocabularyCache.vocabulary }
        var terms: [String: Int] = [:]
        for table in Self.vocabularyTables {
            for (term, documents) in try connection.query("SELECT term, doc FROM temp.\(table)_vocab", row: { ($0.text(0), $0.int(1)) }) {
                terms[term, default: 0] += documents
            }
        }
        let genres = try connection.query("SELECT id, name FROM genre") {
            SearchVocabulary.GenreName(id: $0.text(0), name: $0.text(1), words: FuzzyMatch.words($0.text(1)))
        }
        let vocabulary = SearchVocabulary(terms: terms, genres: genres)
        vocabularyCache = (revision, vocabulary)
        return vocabulary
    }

    public func counts() throws -> LibraryCounts {
        LibraryCounts(
            artists: try connection.scalar("SELECT count(*) FROM artist"),
            albums: try connection.scalar("SELECT count(*) FROM album"),
            songs: try connection.scalar("SELECT count(*) FROM track WHERE removed_at IS NULL"),
            playlists: try connection.scalar("SELECT count(*) FROM playlist"),
            genres: try connection.scalar("SELECT count(*) FROM genre")
        )
    }

    // MARK: - Browsing (paged where lists can be long)

    /// The name order of artists, albums and playlists. The direction applies to both parts,
    /// so Z to A is the exact reverse of A to Z (ties included: pages never overlap) and
    /// SQLite reads the `*_sort` index backwards instead of sorting.
    static func nameOrderClause(_ direction: ListDirection) -> String {
        direction == .ascending ? "sort_name COLLATE NOCASE, id" : "sort_name COLLATE NOCASE DESC, id DESC"
    }

    public func artists(offset: Int, limit: Int, direction: ListDirection = .ascending) throws -> [Artist] {
        try connection.query("""
            SELECT id, name, image_tag FROM artist ORDER BY \(Self.nameOrderClause(direction)) LIMIT ? OFFSET ?
            """, [.int(limit), .int(offset)], row: Self.artist)
    }

    public func albums(offset: Int, limit: Int, direction: ListDirection = .ascending) throws -> [Album] {
        try connection.query("""
            SELECT \(Self.albumColumns) FROM album ORDER BY \(Self.nameOrderClause(direction)) LIMIT ? OFFSET ?
            """, [.int(limit), .int(offset)], row: Self.album)
    }

    /// Only the title order has an index. The others sort in SQLite: about 40 ms for a page
    /// deep in 50,000 songs on an M1 Mac (2026-10-27), off the main actor.
    public func songs(offset: Int, limit: Int, order: SongOrder = SongOrder()) throws -> [Track] {
        try connection.query("""
            SELECT \(Self.trackColumns) FROM track WHERE removed_at IS NULL
            ORDER BY \(Self.orderClause(order)) LIMIT ? OFFSET ?
            """, [.int(limit), .int(offset)], row: Self.track)
    }

    /// Only the chosen field follows the direction; ties use album/track order, then title.
    /// Songs without the field's value (no album, length or date) come last either way.
    static func orderClause(_ order: SongOrder) -> String {
        let direction = order.ascending ? "ASC" : "DESC"
        let title = "sort_name COLLATE NOCASE, id"
        let albumOrder = "album_id, coalesce(disc_number, 1), track_number IS NULL, track_number, \(title)"
        switch order.field {
        case .title:
            return "sort_name COLLATE NOCASE \(direction), id \(direction)"
        case .artist:
            return "artist_name COLLATE NOCASE \(direction), album_title COLLATE NOCASE, \(albumOrder)"
        case .album:
            return "album_title IS NULL, album_title COLLATE NOCASE \(direction), \(albumOrder)"
        case .length:
            return "duration IS NULL, duration \(direction), \(title)"
        case .dateAdded:
            return "date_added IS NULL, date_added \(direction), \(title)"
        }
    }

    public func playlists(direction: ListDirection = .ascending) throws -> [Playlist] {
        try playlistsWithSortNames(direction: direction).map(\.playlist)
    }

    /// The playlists in name order, each with the name it is sorted by.
    func playlistsWithSortNames(direction: ListDirection) throws -> [(playlist: Playlist, sortName: String)] {
        try connection.query(
            "SELECT id, name, track_count, image_tag, sort_name FROM playlist ORDER BY \(Self.nameOrderClause(direction))"
        ) { (playlist: Self.playlist($0), sortName: $0.text(4)) }
    }

    public func genres() throws -> [Genre] {
        try connection.query("""
            SELECT g.id, g.name, (SELECT count(*) FROM album_genre l JOIN album a ON a.id = l.album_id
                                  WHERE l.genre_id = g.id)
            FROM genre g ORDER BY g.sort_name COLLATE NOCASE, g.id
            """) { Genre(id: $0.text(0), name: $0.text(1), albumCount: $0.int(2)) }
    }

    /// Newest first; albums without a date last.
    public func recentlyAdded(limit: Int) throws -> [Album] {
        try connection.query("""
            SELECT \(Self.albumColumns) FROM album ORDER BY date_added IS NULL, date_added DESC, id LIMIT ?
            """, [.int(limit)], row: Self.album)
    }

    public func album(id: String) throws -> Album? {
        try connection.query("SELECT \(Self.albumColumns) FROM album WHERE id = ?", [.text(id)], row: Self.album).first
    }

    /// Albums where the artist is an album artist, oldest first.
    public func albums(byArtist artistID: String) throws -> [Album] {
        try connection.query("""
            SELECT \(Self.albumColumns) FROM album JOIN album_artist l ON l.album_id = album.id
            WHERE l.artist_id = ? ORDER BY album.year IS NULL, album.year, album.sort_name COLLATE NOCASE
            """, [.text(artistID)], row: Self.album)
    }

    public func albums(inGenre genreID: String) throws -> [Album] {
        try connection.query("""
            SELECT \(Self.albumColumns) FROM album JOIN album_genre l ON l.album_id = album.id
            WHERE l.genre_id = ? ORDER BY album.sort_name COLLATE NOCASE, album.id
            """, [.text(genreID)], row: Self.album)
    }

    /// Disc, then track order; songs without numbers last.
    public func songs(inAlbum albumID: String) throws -> [Track] {
        try connection.query("""
            SELECT \(Self.trackColumns) FROM track WHERE album_id = ? AND removed_at IS NULL
            ORDER BY coalesce(disc_number, 1), track_number IS NULL, track_number, sort_name COLLATE NOCASE
            """, [.text(albumID)], row: Self.track)
    }

    /// Playlist order. Entries whose song isn't in the local library are left out.
    public func entries(inPlaylist playlistID: String) throws -> [PlaylistEntry] {
        try connection.query("""
            SELECT e.entry_id, \(Self.trackColumns(prefix: "t.")) FROM playlist_entry e JOIN track t ON t.id = e.track_id
            WHERE e.playlist_id = ? AND t.removed_at IS NULL ORDER BY e.position
            """, [.text(playlistID)]) { row in
            PlaylistEntry(id: row.text(0), track: Self.track(row, from: 1))
        }
    }

    // MARK: - Search

    /// Most recent first.
    public func recentSearches() throws -> [RecentSearch] {
        try connection.query("SELECT text, used_at FROM recent_search ORDER BY used_at DESC") {
            RecentSearch(text: $0.text(0), date: Date(timeIntervalSince1970: $0.double(1)))
        }
    }

    // MARK: - Row mapping

    static let albumColumns = albumColumns(prefix: "album.")
    static let trackColumns = trackColumns(prefix: "")

    static func albumColumns(prefix p: String) -> String {
        """
        \(p)id, \(p)title, \(p)artist_name,
        (SELECT artist_id FROM album_artist WHERE album_id = \(p)id ORDER BY position LIMIT 1),
        \(p)year, \(p)track_count, \(p)date_added, \(p)image_tag
        """
    }

    static func trackColumns(prefix p: String) -> String {
        """
        \(p)id, \(p)title, \(p)artist_name, \(p)album_id, \(p)album_title, \(p)track_number, \(p)disc_number, \
        \(p)duration, \(p)image_tag, \(p)container, \(p)normalization_gain, \(p)album_normalization_gain
        """
    }

    static func artist(_ row: SQLiteStatement) -> Artist {
        Artist(id: row.text(0), name: row.text(1), imageTag: row.optionalText(2))
    }

    static func album(_ row: SQLiteStatement) -> Album {
        Album(
            id: row.text(0), title: row.text(1), artistName: row.text(2), artistID: row.optionalText(3),
            year: row.optionalInt(4), trackCount: row.optionalInt(5),
            dateAdded: row.optionalDouble(6).map(Date.init(timeIntervalSince1970:)), imageTag: row.optionalText(7)
        )
    }

    static func track(_ row: SQLiteStatement) -> Track {
        track(row, from: 0)
    }

    static func track(_ row: SQLiteStatement, from c: Int32) -> Track {
        Track(
            id: row.text(c), title: row.text(c + 1), artistName: row.text(c + 2), albumID: row.optionalText(c + 3),
            albumTitle: row.optionalText(c + 4), trackNumber: row.optionalInt(c + 5), discNumber: row.optionalInt(c + 6),
            duration: row.optionalDouble(c + 7).map { Duration.milliseconds(Int64(($0 * 1_000).rounded())) },
            imageTag: row.optionalText(c + 8), container: row.optionalText(c + 9),
            normalizationGain: row.optionalDouble(c + 10), albumNormalizationGain: row.optionalDouble(c + 11)
        )
    }

    static func playlist(_ row: SQLiteStatement) -> Playlist {
        Playlist(id: row.text(0), name: row.text(1), trackCount: row.optionalInt(2), imageTag: row.optionalText(3))
    }
}
