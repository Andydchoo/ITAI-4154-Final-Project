import Foundation
import Testing
@testable import JellyfinMusicCore

/// Phase 38, increment 2: the songs of the saved library that fit a seed song.
///
/// The fixture (made-up names; "shares" is with the seed `tr1` on `al1`, album artist `ar1`, genres `ge1` and `ge2`):
///
///     al1  Seed Album       ar1       ge1 ge2   tr1 (seed, year from the album), tr2 (year 1993)
///     al2  Same Artist      ar1       ge3       tr3                 -> artist only
///     al3  Same Genre       ar2       ge1       tr4, tr8 (removed)  -> genre only
///     al4  Jazz Only        ar3       ge2       tr5                 -> genre only
///     al5  Folk             ar4       ge3       tr6, tr12 (a guest "Ada North") -> nothing
///     al6  Collab           ar1 + ar2 ge1       tr7                 -> both
///     al7  Many Rock        ar5       ge1       tr100...tr129       -> genre only
///     no album: tr9 ("ada north"), tr11 (album artist "ADA NORTH") -> artist by the text; tr10 ("Zed Unknown") -> nothing;
///               tr20 ("Ada North": the seed of the albumless tests, and for tr1 an artist song by the text)
@Suite("Autoplay candidates")
struct AutoplayCandidatesTests {
    private let scope = LibraryScope(serverID: FakeLibraryServer.hex("sv", 1), userID: FakeLibraryServer.hex("us", 1))
    private func id(_ prefix: String, _ index: Int) -> String { FakeLibraryServer.hex(prefix, index) }
    private func song(_ n: Int) -> String { id("tr", n) }

    private func library(_ directory: borrowing TemporaryDirectory) async throws -> LibraryStore {
        let store = try LibraryStore.open(scope, in: directory.location)
        try await store.writer.upsert((1...5).map { ArtistRecord(id: id("ar", $0), name: ["", "Ada North", "Bo West", "Cy East", "Di South", "Ed Far"][$0]) })
        try await store.writer.upsert([GenreRecord(id: id("ge", 1), name: "Rock"), GenreRecord(id: id("ge", 2), name: "Jazz"),
                                       GenreRecord(id: id("ge", 3), name: "Folk")])
        let ge = { id("ge", $0) }
        let ar = { id("ar", $0) }
        try await store.writer.upsert([
            AlbumRecord(id: id("al", 1), title: "Seed Album", artistName: "Ada North", artistIDs: [ar(1)], genreIDs: [ge(1), ge(2)], year: 1994),
            AlbumRecord(id: id("al", 2), title: "Same Artist", artistName: "Ada North", artistIDs: [ar(1)], genreIDs: [ge(3)], year: 1999),
            AlbumRecord(id: id("al", 3), title: "Same Genre", artistName: "Bo West", artistIDs: [ar(2)], genreIDs: [ge(1)], year: 1995),
            AlbumRecord(id: id("al", 4), title: "Jazz Only", artistName: "Cy East", artistIDs: [ar(3)], genreIDs: [ge(2)], year: 2010),
            AlbumRecord(id: id("al", 5), title: "Folk", artistName: "Di South", artistIDs: [ar(4)], genreIDs: [ge(3)], year: 2011),
            AlbumRecord(id: id("al", 6), title: "Collab", artistName: "Ada North & Bo West", artistIDs: [ar(1), ar(2)], genreIDs: [ge(1)], year: 2001),
            AlbumRecord(id: id("al", 7), title: "Many Rock", artistName: "Ed Far", artistIDs: [ar(5)], genreIDs: [ge(1)], year: 2005),
        ])
        func record(_ n: Int, album: Int?, artist: String, year: Int? = nil, albumArtist: String? = nil, seconds: Double? = 180) -> TrackRecord {
            TrackRecord(id: song(n), title: "Song \(n)", artistName: artist, albumID: album.map { id("al", $0) },
                        albumTitle: album.map { "Album \($0)" }, trackNumber: n, duration: seconds, year: year, albumArtist: albumArtist)
        }
        let all: [TrackRecord] = [
            record(1, album: 1, artist: "Ada North"), record(2, album: 1, artist: "Ada North", year: 1993),
            record(3, album: 2, artist: "Ada North", seconds: 200), record(4, album: 3, artist: "Bo West", year: 1996),
            record(5, album: 4, artist: "Cy East"), record(6, album: 5, artist: "Di South"),
            record(7, album: 6, artist: "Ada North"), record(8, album: 3, artist: "Bo West"),
            record(9, album: nil, artist: "ada north"), record(10, album: nil, artist: "Zed Unknown"),
            record(11, album: nil, artist: "Someone Else", albumArtist: "ADA NORTH"),
            record(12, album: 5, artist: "Ada North"), record(20, album: nil, artist: "Ada North"),
        ] + (100...129).map { record($0, album: 7, artist: "Ed Far") }
        try await store.writer.upsert(all)
        // tr8 goes away on the server but is kept (retained): hidden everywhere.
        try await store.writer.retain([song(8)])
        try await store.writer.beginListing(.track)
        try await store.writer.upsert(all.filter { $0.id != song(8) }, markSeen: true)
        try await store.writer.removeUnseen(.track)
        return store
    }

