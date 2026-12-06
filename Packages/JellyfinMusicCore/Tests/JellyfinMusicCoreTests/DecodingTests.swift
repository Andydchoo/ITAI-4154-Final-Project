import Foundation
import Testing
@testable import JellyfinMusicCore

@Suite("Jellyfin DTO decoding")
struct DecodingTests {
    private func decode(_ json: String) throws -> ItemsResponseDTO {
        try JellyfinDecoding.makeDecoder().decode(ItemsResponseDTO.self, from: Data(json.utf8))
    }

    @Test func decodesAudioItemAndMapsToTrack() throws {
        let response = try decode("""
        {"Items":[{"Id":"abc","Name":"Song","Type":"Audio","Album":"Record","AlbumId":"alb",
        "AlbumArtist":"Band","Artists":["Band","Guest"],"IndexNumber":3,"ParentIndexNumber":2,
        "RunTimeTicks":2015000000,"UnknownField":{"nested":true}}],"TotalRecordCount":1,"StartIndex":0}
        """)
        let track = try #require(response.items.first).trackRecord
        #expect(track.id == "abc")
        #expect(track.title == "Song")
        #expect(track.artistName == "Band, Guest")
        #expect(track.albumID == "alb")
        #expect(track.albumTitle == "Record")
        #expect(track.trackNumber == 3)
        #expect(track.discNumber == 2)
        #expect(track.duration == 201.5)
        #expect(response.totalRecordCount == 1)
    }

    @Test func mapsPlaybackFields() throws {
        let response = try decode("""
        {"Items":[{"Id":"a","Container":" FLAC ","NormalizationGain":-8.89,"AlbumNormalizationGain":-7.5},
        {"Id":"b"}]}
        """)
        let track = response.items[0].trackRecord
        #expect(track.container == "flac")
        #expect(track.normalizationGain == -8.89)
        #expect(track.albumNormalizationGain == -7.5)
        let bare = response.items[1].trackRecord
        #expect(bare.container == nil && bare.normalizationGain == nil && bare.albumNormalizationGain == nil)
    }

    @Test func missingOptionalFieldsUseFallbacks() throws {
        let response = try decode(#"{"Items":[{"Id":"x"}]}"#)
        let item = try #require(response.items.first)
        #expect(item.trackRecord.title == "Untitled")
        #expect(item.trackRecord.sortName == "Untitled")
        #expect(item.trackRecord.artistName == "Unknown Artist")
        #expect(item.trackRecord.albumID == nil)
        #expect(item.trackRecord.duration == nil)
        #expect(item.albumRecord.artistName == "Unknown Artist")
        #expect(item.albumRecord.artistIDs.isEmpty)
        #expect(item.artistRecord.name == "Unknown Artist")
        #expect(item.playlistEntryRecord == nil)
        #expect(response.totalRecordCount == nil)
    }

    @Test func emptyArtistsArrayFallsBackToAlbumArtist() throws {
        let response = try decode(#"{"Items":[{"Id":"x","Artists":[],"AlbumArtist":"Band"}]}"#)
        #expect(try #require(response.items.first).trackRecord.artistName == "Band")
    }

    @Test func blankStringsCountAsMissing() throws {
        let response = try decode(#"{"Items":[{"Id":"x","Name":"  ","Artists":[" "],"AlbumArtist":"","AlbumId":""}]}"#)
        let track = try #require(response.items.first).trackRecord
        #expect(track.title == "Untitled")
        #expect(track.artistName == "Unknown Artist")
        #expect(track.albumID == nil)
    }

    /// One bad item must not cost the whole page: it is skipped and counted.
    @Test func undecodableItemsAreSkippedAndCounted() throws {
        let response = try decode(#"{"Items":[{"Name":"No id"},{"Id":"ok"},{"Id":7}],"TotalRecordCount":3}"#)
        #expect(response.items.map(\.id) == ["ok"])
        #expect(response.skippedCount == 2)
        #expect(response.totalRecordCount == 3)
    }

    /// Shapes observed on Jellyfin 12.1.0 (field names only; values are fictional).
    @Test func mapsAlbumArtistsGenresImagesAndPlaylistEntries() throws {
        let response = try decode("""
        {"Items":[{"Id":"a1","Name":"Record","SortName":"record","Type":"MusicAlbum","AlbumArtist":"Band",
        "AlbumArtists":[{"Name":"Band","Id":"b1"},{"Name":"Guest","Id":"b2"}],
        "GenreItems":[{"Name":"Jazz","Id":"g1"}],"ImageTags":{"Primary":"tag1"},"ChildCount":9,
        "DateCreated":"2025-01-02T03:04:05.0000000Z"},
        {"Id":"t1","Name":"Song","Type":"Audio","AlbumId":"a1","AlbumPrimaryImageTag":"tag1","PlaylistItemId":"e1"}]}
        """)
        let album = response.items[0].albumRecord
        #expect(album.sortName == "record")
        #expect(album.artistIDs == ["b1", "b2"])
        #expect(album.genreIDs == ["g1"])
        #expect(album.imageTag == "tag1")
        #expect(album.trackCount == 9)
        #expect(album.dateAdded != nil)
        #expect(response.items[1].trackRecord.imageTag == "tag1")
        #expect(response.items[1].playlistEntryRecord == PlaylistEntryRecord(entryID: "e1", trackID: "t1"))
    }

    @Test(arguments: [
        ("2024-03-01T12:00:00.1234567Z", 1_709_294_400.123),
        ("2024-03-01T12:00:00.5Z", 1_709_294_400.5),
        ("2024-03-01T12:00:00Z", 1_709_294_400.0),
        ("2024-03-01T14:00:00.0000000+02:00", 1_709_294_400.0),
    ])
    func parsesJellyfinDates(input: String, expected: TimeInterval) throws {
        let date = try #require(JellyfinDecoding.parseDate(input))
        #expect(abs(date.timeIntervalSince1970 - expected) < 0.001)
    }

    @Test func rejectsGarbageDates() {
        #expect(JellyfinDecoding.parseDate("yesterday") == nil)
    }
}
