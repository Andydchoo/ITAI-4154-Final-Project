import Foundation
import Testing
@testable import JellyfinMusicCore

/// Phase 09 privacy review: everything FinMusic can rebuild, or that holds listening data,
/// stays out of iCloud and computer backups. (Server profiles and settings are backed up on
/// purpose: a restored iPhone keeps its servers and asks to sign in again, since Keychain
/// tokens are `ThisDeviceOnly`.)
@Suite("Backup exclusion")
struct BackupExclusionTests {
    static func isExcluded(_ url: URL) throws -> Bool {
        try url.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true
    }

    @Test func downloadsAndStagingAreExcluded() throws {
        let directory = try TemporaryDirectory()
        let location = DownloadLocation(baseDirectory: directory.url)
        try location.prepareRoots()
        for root in [location.root(.pinned), location.root(.cache), location.stagingDirectory] {
            #expect(try Self.isExcluded(root), "\(root.lastPathComponent)")
        }
    }

    @Test func theSavedQueueIsExcluded() async throws {
        let directory = try TemporaryDirectory()
        let store = PlaybackStateStore(baseDirectory: directory.url.appending(path: "Playback", directoryHint: .isDirectory))
        let scope = LibraryScope(serverID: "a1", userID: "b2")
        try await store.save(PlaybackSnapshot(queue: PlaybackQueue(tracks: PlaybackFixtures.tracks(2)), position: 3), for: scope)
        #expect(try Self.isExcluded(store.baseDirectory))
    }

    @Test func theWidgetSnapshotIsExcluded() throws {
        let directory = try TemporaryDirectory()
        let store = WidgetSnapshotStore(directory: directory.url.appending(path: "Widget", directoryHint: .isDirectory))
        let nowPlaying = WidgetSnapshot.NowPlaying(title: "Harbor Lights", artist: "Tide", album: nil, isPlaying: true,
                                                   elapsed: 1, duration: 200, artwork: nil, playingFrom: nil)
        try store.write(WidgetSnapshot(updatedAt: Date(), scope: nil, nowPlaying: nowPlaying))
        #expect(try Self.isExcluded(store.directory))
    }

    @Test func crashReportsAreExcluded() throws {
        let directory = try TemporaryDirectory()
        let store = CrashReportStore(directory: directory.url.appending(path: "Diagnostics", directoryHint: .isDirectory))
        try store.save(DiagnosticPayload(json: Data("{}".utf8), end: Date()))
        #expect(try Self.isExcluded(store.directory))
    }
}