    private func ids(_ candidates: [AutoplayCandidate]) -> [String] { candidates.map { $0.track.id } }
    private func songs(_ numbers: [Int]) -> [String] { numbers.map(song) }

    // MARK: - From the library

    @Test func theSchemaStaysAtVersionEight() {
        #expect(LibrarySchema.currentVersion == 8)
    }

    @Test func relatedSongsAreFoundByGenreAndByArtist() async throws {
        let directory = try TemporaryDirectory()
        let store = try await library(directory)
        let found = try await store.reader.autoplayCandidates(forSeed: song(1), limit: 1_000)
        let facts = Dictionary(uniqueKeysWithValues: found.map { ($0.track.id, $0) })
        #expect(Set(facts.keys) == Set(songs([2, 3, 4, 5, 7, 9, 11, 20] + Array(100...129))))

        #expect(facts[song(3)]?.sharesArtist == true && facts[song(3)]?.sharesGenre == false, "same artist, other genre")
        #expect(facts[song(4)]?.sharesGenre == true && facts[song(4)]?.sharesArtist == false, "same genre, other artist")
        #expect(facts[song(5)]?.sharesGenre == true && facts[song(5)]?.sharesArtist == false, "the seed's second genre counts")
        #expect(facts[song(2)]?.sharesGenre == true && facts[song(2)]?.sharesArtist == true, "same album: both")
        #expect(facts[song(7)]?.sharesGenre == true && facts[song(7)]?.sharesArtist == true, "a shared album artist and genre")
        #expect(facts[song(100)]?.sharesGenre == true && facts[song(100)]?.sharesArtist == false)
    }

    @Test func songsWithoutAnAlbumMatchByArtistTextIgnoringCase() async throws {
        let directory = try TemporaryDirectory()
        let store = try await library(directory)
        let found = try await store.reader.autoplayCandidates(forSeed: song(1), limit: 1_000)
        let facts = Dictionary(uniqueKeysWithValues: found.map { ($0.track.id, $0) })
        #expect(facts[song(9)]?.sharesArtist == true && facts[song(9)]?.sharesGenre == false, "artist_name, other case")
        #expect(facts[song(11)]?.sharesArtist == true, "album_artist text")
        #expect(facts[song(10)] == nil, "a different artist")
        #expect(facts[song(12)] == nil, "a song on an album matches by the album's artists, not by its text")
    }

    @Test func removedSongsTheSeedAndUnrelatedSongsAreLeftOut() async throws {
        let directory = try TemporaryDirectory()
        let store = try await library(directory)
        let found = ids(try await store.reader.autoplayCandidates(forSeed: song(1), limit: 1_000))
        #expect(!found.contains(song(8)), "removed on the server, kept for a download")
        #expect(!found.contains(song(1)), "the seed itself")
        #expect(!found.contains(song(6)) && !found.contains(song(10)))
        #expect(Set(found).count == found.count, "a song reached by two routes is listed once")
    }

    @Test func aCandidateCarriesItsLengthAndItsYear() async throws {
        let directory = try TemporaryDirectory()
        let store = try await library(directory)
        let found = try await store.reader.autoplayCandidates(forSeed: song(1), limit: 1_000)
        let facts = Dictionary(uniqueKeysWithValues: found.map { ($0.track.id, $0) })
        #expect(facts[song(3)]?.track.duration == Duration.milliseconds(200_000))
        #expect(facts[song(3)]?.year == 1999, "no year of its own: the album's")
        #expect(facts[song(4)]?.year == 1996, "its own year first")
        #expect(facts[song(9)]?.year == nil, "no album, no year")
    }

