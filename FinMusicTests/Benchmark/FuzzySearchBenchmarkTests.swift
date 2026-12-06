import Foundation
import JellyfinMusicCore
import Testing
import UIKit

/// Phase 16 typo-tolerance options at benchmark scale (opt-in, `FINMUSIC_BENCHMARK=fuzzy`).
/// The synthetic library is synced into a real `LibraryStore`; each option then builds what
/// it needs on its own connection and answers the same mistyped queries, keystroke by
/// keystroke, after the shipping prefix pass. Run once with the standard vocabulary (3,000
/// words) and once with 30,000, closer to a real 50k-song library.
///
/// - A: an FTS5 trigram index of folded names, candidates by shared trigrams, then re-ranked.
/// - B: the FTS5 vocabulary (`fts5vocab`, no new index), bounded edit distance per word in
///   memory, then the corrected words go through the normal FTS5 search.
/// - C: like B, but candidate words come from a precomputed deletion dictionary (SymSpell).
@Suite("Fuzzy search benchmark", .serialized)
@MainActor
struct FuzzySearchBenchmarkTests {
    @Test(.enabled(if: BenchmarkSelection.candidates.contains("fuzzy"), "FINMUSIC_BENCHMARK doesn't include fuzzy"))
    func fuzzyOptions() async throws {
        var lines: [String] = []
        let device = UIDevice.current
        lines.append("on \(device.model) iOS \(device.systemVersion), SQLite \(FuzzyBench.sqliteVersion())")
        for vocabulary in [3_000, 30_000] {
            lines += try await run(vocabulary: vocabulary).map { "[vocabulary \(vocabulary)] \($0)" }
        }
        let text = lines.map { "BENCH: Fuzzy: \($0)" }.joined(separator: "\n")
        print(text)
        Attachment.record(text, named: "benchmark-fuzzy.txt")
    }

    private func run(vocabulary: Int) async throws -> [String] {
        let base = FileManager.default.temporaryDirectory.appending(path: "fuzzy-benchmark-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: base) }
        let clock = ContinuousClock()
        var lines: [String] = []
        let library = BenchmarkLibrary(vocabularyCount: vocabulary)
        let scope = LibraryScope(serverID: "benchmark", userID: "benchmark")
        let location = LibraryLocation(baseDirectory: base)
        let store = try LibraryStore.open(scope, in: location)
        var start = clock.now
        _ = await LibrarySync(store: store).sync(.full, client: SyntheticLibraryClient(library))
        lines.append("full sync of \(library.tracks.count) songs: \(BenchmarkReport.ms(clock.now - start))")
        let url = location.databaseURL(for: scope)
        let sizeBefore = FuzzyBench.fileSize(url)

        let queries = FuzzyQueries(library)
        // The shipping prefix pass on the same keystrokes: its cost is paid before any fallback.
        var prefixTimes: [Duration] = []
        var prefixEmpty = 0
        for query in queries.keystrokes {
            let begin = clock.now
            let found = try await store.reader.search(query.text)
            prefixTimes.append(clock.now - begin)
            if found.isEmpty { prefixEmpty += 1 }
        }
        lines.append("prefix pass on \(queries.keystrokes.count) keystrokes of \(queries.targets.count) mistyped names: \(BenchmarkReport.percentiles(prefixTimes)); empty \(prefixEmpty)")

        for option in FuzzyBench.Option.allCases {
            let bench = try FuzzyBench(url: url)
            let memoryBefore = Memory.footprintMB()
            start = clock.now
            let built = try await bench.prepare(option)
            let buildTime = clock.now - start
            let memory = Memory.footprintMB() - memoryBefore
            let size = FuzzyBench.fileSize(url) - sizeBefore
            var times: [Duration] = []
            for query in queries.keystrokes {
                let begin = clock.now
                _ = try await bench.search(option, query.text, lastWordIsPrefix: true)
                times.append(clock.now - begin)
            }
            var found = 0
            var fullTimes: [Duration] = []
            for target in queries.targets {
                let begin = clock.now
                let ids = try await bench.search(option, target.typed, lastWordIsPrefix: false)
                fullTimes.append(clock.now - begin)
                if ids.contains(target.id) { found += 1 }
            }
            lines.append("\(option.rawValue): build \(BenchmarkReport.ms(buildTime)) (\(built)); memory +\(String(format: "%.1f", memory)) MB; database +\(String(format: "%.1f", Double(size) / 1_048_576)) MB")
            lines.append("\(option.rawValue): fallback per keystroke \(BenchmarkReport.percentiles(times)); whole mistyped name \(BenchmarkReport.percentiles(fullTimes)); target found \(found)/\(queries.targets.count)")
            try await bench.drop(option)
        }
        return lines
    }
}

/// Mistyped names from the synthetic library: one typo (substitution, transposition,
/// deletion, insertion, in turn) in the longest word of a song title, artist or album.
struct FuzzyQueries {
    struct Target {
        let id: String
        let typed: String
    }

