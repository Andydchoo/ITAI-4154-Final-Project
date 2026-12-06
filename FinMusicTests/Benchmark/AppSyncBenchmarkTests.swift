import Foundation
@testable import JellyfinMusicCore
import Testing
import UIKit

/// The shipping sync path at benchmark scale (opt-in, `FINMUSIC_BENCHMARK=app`): the real
/// `LibraryModel` and `LibrarySync` against a synthetic server of ~50k songs, while a
/// main-actor heartbeat measures how long the main thread is ever blocked.
@Suite("App sync benchmark", .serialized)
@MainActor
struct AppSyncBenchmarkTests {
    @Test(.enabled(if: BenchmarkSelection.candidates.contains("app"), "FINMUSIC_BENCHMARK doesn't include app"))
    func syncFiftyThousandSongs() async throws {
        let base = FileManager.default.temporaryDirectory.appending(path: "app-sync-benchmark-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: base) }
        let library = BenchmarkLibrary()
        let source = SyntheticSource(client: SyntheticLibraryClient(library))
        let model = LibraryModel(source: source, location: LibraryLocation(baseDirectory: base))
        let clock = ContinuousClock()
        var lines: [String] = []
        let device = UIDevice.current
        lines.append("real LibraryModel + LibrarySync on \(device.model) iOS \(device.systemVersion), page size 500")

        let heartbeat = Heartbeat()

        // Control: the sync engine alone (no LibraryModel, no main-actor observer).
        let engineStore = try LibraryStore.open(LibraryScope(serverID: "control", userID: "control"),
                                                in: LibraryLocation(baseDirectory: base.appending(path: "control")))
        heartbeat.start()
        var start = clock.now
        _ = await LibrarySync(store: engineStore).sync(.full, client: source.client)
        lines.append("control, engine only: full sync \(BenchmarkReport.ms(clock.now - start)); longest main-actor gap \(BenchmarkReport.ms(heartbeat.takeMaxGap())); gaps > 16 ms: \(heartbeat.longGaps.map { "\(BenchmarkReport.ms($0.gap)) at +\(BenchmarkReport.ms($0.at))" })")
        heartbeat.stop()
        heartbeat.start()
        let startMemory = Memory.footprintMB()

        start = clock.now
        await model.activate()  // first sync is always full
        let fullTime = clock.now - start
        let fullStall = heartbeat.takeMaxGap()
        #expect(model.counts.songs == library.tracks.count)
        #expect(model.syncStatus == .succeeded)
        lines.append("heartbeat started; first sync began at +0 ms")
        lines.append("first (full) sync incl. opening the store: \(BenchmarkReport.ms(fullTime)); counts \(model.counts.artists)/\(model.counts.albums)/\(model.counts.songs)")
        lines.append("longest main-actor stall during full sync: \(BenchmarkReport.ms(fullStall)) (heartbeat every 5 ms)")

        start = clock.now
        await model.activate()  // launch sync: incremental, nothing changed
        let incrementalTime = clock.now - start
        let incrementalStall = heartbeat.takeMaxGap()
        #expect(model.lastReport?.mode == .incremental && model.lastReport?.changed == 0)
        lines.append("launch (incremental) sync, nothing changed: \(BenchmarkReport.ms(incrementalTime)); longest stall \(BenchmarkReport.ms(incrementalStall))")

        start = clock.now
        await model.refresh()  // pull-to-refresh: full listing, unchanged data
        lines.append("pull-to-refresh (full) sync, nothing changed: \(BenchmarkReport.ms(clock.now - start)); longest stall \(BenchmarkReport.ms(heartbeat.takeMaxGap()))")

        var searchTimes: [Duration] = []
        for query in library.typedQueries {
            let begin = clock.now
            _ = await model.search(query)
            searchTimes.append(clock.now - begin)
        }
        lines.append("search via LibraryModel per keystroke: \(BenchmarkReport.percentiles(searchTimes))")
        let slowest = zip(library.typedQueries, searchTimes).sorted { $0.1 > $1.1 }.prefix(3)
        lines.append("slowest keystrokes: " + slowest.map { "\"\($0.0)\" \(BenchmarkReport.ms($0.1))" }.joined(separator: ", "))

        // Phase 16: mistyped names, keystroke by keystroke (prefix pass, then the typo pass
        // when it finds fewer than 5 names), and whole.
        let typos = FuzzyQueries(library)
        var typoTimes: [Duration] = []
        for query in typos.keystrokes {
            let begin = clock.now
            _ = await model.search(query.text)
            typoTimes.append(clock.now - begin)
        }
        var found = 0
        var corrected = 0
        for target in typos.targets {
            let results = await model.search(target.typed)
            let ids = results.songs.map(\.id) + results.albums.map(\.id) + results.artists.map(\.id)
            if ids.contains(target.id) { found += 1 }
            if results.correctedText != nil { corrected += 1 }
        }
        lines.append("typo keystrokes via LibraryModel (\(typos.keystrokes.count) of \(typos.targets.prefix(12).count) mistyped names): \(BenchmarkReport.percentiles(typoTimes)); whole mistyped names found \(found)/\(typos.targets.count), with \"Showing results for\" \(corrected)")

        // Saved lyrics: 2,000 songs with 40 lines each, then the typed keystrokes again.
        let scope = try #require(model.scope)
        let store = try await Task.detached { try LibraryStore.open(scope, in: LibraryLocation(baseDirectory: base)) }.value
        // Built off the main actor, so the heartbeat measures only the app's work.
        let entries = await Task.detached {
            (0..<2_000).map { index -> LyricsIndexEntry in
                let lines = (0..<40).map { line in library.tracks[(index * 41 + line * 97) % library.tracks.count].title }
                return LyricsIndexEntry(trackID: library.tracks[index * 25].id, source: .server, lyrics: .plain(lines, source: .server))
            }
        }.value
        start = clock.now
        _ = try await store.writer.indexLyrics(entries)
        lines.append("indexing 2000 saved lyrics (40 lines each): \(BenchmarkReport.ms(clock.now - start))")
        var lyricsTimes: [Duration] = []
        for query in library.typedQueries + typos.keystrokes.map(\.text) {
            let begin = clock.now
            _ = await model.search(query)
            lyricsTimes.append(clock.now - begin)
        }
        lines.append("search with 2000 saved lyrics, prefix and typo keystrokes: \(BenchmarkReport.percentiles(lyricsTimes))")
        start = clock.now
        let page = await model.songs(offset: 25_000, limit: 200)
        lines.append("songs page of 200 at offset 25000: \(BenchmarkReport.ms(clock.now - start)) (\(page.count) rows)")
        lines.append(String(format: "memory footprint MB: start %.0f, end %.0f", startMemory, Memory.footprintMB()))
        heartbeat.stop()
        lines.append("main-actor gaps > 16 ms: " + (heartbeat.longGaps.isEmpty ? "none" : heartbeat.longGaps
            .map { "\(BenchmarkReport.ms($0.gap)) ending at +\(BenchmarkReport.ms($0.at))" }.joined(separator: "; ")))

        // Phase 32 (after the lines above, so they stay comparable; the saved lyrics are
        // indexed): the second word begun with a wrong first letter, keystroke by keystroke
        // (the last word is left out while it finds nothing with the first) ...
        let begun = library.artists.compactMap { artist -> (first: String, second: String)? in
            let words = artist.name.lowercased().split(separator: " ").map(String.init)
            guard words.count >= 2, words[1].count >= 4 else { return nil }
            return (words[0], "x" + words[1].dropFirst())
        }.prefix(12)
        var begunTimes: [Duration] = []
        var kept = 0
        for name in begun {
            for length in 1...name.second.count {
                let begin = clock.now
                let results = await model.search(name.first + " " + name.second.prefix(length))
                begunTimes.append(clock.now - begin)
                if !results.isEmpty, results.correctedText != nil { kept += 1 }
            }
        }
        lines.append("begun second word with a wrong first letter, keystrokes via LibraryModel (\(begunTimes.count) of \(begun.count) names): \(BenchmarkReport.percentiles(begunTimes)); with \"Showing results for\" \(kept)")
        // ... and names of one three-letter word with one typo, keystroke by keystroke.
        let shortNames = (library.artists.map { ($0.id, $0.name) } + library.albums.map { ($0.id, $0.title) }
            + library.tracks.map { ($0.id, $0.title) }).filter { !$0.1.contains(" ") && $0.1.count == 3 }.prefix(12)
        var shortTimes: [Duration] = []
        var shortFound = 0
        for (id, name) in shortNames {
            let typed = FuzzyQueries.typo(name.lowercased(), kind: 0)
            for length in 1...typed.count {
                let begin = clock.now
                let results = await model.search(String(typed.prefix(length)))
                shortTimes.append(clock.now - begin)
                if length == typed.count, (results.songs.map(\.id) + results.albums.map(\.id) + results.artists.map(\.id)).contains(id) {
                    shortFound += 1
                }
            }
        }
        lines.append("three-letter names with one typo, keystrokes via LibraryModel (\(shortTimes.count) of \(shortNames.count) names): \(BenchmarkReport.percentiles(shortTimes)); whole mistyped names found \(shortFound)/\(shortNames.count)")

        lines.append(try migrationFromVersion4(library))
        // Phase 32, R27-5 (after the lines above, on stores of their own, so the data above is
        // unchanged): names written in other scripts, found by their Latin readings.
        lines.append(try migrationFromVersion7(library))
        lines.append(try await otherScriptKeystrokes(library))

        let text = lines.map { "BENCH: App sync: \($0)" }.joined(separator: "\n")
        print(text)
        Attachment.record(text, named: "benchmark-app-sync.txt")
    }

    /// Phase 16: a schema v4 database with the whole synthetic library (as the app before
    /// Phase 16 left it), then the time `LibraryStore.open` takes to migrate it to v5.
    private func migrationFromVersion4(_ library: BenchmarkLibrary) throws -> String {
        let base = FileManager.default.temporaryDirectory.appending(path: "migration-benchmark-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: base) }
        let location = LibraryLocation(baseDirectory: base)
        let scope = LibraryScope(serverID: "migration", userID: "migration")
        try location.prepare(for: scope)
        do {
            let v4 = try SQLiteConnection(url: location.databaseURL(for: scope))
            try v4.execute("PRAGMA journal_mode = WAL")
            for migration in LibrarySchema.migrations where migration.version <= 4 {
                try v4.execute(migration.sql)
            }
            try v4.setUserVersion(4)
            try v4.transaction {
                for artist in library.artists {
                    try v4.run("INSERT INTO artist(id, name, sort_name) VALUES(?, ?, ?)", [.text(artist.id), .text(artist.name), .text(artist.name)])
                }
                for album in library.albums {
                    try v4.run("INSERT INTO album(id, title, sort_name, artist_name, artist_ids, genre_ids) VALUES(?, ?, ?, ?, ?, '')",
                               [.text(album.id), .text(album.title), .text(album.title), .text(album.artistName), .text(album.artistID)])
                }
                for track in library.tracks {
                    try v4.run("""
                        INSERT INTO track(id, title, sort_name, artist_name, album_id, album_title, track_number, duration)
                        VALUES(?, ?, ?, ?, ?, ?, ?, ?)
                        """, [.text(track.id), .text(track.title), .text(track.title), .text(track.artistName), .text(track.albumID),
                              .text(track.albumTitle), .int(track.trackNumber), .double(track.seconds)])
                }
            }
        }
        let clock = ContinuousClock()
        let start = clock.now
        let store = try LibraryStore.open(scope, in: location)
        let elapsed = clock.now - start
        let filled = try SQLiteConnection(url: location.databaseURL(for: scope))
            .scalar("SELECT count(*) FROM track WHERE album_artist IS NOT NULL")
        _ = store
        return "migration v4 -> v5 at \(library.tracks.count) songs (album artist filled for \(filled), song index rebuilt): \(BenchmarkReport.ms(elapsed))"
    }

    /// Phase 32, R27-5: a schema v7 database with the whole synthetic library, every 50th
    /// artist, album and song named in another script (2 %), then the time `LibraryStore.open`
    /// takes to migrate it to v8 (four indexes rebuilt, other names made on the device).
    private func migrationFromVersion7(_ library: BenchmarkLibrary) throws -> String {
        let base = FileManager.default.temporaryDirectory.appending(path: "migration-v8-benchmark-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: base) }
        let location = LibraryLocation(baseDirectory: base)
        let scope = LibraryScope(serverID: "migration", userID: "migration")
        try location.prepare(for: scope)
        func name(_ index: Int, _ latin: String) -> String { index % 50 == 0 ? OtherScriptNames.name(index) : latin }
        do {
            let v7 = try SQLiteConnection(url: location.databaseURL(for: scope))
            try v7.execute("PRAGMA journal_mode = WAL")
            for migration in LibrarySchema.migrations where migration.version <= 7 {
                try v7.execute(migration.sql)
            }
            try v7.setUserVersion(7)
            try v7.transaction {
                for (index, artist) in library.artists.enumerated() {
                    let artistName = name(index, artist.name)
                    try v7.run("INSERT INTO artist(id, name, sort_name) VALUES(?, ?, ?)", [.text(artist.id), .text(artistName), .text(artistName)])
                }
                for (index, album) in library.albums.enumerated() {
                    let title = name(index + 1, album.title)
                    try v7.run("INSERT INTO album(id, title, sort_name, artist_name, artist_ids, genre_ids) VALUES(?, ?, ?, ?, ?, '')",
                               [.text(album.id), .text(title), .text(title), .text(album.artistName), .text(album.artistID)])
                }
                for (index, track) in library.tracks.enumerated() {
                    let title = name(index + 2, track.title)
                    try v7.run("""
                        INSERT INTO track(id, title, sort_name, artist_name, album_id, album_title, track_number, duration, album_artist)
                        VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?)
                        """, [.text(track.id), .text(title), .text(title), .text(track.artistName), .text(track.albumID),
                              .text(track.albumTitle), .int(track.trackNumber), .double(track.seconds), .text(track.artistName)])
                }
            }
        }
        let clock = ContinuousClock()
        let start = clock.now
        let store = try LibraryStore.open(scope, in: location)
        let elapsed = clock.now - start
        let filled = try ["artist", "album", "track"].reduce(0) { count, table in
            count + (try SQLiteConnection(url: location.databaseURL(for: scope)).scalar("SELECT count(*) FROM \(table) WHERE other_names IS NOT NULL"))
        }
        _ = store
        return "migration v7 -> v8 at \(library.tracks.count) songs (2 % of names in other scripts, other names for \(filled) rows, four indexes rebuilt): \(BenchmarkReport.ms(elapsed))"
    }

    /// Phase 32, R27-5: the synthetic library plus 3,000 songs and 300 artists named in other
    /// scripts, on a store of its own; then their Latin readings typed keystroke by keystroke.
    private func otherScriptKeystrokes(_ library: BenchmarkLibrary) async throws -> String {
        let base = FileManager.default.temporaryDirectory.appending(path: "other-scripts-benchmark-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: base) }
        let store = try await Task.detached {
            try LibraryStore.open(LibraryScope(serverID: "scripts", userID: "scripts"), in: LibraryLocation(baseDirectory: base))
        }.value
        let client = SyntheticLibraryClient(library)
        let artists = client.artists + (0..<300).map { ArtistRecord(id: BenchmarkLibrary.id("ax", $0), name: OtherScriptNames.name($0)) }
        let tracks = client.tracks + (0..<3_000).map {
            TrackRecord(id: BenchmarkLibrary.id("tx", $0), title: OtherScriptNames.name($0 + 7), artistName: OtherScriptNames.name($0 % 300),
                        trackNumber: 1, duration: 200)
        }
        for page in stride(from: 0, to: artists.count, by: BenchmarkLibrary.batchSize) {
            try await store.writer.upsert(Array(artists[page..<min(page + BenchmarkLibrary.batchSize, artists.count)]))
        }
        for page in stride(from: 0, to: client.albums.count, by: BenchmarkLibrary.batchSize) {
            try await store.writer.upsert(Array(client.albums[page..<min(page + BenchmarkLibrary.batchSize, client.albums.count)]))
        }
        let clock = ContinuousClock()
        let start = clock.now
        for page in stride(from: 0, to: tracks.count, by: BenchmarkLibrary.batchSize) {
            try await store.writer.upsert(Array(tracks[page..<min(page + BenchmarkLibrary.batchSize, tracks.count)]))
        }
        let upsertTime = clock.now - start
        try await store.reader.prepareSearch()

        let reader = LatinReader()
        // Every fifth index is one script, so the step 251 takes names of all five. The names
        // repeat (about 15 songs each), so a whole reading counts as found when a song of that
        // name is listed.
        let targets = stride(from: 0, to: 3_000, by: 251).prefix(12).map { index in
            let name = OtherScriptNames.name(index + 7)
            return (name: name, typed: reader.spellings(of: name).first?.joined(separator: " ") ?? "")
        }
        var times: [Duration] = []
        var found = 0
        for target in targets where !target.typed.isEmpty {
            for length in 1...min(target.typed.count, 12) {
                let begin = clock.now
                _ = try await store.reader.search(String(target.typed.prefix(length)))
                times.append(clock.now - begin)
            }
            let whole = try await store.reader.search(target.typed)
            if whole.songs.contains(where: { $0.title == target.name }) { found += 1 }
        }
        return "Latin-typed keystrokes for names in other scripts (\(times.count) of \(targets.count) names; 3000 such songs and 300 artists among \(library.tracks.count) songs; their \(tracks.count) songs upserted in \(BenchmarkReport.ms(upsertTime))): \(BenchmarkReport.percentiles(times)); whole readings found \(found)/\(targets.count)"
    }
}

/// Made-up names in other scripts for the Phase 32 measurements: kana, Hangul and Cyrillic
/// syllables by rule, and very common kanji words, so every one has a reading.
enum OtherScriptNames {
    private static let scripts: [[String]] = [
        ["か", "き", "さ", "し", "そ", "た", "な", "の", "は", "ほ", "ま", "み", "ゆ", "ら", "り", "わ"],
        ["カ", "キ", "サ", "シ", "ソ", "タ", "ナ", "ノ", "ハ", "ホ", "マ", "ミ", "ユ", "ラ", "リ", "ワ"],
        ["東京", "夜行", "星空", "花", "海", "空", "夢", "雪", "月", "山田", "朝", "風"],
        ["하", "늘", "바", "다", "푸", "른", "밤", "소", "리", "노", "래", "별"],
        ["ти", "ха", "ре", "ка", "ве", "тер", "се", "ры", "мо", "ло"],
    ]

    static func name(_ index: Int) -> String {
        let syllables = scripts[index % scripts.count]
        return (0..<(1 + index % 2)).map { word in
            (0..<(2 + (index / 7 + word) % 3)).map { syllables[(index * 31 + word * 17 + $0 * 7) % syllables.count] }.joined()
        }.joined(separator: " ")
    }
}

/// Ticks on the main actor and records the largest gap between ticks.
@MainActor
final class Heartbeat {
    private var task: Task<Void, Never>?
    private var last = ContinuousClock.now
    private var maxGap = Duration.zero
    private var origin = ContinuousClock.now
    /// Gaps longer than one 60 Hz frame, with when they ended (since `start`).
    private(set) var longGaps: [(at: Duration, gap: Duration)] = []

    func start() {
        last = .now
        origin = .now
        longGaps = []
        task = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(5))
                guard let self else { return }
                let now = ContinuousClock.now
                self.maxGap = max(self.maxGap, now - self.last)
                if now - self.last > .milliseconds(16) {
                    self.longGaps.append((now - self.origin, now - self.last))
                }
                self.last = now
            }
        }
    }

    func takeMaxGap() -> Duration {
        defer { maxGap = .zero }
        return maxGap
    }

    func stop() {
        task?.cancel()
    }
}

@MainActor
final class SyntheticSource: LibrarySource {
    let client: SyntheticLibraryClient
    init(client: SyntheticLibraryClient) { self.client = client }
    var libraryScope: LibraryScope? { LibraryScope(serverID: "benchmark", userID: "benchmark") }
    var isConnected: Bool { true }
    func libraryClient(for scope: LibraryScope) async throws -> any LibraryClient { client }
    func reconnect() async {}
}

/// Serves the synthetic library as pages, like a server with nothing changed since the
/// first sync (incremental queries return no items).
struct SyntheticLibraryClient: LibraryClient {
    let artists: [ArtistRecord]
    let albums: [AlbumRecord]
    let tracks: [TrackRecord]