    @Test func theSeedsYearIsItsOwnOrItsAlbums() async throws {
        let directory = try TemporaryDirectory()
        let store = try await library(directory)
        let yearOfSeed = try await store.reader.autoplaySeedYear(song(1))
        #expect(yearOfSeed == 1994)
        let yearOfSecond = try await store.reader.autoplaySeedYear(song(2))
        #expect(yearOfSecond == 1993)
        let yearWithoutAlbum = try await store.reader.autoplaySeedYear(song(20))
        #expect(yearWithoutAlbum == nil)
        let yearUnknown = try await store.reader.autoplaySeedYear(song(999))
        #expect(yearUnknown == nil)
    }

    @Test func theLimitCutsDeterministicallyArtistSongsFirstThenGenreSongsByID() async throws {
        let directory = try TemporaryDirectory()
        let store = try await library(directory)
        // Artist songs by ID: 2, 3, 7, 9, 11, 20 (the last two by text). Genre-only songs by ID: 4, 5, 100, 101, ...
        let cutAtSeven = ids(try await store.reader.autoplayCandidates(forSeed: song(1), limit: 7))
        #expect(cutAtSeven == songs([2, 3, 7, 9, 11, 20, 4]))
        let cutAtNine = ids(try await store.reader.autoplayCandidates(forSeed: song(1), limit: 9))
        #expect(cutAtNine == songs([2, 3, 7, 9, 11, 20, 4, 5, 100]))
        let cutAtThree = ids(try await store.reader.autoplayCandidates(forSeed: song(1), limit: 3))
        #expect(cutAtThree == songs([2, 3, 7]))
        let cutAtZero = try await store.reader.autoplayCandidates(forSeed: song(1), limit: 0)
        #expect(cutAtZero.isEmpty)
        let again = ids(try await store.reader.autoplayCandidates(forSeed: song(1), limit: 9))
        #expect(again == songs([2, 3, 7, 9, 11, 20, 4, 5, 100]), "the same answer every time")
        let everything = try await store.reader.autoplayCandidates(forSeed: song(1), limit: 1_000).count
        #expect(everything == 8 + 30)
    }

    @Test func aSeedWithoutAnAlbumUsesItsArtistsNameAndHasNoGenre() async throws {
        let directory = try TemporaryDirectory()
        let store = try await library(directory)
        let found = try await store.reader.autoplayCandidates(forSeed: song(20), limit: 1_000)
        // "Ada North" is the artist ar1 (case-insensitive): her albums' songs, and the albumless ones by that text.
        #expect(Set(ids(found)) == Set(songs([1, 2, 3, 7, 9, 11])))
        #expect(found.allSatisfy { $0.sharesArtist && !$0.sharesGenre })
    }

    @Test func anUnknownSeedOrOneWithNothingToGoByGivesAnEmptyList() async throws {
        let directory = try TemporaryDirectory()
        let store = try await library(directory)
        let forUnknown = try await store.reader.autoplayCandidates(forSeed: song(999), limit: 100)
        #expect(forUnknown.isEmpty)
        try await store.writer.upsert([TrackRecord(id: song(30), title: "Nameless", artistName: "")])
        let forNameless = try await store.reader.autoplayCandidates(forSeed: song(30), limit: 100)
        #expect(forNameless.isEmpty)
        // An artist text that matches no artist and no albumless song.
        try await store.writer.upsert([TrackRecord(id: song(31), title: "Alone", artistName: "Nobody At All")])
        let forLoner = try await store.reader.autoplayCandidates(forSeed: song(31), limit: 100)
        #expect(forLoner.isEmpty)
    }

    // MARK: - Given song IDs (the server's suggestions)

    @Test func givenIDsKeepTheirOrderAndLeaveOutUnknownRemovedAndTheSeed() async throws {
        let directory = try TemporaryDirectory()
        let store = try await library(directory)
        let asked = [song(5), song(999), song(6), song(1), song(8), song(2), song(5), song(9)]
        let found = try await store.reader.autoplayCandidates(ids: asked, forSeed: song(1))
        #expect(ids(found) == songs([5, 6, 2, 9]), "unknown, removed, the seed and the repeat are dropped; the order is the input's")
        let facts = Dictionary(uniqueKeysWithValues: found.map { ($0.track.id, $0) })
        #expect(facts[song(5)]?.sharesGenre == true && facts[song(5)]?.sharesArtist == false)
        #expect(facts[song(6)]?.sharesGenre == false && facts[song(6)]?.sharesArtist == false, "no relation: still returned")
        #expect(facts[song(2)]?.sharesGenre == true && facts[song(2)]?.sharesArtist == true)
        #expect(facts[song(9)]?.sharesArtist == true, "the text rule, as in the library routes")
        #expect(facts[song(12)] == nil)
    }