    struct Keystroke {
        let text: String
    }

    let targets: [Target]
    let keystrokes: [Keystroke]

    init(_ library: BenchmarkLibrary, count: Int = 30) {
        var targets: [Target] = []
        var index = 0
        while targets.count < count {
            let (id, name): (String, String)
            switch index % 3 {
            case 0: (id, name) = (library.tracks[index * 1_601 % library.tracks.count].id, library.tracks[index * 1_601 % library.tracks.count].title)
            case 1: (id, name) = (library.artists[index * 61 % library.artists.count].id, library.artists[index * 61 % library.artists.count].name)
            default: (id, name) = (library.albums[index * 157 % library.albums.count].id, library.albums[index * 157 % library.albums.count].title)
            }
            index += 1
            var words = name.split(separator: " ").map(String.init)
            guard let longest = words.indices.max(by: { words[$0].count < words[$1].count }), words[longest].count >= 5 else {
                continue
            }
            words[longest] = Self.typo(words[longest], kind: targets.count % 4)
            targets.append(Target(id: id, typed: words.joined(separator: " ")))
        }
        self.targets = targets
        // As-you-type: every prefix of the first 12 mistyped names from 3 characters on.
        keystrokes = targets.prefix(12).flatMap { target in
            (3...target.typed.count).map { Keystroke(text: String(target.typed.prefix($0))) }
        }
    }

