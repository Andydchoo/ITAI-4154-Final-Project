import Foundation
import Testing
@testable import JellyfinMusicCore

/// Phase 32: a begun last word that finds nothing with the words before it, and one typo in a
/// three-letter word as a last resort.
@Suite("Search last resorts")
struct SearchLastResortTests {
    private let scope = LibraryScope(serverID: FakeLibraryServer.hex("sv", 1), userID: FakeLibraryServer.hex("us", 1))
    private func id(_ prefix: String, _ index: Int) -> String { FakeLibraryServer.hex(prefix, index) }

    /// Made-up names: "Winter" makes "w" the start of a word of the library, "Vapor" and
    /// "Vastland" start like "vax" and are no typo of it.
    private func library(_ directory: borrowing TemporaryDirectory) async throws -> LibraryStore {
        let store = try LibraryStore.open(scope, in: directory.location)
        try await store.writer.upsert([
            ArtistRecord(id: id("ar", 1), name: "Marlow Quince"),
            ArtistRecord(id: id("ar", 2), name: "Vex"),
            ArtistRecord(id: id("ar", 3), name: "Odell Brannigan"),
            ArtistRecord(id: id("ar", 4), name: "Vastland"),
            ArtistRecord(id: id("ar", 5), name: "Velvet Hours"),
        ])
        try await store.writer.upsert([
            AlbumRecord(id: id("al", 1), title: "Paper Lanterns", artistName: "Marlow Quince", artistIDs: [id("ar", 1)]),
            AlbumRecord(id: id("al", 2), title: "Vapor Trails", artistName: "Vastland", artistIDs: [id("ar", 4)]),
        ])
        try await store.writer.upsert([
            TrackRecord(id: id("tr", 1), title: "Harbor Lights", artistName: "Marlow Quince", albumID: id("al", 1),
                        albumTitle: "Paper Lanterns", trackNumber: 1),
            TrackRecord(id: id("tr", 2), title: "Winter Glass", artistName: "Odell Brannigan"),
            TrackRecord(id: id("tr", 3), title: "Static Bloom", artistName: "Vex"),
        ])
        return store
    }

    private var marlow: Artist { Artist(id: id("ar", 1), name: "Marlow Quince", imageTag: nil) }

    // MARK: - A begun last word

    /// The user's decision "Keep the other words' results": while the last word, begun with a
    /// typo, finds nothing with the words before it, their results stay with the line.
    @Test(arguments: ["marlow w", "marlow wu", "marlow wui", "Marlow  W"])
    func aBegunLastWordThatFindsNothingKeepsTheOtherWordsResults(_ typed: String) async throws {
        let directory = try TemporaryDirectory()
        let store = try await library(directory)
        let results = try await store.reader.search(typed)
        #expect(results.artists.map(\.name) == ["Marlow Quince"], "\(typed)")
        #expect(results.albums.map(\.title) == ["Paper Lanterns"], "\(typed)")
        #expect(results.songs.map(\.title) == ["Harbor Lights"], "\(typed)")
        #expect(results.correctedText == "marlow", "\(typed): the line says what is shown")
        #expect(results.topHit == .artist(marlow), "\(typed)")
    }

    /// As soon as the typo pass can correct the last word it takes over: the whole name.
    @Test(arguments: ["marlow wuin", "marlow wuinc", "marlow wuince"])
    func theTypoPassTakesOverOnceItCanCorrectTheLastWord(_ typed: String) async throws {
        let directory = try TemporaryDirectory()
        let store = try await library(directory)
        let results = try await store.reader.search(typed)
        #expect(results.artists.map(\.name) == ["Marlow Quince"], "\(typed)")
        #expect(results.correctedText == "marlow quince", "\(typed): corrected, not left out")
    }

    @Test func theOtherWordsAreCorrectedWhenTheyNeedIt() async throws {
        let directory = try TemporaryDirectory()
        let store = try await library(directory)
        let results = try await store.reader.search("marlw w")
        #expect(results.artists.map(\.name) == ["Marlow Quince"])
        #expect(results.correctedText == "marlow", "the text that was searched")
    }

