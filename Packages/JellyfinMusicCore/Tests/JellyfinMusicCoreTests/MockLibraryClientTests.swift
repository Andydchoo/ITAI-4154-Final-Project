import Foundation
import Testing
@testable import JellyfinMusicCore

@Suite("Mock library client")
struct MockLibraryClientTests {
    private let all = PageRequest(startIndex: 0, limit: 1_000)

    @Test func sampleLibraryServesAllFixtures() async throws {
        let client = MockLibraryClient()
        #expect(try await client.artists(all).items.count == 5)
        #expect(try await client.albums(all, changedSince: nil).items.count == 6)
        #expect(try await client.tracks(all, changedSince: nil).items.count == 22)
        #expect(try await client.playlists(all).items.count == 3)
        #expect(try await client.genres(all).items.count == 4)
    }

    @Test func pagesSliceTheFixtureAndReportTheTotal() async throws {
        let client = MockLibraryClient()
        let first = try await client.tracks(PageRequest(startIndex: 0, limit: 10), changedSince: nil)
        let last = try await client.tracks(PageRequest(startIndex: 20, limit: 10), changedSince: nil)
        let beyond = try await client.tracks(PageRequest(startIndex: 40, limit: 10), changedSince: nil)
        #expect(first.items.count == 10)
        #expect(last.items.count == 2)
        #expect(beyond.items.isEmpty)
        #expect(Set([first.totalCount, last.totalCount, beyond.totalCount]) == [22])
    }

    @Test func fixturesAreConsistent() async throws {
        let client = MockLibraryClient()
        let artistIDs = Set(try await client.artists(all).items.map(\.id))
        let genreIDs = Set(try await client.genres(all).items.map(\.id))
        let albums = try await client.albums(all, changedSince: nil).items
        let tracks = try await client.tracks(all, changedSince: nil).items
        for album in albums {
            #expect(!album.artistIDs.isEmpty && album.artistIDs.allSatisfy(artistIDs.contains))
            #expect(!album.genreIDs.isEmpty && album.genreIDs.allSatisfy(genreIDs.contains))
        }
        let albumIDs = Set(albums.map(\.id))
        #expect(tracks.compactMap(\.albumID).allSatisfy(albumIDs.contains))
        #expect(tracks.contains { $0.albumID == nil }, "Fixtures should include a track without album metadata")
        let ids: [String] = Array(artistIDs) + albums.map(\.id) + tracks.map(\.id) + Array(genreIDs)
        #expect(Set(ids).count == ids.count)
    }

    @Test func playlistEntriesKeepOrderAndDuplicates() async throws {
        let client = MockLibraryClient()
        let playlists = try await client.playlists(all).items
        let nightDrive = try #require(playlists.first { $0.name == "Night Drive" })
        let entries = try await client.playlistEntries(playlistID: nightDrive.id, all).items
        #expect(entries.count == nightDrive.trackCount)
        #expect(entries.first?.trackID == entries.last?.trackID, "the same song twice")
        #expect(Set(entries.map(\.entryID)).count == entries.count)
    }

    @Test func emptyBehaviorReturnsNoItems() async throws {
        let client = MockLibraryClient(behavior: .empty)
        #expect(try await client.albums(all, changedSince: nil).items.isEmpty)
        #expect(try await client.tracks(all, changedSince: nil).totalCount == 0)
    }

    @Test func failureBehaviorThrows() async {
        let client = MockLibraryClient(behavior: .failure(.unavailable))
        await #expect(throws: LibraryClientError.unavailable) {
            try await client.artists(all)
        }
    }

    /// The `-FinMusicSampleListens` launch option: its listens are of real sample songs and
    /// make each of them a Smart Cache candidate.
    @Test func theSampleListensMakeSampleSongsSmartCacheCandidates() async throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let events = try MockLibraryClient.sampleListens(now: now)
        let ids = Set(events.map(\.trackID))
        #expect(ids.count == 3 && events.count == 9, "three whole listens each")
        let all = try await MockLibraryClient().tracks(PageRequest(startIndex: 0, limit: 1_000), changedSince: nil).items
        #expect(ids.isSubset(of: Set(all.map(\.id))))
        #expect(events.allSatisfy { $0.kind == .meaningful && $0.heardAll && $0.date < now })
        let policy = SmartCachePolicy()
        let stats = ListeningStats.from(events, favorites: [])
        #expect(stats.count == 3)
        #expect(stats.allSatisfy { policy.isEligible($0, now: now) && policy.score($0, now: now) >= policy.minimumScore })
    }
}