    static func typo(_ word: String, kind: Int) -> String {
        var letters = Array(word)
        let middle = letters.count / 2
        switch kind {
        case 0: letters[middle] = letters[middle] == "x" ? "y" : "x"
        case 1: letters.swapAt(middle, middle - 1)
        case 2: letters.remove(at: middle)
        default: letters.insert("q", at: middle)
        }
        return String(letters)
    }
}

/// The three options on one connection to the synced database.
actor FuzzyBench {
    enum Option: String, CaseIterable, Sendable {
        case trigram = "A trigram index"
        case vocabulary = "B vocabulary + edit distance"
        case symspell = "C vocabulary + deletion dictionary"
    }

    private let connection: SQLiteConnection
    /// Folded words of the FTS5 indexes, sorted, with how many rows contain them.
    private var terms: [[UInt32]] = []
    private var termStrings: [String] = []
    private var termsByLength: [Int: [Int]] = [:]
    private var deletions: [String: [Int32]] = [:]

    init(url: URL) throws {
        connection = try SQLiteConnection(url: url)
    }

    static func sqliteVersion() -> String {
        (try? SQLiteConnection(url: nil).query("SELECT sqlite_version()") { $0.text(0) }.first) ?? "?"
    }

    static func fileSize(_ url: URL) -> Int {
        ["", "-wal"].reduce(0) { total, suffix in
            let path = url.path(percentEncoded: false) + suffix
            return total + ((try? FileManager.default.attributesOfItem(atPath: path)[.size] as? Int) ?? 0)
        }
    }

    static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    static func words(_ text: String) -> [String] {
        fold(text).split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    /// Edits allowed for a word of this length.
    static func limit(_ length: Int) -> Int {
        length < 4 ? 0 : length < 7 ? 1 : 2
    }

    // MARK: Build

    func prepare(_ option: Option) throws -> String {
        switch option {
        case .trigram:
            try connection.execute("""
                CREATE VIRTUAL TABLE fuzzy_tri USING fts5(text, content='', detail='none', tokenize='trigram');
                """)
            try connection.transaction {
                try connection.execute("""
                    INSERT INTO fuzzy_tri(rowid, text) SELECT 3000000000 + rowid, title || ' ' || artist_name || ' ' || coalesce(album_title, '') FROM track;
                    INSERT INTO fuzzy_tri(rowid, text) SELECT 2000000000 + rowid, title || ' ' || artist_name FROM album;
                    INSERT INTO fuzzy_tri(rowid, text) SELECT 1000000000 + rowid, name FROM artist;
                    """)
            }
            // SQLite folds case in trigram tables; diacritics only from 3.45 (`remove_diacritics`),
            // so names are re-checked folded in Swift below.
            return "\(try connection.scalar("SELECT count(*) FROM track") + (try connection.scalar("SELECT count(*) FROM album")) + (try connection.scalar("SELECT count(*) FROM artist"))) rows"
        case .vocabulary, .symspell:
            try loadTerms()
            if option == .symspell {
                deletions = [:]
                for (index, term) in termStrings.enumerated() {
                    for deletion in Self.deletions(of: term, upTo: Self.limit(term.count)) {
                        deletions[deletion, default: []].append(Int32(index))
                    }
                }
                return "\(terms.count) words, \(deletions.count) deletion keys"
            }
            return "\(terms.count) words"
        }
    }

    func drop(_ option: Option) throws {
        if option == .trigram {
            try connection.execute("DROP TABLE fuzzy_tri")
        }
        deletions = [:]
    }

    private func loadTerms() throws {
        var all = Set<String>()
        for table in ["track_fts", "album_fts", "artist_fts", "playlist_fts"] {
            try connection.execute("CREATE VIRTUAL TABLE IF NOT EXISTS temp.\(table)_vocab USING fts5vocab(main, \(table), row)")
            for term in try connection.query("SELECT term FROM temp.\(table)_vocab", row: { $0.text(0) }) {
                all.insert(term)
            }
        }
        termStrings = all.sorted()
        terms = termStrings.map { $0.unicodeScalars.map(\.value) }
        termsByLength = [:]
        for (index, term) in terms.enumerated() {
            termsByLength[term.count, default: []].append(index)
        }
    }

    static func deletions(of word: String, upTo limit: Int) -> Set<String> {
        var result: Set<String> = [word]
        var frontier: Set<String> = [word]
        for _ in 0..<limit {
            var next = Set<String>()
            for item in frontier where item.count > 1 {
                let letters = Array(item)
                for index in letters.indices {
                    var copy = letters
                    copy.remove(at: index)
                    next.insert(String(copy))
                }
            }
            result.formUnion(next)
            frontier = next
        }
        return result
    }

    // MARK: Search

    /// IDs of matching songs, albums and artists (up to 50 / 20 / 20), best first.
    func search(_ option: Option, _ text: String, lastWordIsPrefix: Bool) throws -> [String] {
        switch option {
        case .trigram: return try trigramSearch(text)
        case .vocabulary, .symspell: return try correctedSearch(option, text, lastWordIsPrefix: lastWordIsPrefix)
        }
    }

    private func trigramSearch(_ text: String) throws -> [String] {
        let words = Self.words(text)
        let grams = Set(words.flatMap { word -> [String] in
            let letters = Array(word)
            guard letters.count >= 3 else { return [] }
            return (0...(letters.count - 3)).map { String(letters[$0..<$0 + 3]) }
        })
        guard !grams.isEmpty else { return [] }
        let match = grams.map { "\"\($0.replacingOccurrences(of: "\"", with: "\"\""))\"" }.joined(separator: " OR ")
        let candidates = try connection.query(
            "SELECT rowid FROM fuzzy_tri WHERE fuzzy_tri MATCH ? ORDER BY rank LIMIT 300", [.text(match)]
        ) { $0.int(0) }
        // Re-rank: every typed word must be within its edit limit of a word of the name.
        var scored: [(id: String, score: Int)] = []
        for rowid in candidates {
            let (table, id, name): (Int, String, String)
            switch rowid / 1_000_000_000 {
            case 3:
                (table, id, name) = try connection.query("SELECT 3, id, title || ' ' || artist_name || ' ' || coalesce(album_title, '') FROM track WHERE rowid = ?", [.int(rowid - 3_000_000_000)]) { ($0.int(0), $0.text(1), $0.text(2)) }.first ?? (0, "", "")
            case 2:
                (table, id, name) = try connection.query("SELECT 2, id, title || ' ' || artist_name FROM album WHERE rowid = ?", [.int(rowid - 2_000_000_000)]) { ($0.int(0), $0.text(1), $0.text(2)) }.first ?? (0, "", "")
            default:
                (table, id, name) = try connection.query("SELECT 1, id, name FROM artist WHERE rowid = ?", [.int(rowid - 1_000_000_000)]) { ($0.int(0), $0.text(1), $0.text(2)) }.first ?? (0, "", "")
            }
            _ = table
            let nameWords = Self.words(name).map { $0.unicodeScalars.map(\.value) }
            var total = 0
            var matched = true
            for word in words {
                let scalars = word.unicodeScalars.map(\.value)
                let limit = Self.limit(scalars.count)
                let best = nameWords.compactMap { Self.distance(scalars, $0, limit: limit, prefix: true) }.min()
                guard let best else { matched = false; break }
                total += best
            }
            if matched { scored.append((id, total)) }
        }
        return scored.sorted { $0.score < $1.score }.map(\.id)
    }