    @Test func givenIDsFollowTheSameFactsAsTheLibraryRoutes() async throws {
        let directory = try TemporaryDirectory()
        let store = try await library(directory)
        let routed = try await store.reader.autoplayCandidates(forSeed: song(1), limit: 1_000)
        let routedIDs = ids(routed)
        let given = try await store.reader.autoplayCandidates(ids: routedIDs, forSeed: song(1))
        let givenIDs = ids(given)
        #expect(givenIDs == routedIDs)
        #expect(given == routed)
    }

    @Test func givenIDsForASeedWithoutAnAlbumAndForAnUnknownSeed() async throws {
        let directory = try TemporaryDirectory()
        let store = try await library(directory)
        let fromSeedWithoutAlbum = try await store.reader.autoplayCandidates(ids: [song(3), song(4), song(10)], forSeed: song(20))
        #expect(ids(fromSeedWithoutAlbum) == songs([3, 4, 10]))
        let artistFlags = fromSeedWithoutAlbum.map { $0.sharesArtist }
        #expect(artistFlags == [true, false, false])
        #expect(fromSeedWithoutAlbum.allSatisfy { !$0.sharesGenre })
        // The server knew a seed that this library doesn't: its suggestions still come back, with no shared facts.
        let unknownSeed = try await store.reader.autoplayCandidates(ids: [song(3), song(4)], forSeed: song(999))
        #expect(ids(unknownSeed) == songs([3, 4]))
        #expect(unknownSeed.allSatisfy { !$0.sharesArtist && !$0.sharesGenre })
        let forNoIDs = try await store.reader.autoplayCandidates(ids: [], forSeed: song(1))
        #expect(forNoIDs.isEmpty)
    }

    @Test func manyGivenIDsAreReadInChunksWithoutLosingAnyAtTheEdges() async throws {
        let directory = try TemporaryDirectory()
        let store = try await library(directory)
        let real = [499: 4, 500: 5, 999: 7, 1_000: 3, 1_300: 2]
        let asked = (0...1_300).map { real[$0].map(song) ?? song(5_000 + $0) }
        let found = ids(try await store.reader.autoplayCandidates(ids: asked, forSeed: song(1)))
        #expect(found == [song(4), song(5), song(7), song(3), song(2)], "the songs at indexes 499, 500, 999, 1000 and the last, in order")
        let wantedOnly = ids(try await store.reader.autoplayCandidates(ids: [song(4)], forSeed: song(1)))
        #expect(wantedOnly == [song(4)], "a short list gives the same answer")
    }

    // MARK: - Small libraries for single cases

    private func smallLibrary(
        _ directory: borrowing TemporaryDirectory, artists: [String] = [], genres: Int = 3, albums: [AlbumRecord] = [],
        tracks: [TrackRecord], removed: [Int] = []
    ) async throws -> LibraryStore {
        let store = try LibraryStore.open(scope, in: directory.location)
        try await store.writer.upsert(artists.enumerated().map { ArtistRecord(id: id("ar", $0.offset + 1), name: $0.element) })
        try await store.writer.upsert((1...genres).map { GenreRecord(id: id("ge", $0), name: "Genre \($0)") })
        try await store.writer.upsert(albums)
        try await store.writer.upsert(tracks)
        if !removed.isEmpty {
            try await store.writer.retain(removed.map(song))
            try await store.writer.beginListing(.track)
            try await store.writer.upsert(tracks.filter { !removed.map(song).contains($0.id) }, markSeen: true)
            try await store.writer.removeUnseen(.track)
        }
        return store
    }

    private func album(_ n: Int, artists: [Int], genres: [Int]) -> AlbumRecord {
        AlbumRecord(id: id("al", n), title: "Album \(n)", artistName: "Album artist \(n)", artistIDs: artists.map { id("ar", $0) },
                    genreIDs: genres.map { id("ge", $0) })
    }

    private func record(_ n: Int, album: Int? = nil, artist: String = "Someone", albumArtist: String? = nil) -> TrackRecord {
        TrackRecord(id: song(n), title: "Song \(n)", artistName: artist, albumID: album.map { id("al", $0) },
                    albumTitle: album.map { "Album \($0)" }, trackNumber: n, albumArtist: albumArtist)
    }