    @Test func onlyTheLastWordIsLeftOutAndOnlyWhenNothingWasFound() async throws {
        let directory = try TemporaryDirectory()
        let store = try await library(directory)
        let single = try await store.reader.search("zzzzzz")
        #expect(single.isEmpty, "one word that finds nothing: nothing")
        let firstFindsNothing = try await store.reader.search("zzzzzz w")
        #expect(firstFindsNothing.isEmpty, "the words before it find nothing either")
        let unknownFirst = try await store.reader.search("zzzzzz marlow")
        #expect(unknownFirst.isEmpty, "only the last word is left out")
        let three = try await store.reader.search("marlow zzzzzz w")
        #expect(three.isEmpty, "left out once: the words before it still find nothing together")
        let threeFound = try await store.reader.search("marlow quince zzzzzz")
        #expect(threeFound.artists.map(\.name) == ["Marlow Quince"], "both words before it are kept")
        #expect(threeFound.correctedText == "marlow quince")

        // Something found together (here a saved lyrics line) keeps the last word in.
        try await store.writer.indexLyrics([
            LyricsIndexEntry(trackID: id("tr", 2), source: .server, lyrics: .plain(["Marlow wept by the harbor"], source: .server)),
        ])
        let lyrics = try await store.reader.search("marlow we")
        #expect(lyrics.lyrics.map(\.track.title) == ["Winter Glass"])
        #expect(lyrics.artists.isEmpty && lyrics.correctedText == nil)
        // A whole last word that finds nothing with the others is left out as well.
        let whole = try await store.reader.search("marlow winter")
        #expect(whole.artists.map(\.name) == ["Marlow Quince"])
        #expect(whole.songs.map(\.title) == ["Harbor Lights"], "not Winter Glass: the last word is left out, not searched alone")
        #expect(whole.correctedText == "marlow")
    }

    // MARK: - Three letters, one typo

    /// The user's decision "One typo, only as a last resort".
    @Test func aThreeLetterWordWithOneTypoIsCorrectedToAWholeWord() async throws {
        let directory = try TemporaryDirectory()
        let store = try await library(directory)
        let results = try await store.reader.search("vax")
        #expect(results.artists.map(\.name) == ["Vex"], "not Vastland: a three-letter word is compared with whole words")
        #expect(results.songs.map(\.title) == ["Static Bloom"])
        #expect(results.albums.isEmpty, "not Vapor Trails")
        #expect(results.correctedText == "vex")
        #expect(results.topHit == .artist(Artist(id: id("ar", 2), name: "Vex", imageTag: nil)))

        let twoWords = try await store.reader.search("vax bloom")
        #expect(twoWords.songs.map(\.title) == ["Static Bloom"])
        #expect(twoWords.correctedText == "vex bloom")
    }

    @Test func aThreeLetterWordThatStartsAWordIsNotCorrected() async throws {
        let directory = try TemporaryDirectory()
        let store = try await library(directory)
        let results = try await store.reader.search("vel")
        #expect(results.artists.map(\.name) == ["Velvet Hours"], "not Vex, one edit away")
        #expect(results.correctedText == nil)
    }

    @Test func oneOrTwoLettersGetNoTypo() async throws {
        let directory = try TemporaryDirectory()
        let store = try await library(directory)
        let two = try await store.reader.search("vx")
        #expect(two.isEmpty)
        let one = try await store.reader.search("q")
        #expect(one.artists.map(\.name) == ["Marlow Quince"], "a word start, as before")
    }

    /// A library of many short words: a three-letter typo finds the words one edit away and
    /// never longer names that only start like it.
    @Test func aThreeLetterTypoDoesNotDragInUnrelatedNames() async throws {
        let directory = try TemporaryDirectory()
        let store = try LibraryStore.open(scope, in: directory.location)
        let short = ["Oak", "Elm", "Fir", "Yew", "Ivy", "Ash", "Bay", "Cob", "Dun", "Fen", "Gum", "Hob", "Jot", "Kip", "Lum"]
        let long = ["Orbit", "Orchid", "Ornate", "Organza", "Oracle", "Orwen", "Asterly", "Ashgrove", "Elmira", "Fenwick"]
        try await store.writer.upsert((short + long).enumerated().map { ArtistRecord(id: id("ar", $0.offset), name: $0.element) })

        let orx = try await store.reader.search("orx")
        #expect(orx.isEmpty, "no whole word one edit away; Orbit and the others only start like it")
        let asx = try await store.reader.search("asx")
        #expect(asx.artists.map(\.name) == ["Ash"], "one edit from Ash; not Asterly or Ashgrove")
        #expect(asx.correctedText == "ash")
    }
}
