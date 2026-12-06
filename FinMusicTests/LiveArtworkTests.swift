import Foundation
@testable import FinMusic
@testable import JellyfinMusicCore
import MediaPlayer
import Testing
import UIKit

/// The player's artwork path inside the app on iOS, against the real server (read-only):
/// account model → coordinator → `ArtworkStore` (disk cache since Phase 07) → `UIImage`, plus the
/// Lock Screen artwork.
/// Opt-in: runs only with `JF_TEST_URL`/`JF_TEST_USER`/`JF_TEST_PASSWORD` (forwarded as
/// `TEST_RUNNER_…` by `LIVE_APP=1 scripts/test-live.sh`). Records only sizes and counts, as the
/// attachment `artwork.txt`.
@Suite("Live artwork in the app", .serialized)
@MainActor
struct LiveArtworkTests {
    nonisolated static let env = ProcessInfo.processInfo.environment
    nonisolated static let configured = ["JF_TEST_URL", "JF_TEST_USER", "JF_TEST_PASSWORD"].allSatisfy { !(env[$0] ?? "").isEmpty }

    @Test(.enabled(if: configured, "JF_TEST_* not set"))
    func playerArtworkLoads() async throws {
        let accounts = try ServerAccounts(
            transport: URLSessionTransport(), secrets: InMemorySecretStore(), profiles: InMemoryProfileStore(),
            device: "FinMusic live artwork test", appVersion: "0.0"
        )
        let server = try await accounts.discover(address: try #require(Self.env["JF_TEST_URL"]), allowsInsecureHTTP: true)
        let profile = try await accounts.signIn(
            to: server, username: try #require(Self.env["JF_TEST_USER"]), password: try #require(Self.env["JF_TEST_PASSWORD"])
        )
        do {
            let model = AccountsModel(accounts: accounts)
            await model.start()
            let connection = try #require(model.connection)
            let library = try await accounts.libraryClient(for: connection)
            let page = try await library.tracks(PageRequest(startIndex: 0, limit: 200), changedSince: nil)
            var albums = Set<String>()
            let tracks = page.items.filter { $0.imageTag != nil && albums.insert($0.albumID ?? $0.id).inserted }.prefix(4).map {
                Track(id: $0.id, title: $0.title, artistName: $0.artistName, albumID: $0.albumID, albumTitle: $0.albumTitle,
                      trackNumber: $0.trackNumber, discNumber: $0.discNumber, duration: nil, imageTag: $0.imageTag,
                      container: $0.container)
            }
            try #require(!tracks.isEmpty)

            let cacheBase = FileManager.default.temporaryDirectory.appending(path: "LiveArtworkTests-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: cacheBase) }
            // The app's engine; nothing is played here.
            let engine = OwnPlayerEngine(cacheFolder: cacheBase.appending(path: "OwnEngine", directoryHint: .isDirectory),
                                         options: EngineOptions(muted: true))
            let coordinator = PlaybackCoordinator(engine: engine, sources: model, store: nil)
            await coordinator.activate(scope: model.libraryScope)
            let store = ArtworkStore(coordinator: coordinator, cacheBase: cacheBase, limit: DownloadSettings().artworkCacheLimit)
            var loaded = 0
            var lines: [String] = []
            for track in tracks {
                let row = await store.image(for: track, size: .row)
                let header = await store.image(for: track, size: .header)
                lines.append("LIVE: app artwork row \(row.map { "\(Int($0.size.width))x\(Int($0.size.height))" } ?? "nil"), header \(header.map { "\(Int($0.size.width))x\(Int($0.size.height))" } ?? "nil")")
                if row == nil || header == nil {
                    lines.append("LIVE:   diagnosis: \(await Self.diagnose(track, accounts: accounts, connection: connection))")
                }
                if row != nil, let header {
                    loaded += 1
                    let artwork = PlaybackSystem.lockScreenArtwork(header)
                    let drawn = await Task.detached { artwork.image(at: CGSize(width: 300, height: 300)) != nil }.value
                    #expect(drawn)
                }
            }
            lines.append("LIVE: app artwork loaded for \(loaded)/\(tracks.count) albums")
            // Both sizes of each album are now in the disk cache (Phase 07).
            let cached = await store.cache.usage()
            lines.append("LIVE: app artwork disk cache \(cached) B")
            #expect(cached > 0)
            Attachment.record(lines.joined(separator: "\n"), named: "artwork.txt")
            #expect(loaded == tracks.count)
        } catch {
            try? await accounts.signOut(serverID: profile.id, evenIfUnreachable: true)
            throw error
        }
        try await accounts.signOut(serverID: profile.id)
    }

    /// The same request without the client's nil-on-failure, to see what went wrong.
    private static func diagnose(_ track: Track, accounts: ServerAccounts, connection: ActiveConnection) async -> String {
        do {
            let client = try #require(try await accounts.streamClient(for: connection) as? JellyfinStreamClient)
            let artwork = try #require(ArtworkRequest(serverID: client.serverIdentifier, itemID: track.albumID ?? track.id,
                                                      tag: track.imageTag, size: .header))
            var request = try client.api.authorizedRequest(client.alias, path: "x", token: client.token)
            request.url = artwork.url(on: client.alias.url)
            request.setValue("image/*", forHTTPHeaderField: "Accept")
            let (data, response) = try await client.api.transport.send(request)
            return "alias \(client.alias.url.scheme ?? "?"), status \(response.statusCode), \(response.value(forHTTPHeaderField: "Content-Type") ?? "-"), \(data.count) B, UIImage \(UIImage(data: data) != nil)"
        } catch {
            return "error \(Redactor.redact(String(describing: error)))"
        }
    }
}