    init(_ library: BenchmarkLibrary) {
        artists = library.artists.map { ArtistRecord(id: $0.id, name: $0.name) }
        albums = library.albums.map {
            AlbumRecord(id: $0.id, title: $0.title, artistName: $0.artistName, artistIDs: [$0.artistID], year: $0.year,
                        dateAdded: $0.dateAdded)
        }
        // Phase 16: album artist on every song and a composer on every fourth, as the server
        // sends them now (`Fields=People`).
        tracks = library.tracks.enumerated().map { index, track in
            TrackRecord(id: track.id, title: track.title, artistName: track.artistName, albumID: track.albumID,
                        albumTitle: track.albumTitle, trackNumber: track.trackNumber, duration: track.seconds,
                        albumArtist: track.artistName,
                        composer: index % 4 == 0 ? library.artists[index * 7 % library.artists.count].name : nil)
        }
    }

    func artists(_ page: PageRequest) async throws -> LibraryPage<ArtistRecord> { slice(artists, page) }
    func albums(_ page: PageRequest, changedSince: Date?) async throws -> LibraryPage<AlbumRecord> {
        changedSince == nil ? slice(albums, page) : LibraryPage(items: [], totalCount: 0)
    }
    func tracks(_ page: PageRequest, changedSince: Date?) async throws -> LibraryPage<TrackRecord> {
        changedSince == nil ? slice(tracks, page) : LibraryPage(items: [], totalCount: 0)
    }
    func playlists(_ page: PageRequest) async throws -> LibraryPage<PlaylistRecord> { LibraryPage(items: [], totalCount: 0) }
    func genres(_ page: PageRequest) async throws -> LibraryPage<GenreRecord> { LibraryPage(items: [], totalCount: 0) }
    func playlistEntries(playlistID: String, _ page: PageRequest) async throws -> LibraryPage<PlaylistEntryRecord> {
        LibraryPage(items: [], totalCount: 0)
    }

    private func slice<T: Sendable>(_ all: [T], _ page: PageRequest) -> LibraryPage<T> {
        let start = min(page.startIndex, all.count)
        return LibraryPage(items: Array(all[start..<min(start + page.limit, all.count)]), totalCount: all.count,
                           serverDate: Date(timeIntervalSince1970: 1_800_000_000))
    }
}
