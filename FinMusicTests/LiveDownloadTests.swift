import Foundation
@testable import FinMusic
@testable import JellyfinMusicCore
import Testing

/// Downloads inside the app on iOS, against the real server (read-only GETs): the
/// **background** `URLSession` transport the app ships with, the real verifier and commit,
/// then playback of the downloaded song through the real player with **no server**
/// (the coordinator's source provider always fails). Opt-in like `LiveArtworkTests`
/// (`LIVE_APP=1 scripts/test-live.sh`). Records only formats, sizes and states, as the
/// attachment `downloads.txt`.
@Suite("Live downloads in the app", .serialized)
@MainActor
struct LiveDownloadTests {
    nonisolated static let env = ProcessInfo.processInfo.environment
    nonisolated static let configured = ["JF_TEST_URL", "JF_TEST_USER", "JF_TEST_PASSWORD"].allSatisfy { !(env[$0] ?? "").isEmpty }

    /// Never connects: proves playback needs no server.
    final class OfflineSources: PlaybackSourceProvider {
        private(set) var requests = 0
        func streamClient(for scope: LibraryScope, reverify: Bool) async throws -> any StreamClient {
            requests += 1
            throw ConnectionError.unreachable
        }
    }

    @Test(.enabled(if: configured, "JF_TEST_* not set"))
    func backgroundSessionDownloadPlaysOffline() async throws {
        let base = FileManager.default.temporaryDirectory.appending(path: "LiveDownloadTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: base) }
        let accounts = try ServerAccounts(
            transport: URLSessionTransport(), secrets: InMemorySecretStore(), profiles: InMemoryProfileStore(),
            device: "FinMusic live download test", appVersion: "0.0"
        )
        let server = try await accounts.discover(address: try #require(Self.env["JF_TEST_URL"]), allowsInsecureHTTP: true)
        let profile = try await accounts.signIn(
            to: server, username: try #require(Self.env["JF_TEST_USER"]), password: try #require(Self.env["JF_TEST_PASSWORD"])
        )
        var lines: [String] = []
        do {
            let model = AccountsModel(accounts: accounts)
            await model.start()
            let connection = try #require(model.connection)
            let scope = try #require(model.libraryScope)
            let store = try LibraryStore.open(scope, in: LibraryLocation(baseDirectory: base.appending(path: "Library")))
            _ = await LibrarySync(store: store).sync(.incremental, client: try await accounts.libraryClient(for: connection))
            let songs = try await store.reader.songs(offset: 0, limit: 5_000).filter { ($0.duration?.timeInterval ?? 0) > 30 }
            let track = try #require(songs.filter { DirectPlayPolicy.canPlayDirectly(container: $0.container) }
                .min { ($0.duration ?? .zero) < ($1.duration ?? .zero) })

            let location = DownloadLocation(baseDirectory: base.appending(path: "JellyfinMusic"))
            let transport = URLSessionDownloadTransport(
                mode: .background(identifier: "com.AC.FinMusic.tests.\(UUID().uuidString)"), stagingDirectory: location.stagingDirectory
            )
            defer { transport.invalidate() }
            let downloads = DownloadsModel(location: location, transport: transport, sources: model)
            downloads.attach(store)
            downloads.setConnected(true)
            let song = DownloadCollection(kind: .song, itemID: track.id)
            for _ in 0..<100 where downloads.lastReconciliation == nil { try await Task.sleep(for: .milliseconds(50)) }
            let start = ContinuousClock.now
            await downloads.download(song)
            for _ in 0..<1_200 where downloads.state(of: song) != .downloaded {
                if case .failed = downloads.state(of: song) { break }
                try await Task.sleep(for: .milliseconds(100))
            }
            let state = downloads.state(of: song)
            lines.append("LIVE: background-session download of a \(track.container ?? "nil") song: \(state) after \((ContinuousClock.now - start).formatted(.units(allowed: [.seconds, .milliseconds])))")
            for job in downloads.snapshot.jobs { lines.append("LIVE:   job left: \(job.status)") }
            #expect(state == .downloaded)
            let file = try #require(downloads.localFile(for: track.id, in: scope))
            lines.append("LIVE: file .\(file.pathExtension), \(DownloadLocation.size(of: file)) bytes, excluded from backup: \((try? location.root(.pinned).resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup) ?? false)")
            let protection = try FileManager.default.attributesOfItem(atPath: file.path(percentEncoded: false))[.protectionKey] as? FileProtectionType
            lines.append("LIVE: file protection \(protection?.rawValue ?? "none")")

            // Play it with no server at all, on the app's engine (muted).
            let sources = OfflineSources()
            let engine = OwnPlayerEngine(cacheFolder: base.appending(path: "OwnEngine", directoryHint: .isDirectory),
                                         options: EngineOptions(muted: true))
            let coordinator = PlaybackCoordinator(engine: engine, sources: sources, store: nil)
            coordinator.localFiles = downloads
            await coordinator.activate(scope: scope)
            coordinator.play([track])
            for _ in 0..<100 where coordinator.elapsed < 1.5 { try await Task.sleep(for: .milliseconds(50)) }
            lines.append("LIVE: offline playback: status \(coordinator.status), delivery \(String(describing: coordinator.delivery)), elapsed \(String(format: "%.1f", coordinator.elapsed)) s, server requests \(sources.requests)")
            coordinator.seek(to: (track.duration?.timeInterval ?? 60) / 2)
            try await Task.sleep(for: .milliseconds(800))
            lines.append("LIVE: offline seek to the middle: elapsed \(String(format: "%.1f", coordinator.elapsed)) s")
            #expect(coordinator.delivery == .local)
            #expect(coordinator.status == .playing)
            #expect(sources.requests == 0)
            coordinator.pause()
            downloads.attach(nil)
            Attachment.record(lines.joined(separator: "\n"), named: "downloads.txt")
        } catch {
            Attachment.record(lines.joined(separator: "\n"), named: "downloads.txt")
            try? await accounts.signOut(serverID: profile.id, evenIfUnreachable: true)
            throw error
        }
        try await accounts.signOut(serverID: profile.id)
    }
}