    @Test func aSeedWithoutAnAlbumFindsItsArtistByNameWithUnicodeFolding() async throws {
        let directory = try TemporaryDirectory()
        let store = try await smallLibrary(
            directory, artists: ["Ünal Demir", "Ada North"], albums: [album(1, artists: [1], genres: []), album(2, artists: [2], genres: [])],
            tracks: [record(1, album: 1), record(2, album: 1), record(3, artist: "ünal demir"), record(4, album: 2),
                     record(5, artist: "ada north")])
        // "ünal demir" is "Ünal Demir" (SQLite's NOCASE folds only ASCII, not Ü and ü): her album's songs.
        let unicode = try await store.reader.autoplayCandidates(forSeed: song(3), limit: 100)
        #expect(ids(unicode) == songs([1, 2]))
        #expect(unicode.allSatisfy { $0.sharesArtist })
        let givenUnicode = try await store.reader.autoplayCandidates(ids: songs([1, 4]), forSeed: song(3))
        let flagsUnicode = givenUnicode.map { $0.sharesArtist }
        #expect(flagsUnicode == [true, false])
        // And the same for a lowercase ASCII name.
        let ascii = try await store.reader.autoplayCandidates(forSeed: song(5), limit: 100)
        #expect(ids(ascii) == songs([4]))
    }

    @Test func textsAreComparedTrimmedAndFolded() async throws {
        let directory = try TemporaryDirectory()
        let store = try await smallLibrary(
            directory, tracks: [record(1, artist: "Zoë Quinn"), record(2, artist: "  ZOË QUINN "), record(3, artist: "Other"),
                                record(4, artist: "Other", albumArtist: " zoë quinn")])
        let found = try await store.reader.autoplayCandidates(forSeed: song(1), limit: 100)
        #expect(ids(found) == songs([2, 4]), "surrounding spaces and case don't matter")
        let given = try await store.reader.autoplayCandidates(ids: songs([2, 3, 4]), forSeed: song(1))
        let flags = given.map { $0.sharesArtist }
        #expect(flags == [true, false, true])
    }

    @Test func removedSongsAreLeftOutOfTheArtistRouteAndTheNoAlbumRoute() async throws {
        let directory = try TemporaryDirectory()
        let store = try await smallLibrary(
            directory, artists: ["Ada North"], albums: [album(1, artists: [1], genres: [1])],
            tracks: [record(1, album: 1, artist: "Ada North"), record(2, album: 1, artist: "Ada North"),
                     record(3, album: 1, artist: "Ada North"), record(4, artist: "Ada North"), record(5, artist: "Ada North")],
            removed: [3, 5])
        let found = try await store.reader.autoplayCandidates(forSeed: song(1), limit: 100)
        #expect(ids(found) == songs([2, 4]))
    }

    @Test func theSeedIsLeftOutOfTheGenreRouteEvenWithoutAlbumArtists() async throws {
        let directory = try TemporaryDirectory()
        // The seed's album has a genre and no album artist rows, and its artist isn't in the library:
        // only the genre route runs, and it must not return the seed itself.
        let store = try await smallLibrary(
            directory, artists: ["Ada North"],
            albums: [album(1, artists: [], genres: [1]), album(2, artists: [1], genres: [1])],
            tracks: [record(1, album: 1, artist: "Nobody Listed"), record(2, album: 1, artist: "Nobody Listed"), record(3, album: 2)])
        let found = try await store.reader.autoplayCandidates(forSeed: song(1), limit: 100)
        #expect(ids(found) == songs([2, 3]))
    }

    @Test func anAlbumWithTwoOfTheSeedsGenresCountsOnceAndDoesntUseUpTheLimit() async throws {
        let directory = try TemporaryDirectory()
        let store = try await smallLibrary(
            directory, artists: ["Ada North", "Bo West"],
            albums: [album(1, artists: [1], genres: [1, 2]), album(2, artists: [2], genres: [1, 2])],
            tracks: [record(1, album: 1), record(2, album: 2), record(3, album: 2), record(4, album: 2)])
        let found = try await store.reader.autoplayCandidates(forSeed: song(1), limit: 3)
        #expect(ids(found) == songs([2, 3, 4]), "three songs, each once, though each is reached by two genres")
    }

    // MARK: - The query plans

    @Test func theRoutesNeverScanTheSongTable() async throws {
        let directory = try TemporaryDirectory()
        let store = try await library(directory)
        for seed in [song(1), song(20)] {
            let plans = try await store.reader.autoplayQueryPlans(forSeed: seed, limit: 600)
            #expect(!plans.isEmpty)
            for (statement, lines) in plans {
                #expect(!lines.contains { $0.hasPrefix("SCAN") && ($0.contains("track") || $0.hasSuffix(" t")) },
                        "\(statement) scans the song table: \(lines)")
            }
        }
    }
}
