import Foundation
import Testing
@testable import JellyfinMusicCore

/// The shipping download path against the real server (read-only: stream and image GETs,
/// the favorites listing), on macOS with the foreground transport: sync into a temporary
/// store, download two short songs (a direct original and a transcode when the library has
/// one), verify them with AVFoundation and commit them; then open them with no server.
/// Prints only formats, sizes, counts and timings.
@Suite("Live download engine", .serialized, .enabled(if: LiveEnvironment.isConfigured, "JF_TEST_* not set"))
struct LiveDownloadEngineTests {
    @Test @MainActor func downloadsVerifyAndPlayOffline() async throws {
        let directory = try TemporaryDirectory()
        let accounts = try ServerAccounts(transport: URLSessionTransport(), secrets: InMemorySecretStore(),
                                          profiles: InMemoryProfileStore(), device: "FinMusic live download test", appVersion: "0.0")
        let server = try await accounts.discover(address: try #require(LiveEnvironment.url), allowsInsecureHTTP: true)
        let profile = try await accounts.signIn(
            to: server, username: try #require(LiveEnvironment.user), password: try #require(LiveEnvironment.password)
        )
        do {
            let connection = try await accounts.connect(serverID: profile.id)
            let scope = LibraryScope(serverID: connection.serverID, userID: connection.user.id)
            let store = try LibraryStore.open(scope, in: directory.location)
            _ = await LibrarySync(store: store).sync(.incremental, client: try await accounts.libraryClient(for: connection))
            let songs = try await store.reader.songs(offset: 0, limit: 5_000).filter { ($0.duration?.timeInterval ?? 0) > 30 }
            let shortest = { (match: (Track) -> Bool) in
                songs.filter(match).min { ($0.duration ?? .zero) < ($1.duration ?? .zero) }
            }
            var picks: [Track] = []
            if let direct = shortest({ DirectPlayPolicy.canPlayDirectly(container: $0.container) }) { picks.append(direct) }
            if let transcode = shortest({ !DirectPlayPolicy.canPlayDirectly(container: $0.container) }) { picks.append(transcode) }
            try #require(!picks.isEmpty)

            let location = DownloadLocation(baseDirectory: directory.url.appending(path: "JellyfinMusic"))
            let transport = URLSessionDownloadTransport(mode: .foreground, stagingDirectory: location.stagingDirectory)
            defer { transport.invalidate() }
            let manager = try DownloadManager(store: store, location: location, transport: transport)
            var settings = DownloadSettings()
            settings.smartCacheEnabled = false
            try await manager.start(settings: settings, network: .unmetered)
            let source = try await accounts.downloadSource(for: connection)
            await manager.setSource(source)
            let start = ContinuousClock.now
            for track in picks {
                try await manager.download(DownloadCollection(kind: .song, itemID: track.id))
            }
            let deadline = ContinuousClock.now + .seconds(240)
            var snapshot = try await store.reader.downloadsSnapshot()
            while ContinuousClock.now < deadline, picks.contains(where: { snapshot.files[$0.id] == nil }),
                  !snapshot.jobs.contains(where: { if case .failed = $0.status { true } else { false } }) {
                try await Task.sleep(for: .milliseconds(200))
                snapshot = try await store.reader.downloadsSnapshot()
            }
            await manager.idle()
            snapshot = try await store.reader.downloadsSnapshot()
            for job in snapshot.jobs {
                print("LIVE: download job left: \(job.track.container ?? "nil") \(job.status)")
            }
            print("LIVE: downloaded \(snapshot.files.count)/\(picks.count) songs in \((ContinuousClock.now - start).formatted(.units(allowed: [.seconds, .milliseconds])))")
            for track in picks {
                let path = try #require(snapshot.files[track.id], "\(track.container ?? "nil") song downloaded")
                let url = try #require(location.resolve(path))
                // Offline: AVFoundation on the committed file alone.
                let verified = try await AVFoundationAudioVerifier().verify(url, expectedDuration: track.duration?.timeInterval)
                print("LIVE: \(track.container ?? "nil") → .\(url.pathExtension) \(DownloadLocation.size(of: url)) bytes, duration \(String(format: "%.2f", verified.duration)) s (server \(String(format: "%.2f", track.duration?.timeInterval ?? 0)) s)")
            }
            print("LIVE: pinned artwork files \(snapshot.artwork.count), usage audio \(snapshot.usage.pinnedAudio) B, artwork \(snapshot.usage.pinnedArtwork) B")
            await manager.close()

            // A relaunch with the files in place: nothing missing, nothing orphaned.
            let report = try await DownloadManager(store: store, location: location, transport: transport).reconcile()
            #expect(report == ReconciliationReport())
        } catch {
            try? await accounts.signOut(serverID: profile.id)
            throw error
        }
        try await accounts.signOut(serverID: profile.id)
    }
}
