import Foundation
import Testing
@testable import JellyfinMusicCore

/// P11-1 (Phase 13): Library › Playlists reloads when `LibraryModel.revision` or
/// `PersonalModel.revision` changes, and lists `PersonalModel.playlists()`. These tests wire
/// the library and personal models to one store, as the app does, and check that
/// FinMusic's own playlist changes reach that list. Before the fix the list read
/// `LibraryModel.playlists()` on the library revision only: an online add showed only after
/// it was sent and read back, an offline one not at all.
@MainActor
@Suite("Playlist list follows FinMusic's own changes", .serialized)
struct PlaylistListFollowTests {
    typealias H = PersonalModelHarness

    @MainActor
    final class Wiring {
        let directory: TemporaryDirectory
        let library: LibraryModel
        let personal: PersonalModel
        let server: FakePersonalServer
        var store: LibraryStore?

        init() async throws {
            directory = try TemporaryDirectory()
            server = FakePersonalServer(entryIDs: .songID)
            personal = PersonalModel(clients: FakePersonalProvider(server: server))
            library = LibraryModel(source: TestLibrarySource(scope: H.scope, isConnected: false), location: directory.location)
            library.onStoreChange = { [personal, weak self] store in
                self?.store = store
                personal.attach(store)
            }
            library.onReload = { [personal] in Task { await personal.reload() } }
            await library.activate()
            let store = try #require(store)
            try await store.writer.upsert((1...4).map { n in
                TrackRecord(id: H.song(n), title: "Song \(n)", artistName: "Artist", albumID: nil, albumTitle: nil,
                            trackNumber: n, duration: 200)
            })
        }

        func track(_ n: Int) async throws -> Track {
            try #require(try await store!.reader.tracks(ids: [H.song(n)])[H.song(n)])
        }

        /// What the list reloads on (`PlaylistListView`'s `.task(id:)`).
        var key: [Int] { [library.revision, personal.revision] }

        /// What the list shows after that reload: name → song count.
        func listed() async -> [String: Int?] {
            Dictionary(uniqueKeysWithValues: await personal.playlists().map { ($0.name, $0.trackCount) })
        }

        /// Waits up to `limit` for the list to reload (its key changed since `key`) and show
        /// `expected`. Returns the time it took, or nil.
        func timeUntilListed(_ expected: [String: Int?], after key: [Int], limit: Duration = .seconds(3)) async -> Duration? {
            let start = ContinuousClock.now
            while ContinuousClock.now - start < limit {
                if self.key != key, await listed() == expected { return ContinuousClock.now - start }
                try? await Task.sleep(for: .milliseconds(10))
            }
            return nil
        }
    }

    @Test func aNewPlaylistAndItsEditsShowInTheListOnlineAndOffline() async throws {
        let w = try await Wiring()
        w.personal.setConnected(true)
        try? await Task.sleep(for: .milliseconds(50))

        var key = w.key
        let playlist = try await w.personal.createPlaylist(name: "P11", tracks: [try await w.track(1)])
        let created = await w.timeUntilListed(["P11": 1], after: key)
        print("P11-1: create → listed after \(created.map { "\($0)" } ?? "never (3 s)")")
        #expect(created != nil)

        key = w.key
        await w.personal.add([try await w.track(2)], to: playlist.id)
        let added = await w.timeUntilListed(["P11": 2], after: key)
        print("P11-1: add online → listed after \(added.map { "\($0)" } ?? "never (3 s)")")
        #expect(added != nil)

        // Offline: the edits wait for the server, but the list shows them now.
        w.personal.setConnected(false)
        try? await Task.sleep(for: .milliseconds(50))
        key = w.key
        await w.personal.add([try await w.track(3)], to: playlist.id)
        let offline = await w.timeUntilListed(["P11": 3], after: key)
        print("P11-1: add offline → listed after \(offline.map { "\($0)" } ?? "never (3 s)")")
        #expect(offline != nil)

        key = w.key
        let contents = try #require(await w.personal.contents(of: playlist.id))
        w.personal.remove(contents.rows[0], in: contents)
        await w.personal.editsSaved()
        await w.personal.rename(try #require(await w.personal.contents(of: playlist.id)), to: "Road Trip")
        #expect(await w.timeUntilListed(["Road Trip": 2], after: key) != nil)
        #expect(w.server.trackIDs(playlist.id) == [1, 2].map(H.song))

        // Back online the server catches up, and the list stays the same.
        w.personal.setConnected(true)
        for _ in 0..<300 where w.server.trackIDs(playlist.id) != [2, 3].map(H.song) {
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(w.server.trackIDs(playlist.id) == [2, 3].map(H.song))
        try? await Task.sleep(for: .milliseconds(400))
        #expect(await w.listed() == ["Road Trip": 2])
    }
}