    private func correctedSearch(_ option: Option, _ text: String, lastWordIsPrefix: Bool) throws -> [String] {
        let words = Self.words(text)
        guard !words.isEmpty else { return [] }
        var groups: [String] = []
        for (position, word) in words.enumerated() {
            let prefix = lastWordIsPrefix && position == words.count - 1
            var alternatives = ["\"\(word)\"" + (prefix ? "*" : "")]
            if !hasTerm(word, prefix: prefix) {
                alternatives += corrections(option, word, prefix: prefix).prefix(12).map { "\"\($0)\"" }
            }
            groups.append(alternatives.count == 1 ? alternatives[0] : "(" + alternatives.joined(separator: " OR ") + ")")
        }
        let match = groups.joined(separator: " AND ")
        var ids = try connection.query("""
            SELECT t.id FROM track_fts JOIN track t ON t.rowid = track_fts.rowid
            WHERE track_fts MATCH ? AND t.removed_at IS NULL ORDER BY rank LIMIT 50
            """, [.text(match)]) { $0.text(0) }
        ids += try connection.query("""
            SELECT a.id FROM album_fts JOIN album a ON a.rowid = album_fts.rowid WHERE album_fts MATCH ? ORDER BY rank LIMIT 20
            """, [.text(match)]) { $0.text(0) }
        ids += try connection.query("""
            SELECT a.id FROM artist_fts JOIN artist a ON a.rowid = artist_fts.rowid WHERE artist_fts MATCH ? ORDER BY rank LIMIT 20
            """, [.text(match)]) { $0.text(0) }
        return ids
    }

    /// Whether the index has `word` (or, for a prefix, a word starting with it).
    private func hasTerm(_ word: String, prefix: Bool) -> Bool {
        var low = 0
        var high = termStrings.count
        while low < high {
            let mid = (low + high) / 2
            if termStrings[mid] < word { low = mid + 1 } else { high = mid }
        }
        guard low < termStrings.count else { return false }
        return prefix ? termStrings[low].hasPrefix(word) : termStrings[low] == word
    }

    /// Index words within the edit limit, closest first.
    private func corrections(_ option: Option, _ word: String, prefix: Bool) -> [String] {
        let scalars = word.unicodeScalars.map(\.value)
        let limit = Self.limit(scalars.count)
        guard limit > 0 else { return [] }
        var found: [(Int, Int)] = []
        switch option {
        case .symspell:
            var seen = Set<Int32>()
            for deletion in Self.deletions(of: word, upTo: limit) {
                for index in deletions[deletion] ?? [] where seen.insert(index).inserted {
                    if let d = Self.distance(scalars, terms[Int(index)], limit: limit, prefix: false) {
                        found.append((d, Int(index)))
                    }
                }
            }
        default:
            let lengths = prefix ? Array((scalars.count - limit)...(scalars.count + 40)) : Array((scalars.count - limit)...(scalars.count + limit))
            for length in lengths {
                for index in termsByLength[length] ?? [] {
                    if let d = Self.distance(scalars, terms[index], limit: limit, prefix: prefix) {
                        found.append((d, index))
                    }
                }
            }
        }
        return found.sorted { $0 < $1 }.map { termStrings[$0.1] }
    }

    /// Optimal string alignment distance (adjacent transpositions count as one edit), or nil
    /// when it is over `limit`. With `prefix`, `b` may go on after the match.
    static func distance(_ a: [UInt32], _ b: [UInt32], limit: Int, prefix: Bool) -> Int? {
        let n = a.count
        let m = prefix ? min(b.count, n + limit) : b.count
        if !prefix, abs(n - m) > limit { return nil }
        if m < n - limit { return nil }
        if n == 0 { return m <= limit ? m : nil }
        var before = [Int](repeating: 0, count: m + 1)
        var previous = Array(0...m)
        var current = [Int](repeating: 0, count: m + 1)
        for i in 1...n {
            current[0] = i
            var rowMin = i
            if m > 0 {
                for j in 1...m {
                    let cost = a[i - 1] == b[j - 1] ? 0 : 1
                    var value = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + cost)
                    if i > 1, j > 1, a[i - 1] == b[j - 2], a[i - 2] == b[j - 1] {
                        value = min(value, before[j - 2] + 1)
                    }
                    current[j] = value
                    rowMin = min(rowMin, value)
                }
            }
            if rowMin > limit { return nil }
            (before, previous, current) = (previous, current, before)
        }
        let result = prefix ? previous.min()! : previous[m]
        return result <= limit ? result : nil
    }
}
