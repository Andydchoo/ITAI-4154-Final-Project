import Foundation
import JellyfinMusicCore
import SwiftUI
import Synchronization
import Testing
import UIKit
@testable import FinMusic

/// Phase 30 (R29-A): pictures of "Connect Via" for a look before the iPhone check. The sample
/// library has no server, so the screens can't be opened in a UI test. This builds a real
/// `AccountsModel` over a server inside the test (two made-up addresses, a local one and a
/// Tailscale-looking one), and renders a server's screen, the Settings rows and the banner
/// in three states: Automatic, a chosen address in use, and another address standing in.
///
/// Opt-in: `FINMUSIC_RENDER_DIR=<folder>` (as `TEST_RUNNER_FINMUSIC_RENDER_DIR` for
/// `xcodebuild test`, on the Simulator, whose apps can write to the Mac's folders). The PNGs
/// go there. The behaviour itself is covered by the package's `AccountsModelTests`.
@Suite("Connect Via render", .serialized)
@MainActor
struct ConnectViaRenderTests {
    nonisolated static let directory = ProcessInfo.processInfo.environment["FINMUSIC_RENDER_DIR"]
    nonisolated static let serverID = "a1b2c3d4e5f60718293a4b5c6d7e8f90"
    nonisolated static let local = "192.168.1.20:8096"
    nonisolated static let tailscale = "music.tailnet-name.ts.net:443"

    /// Answers the few requests connecting needs, at the hosts that are "up".
    nonisolated final class TwoAddressServer: HTTPTransport {
        private let down = Mutex<Set<String>>([])

        func setDown(_ host: String, _ isDown: Bool) {
            down.withLock { if isDown { $0.insert(host) } else { $0.remove(host) } }
        }

        func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            guard let url = request.url, let host = url.host() else { throw URLError(.badURL) }
            let key = "\(host):\(url.port ?? (url.scheme == "https" ? 443 : 80))"
            guard [ConnectViaRenderTests.local, ConnectViaRenderTests.tailscale].contains(key),
                  !down.withLock({ $0.contains(key) })
            else { throw URLError(.cannotConnectToHost) }
            let id = ConnectViaRenderTests.serverID
            let body: String
            switch url.path() {
            case let path where path.hasSuffix("/System/Info/Public"):
                body = #"{"ServerName":"Sample Server","Version":"12.1.0","ProductName":"Jellyfin Server","Id":"\#(id)"}"#
            case let path where path.hasSuffix("/Users/AuthenticateByName"):
                body = #"{"User":{"Name":"listener","Id":"user-1"},"AccessToken":"render-token","ServerId":"\#(id)"}"#
            case let path where path.hasSuffix("/Users/Me"):
                body = #"{"Name":"listener","Id":"user-1"}"#
            case let path where path.hasSuffix("/Items"):
                body = #"{"Items":[],"TotalRecordCount":4321,"StartIndex":0}"#
            default:
                return (Data(), HTTPURLResponse(url: url, statusCode: 404, httpVersion: "HTTP/1.1", headerFields: nil)!)
            }
            return (Data(body.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!)
        }
    }

    @Test(.enabled(if: directory != nil))
    func theThreeStatesOfConnectVia() async throws {
        let directory = URL(fileURLWithPath: try #require(Self.directory))
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let server = TwoAddressServer()
        let accounts = try ServerAccounts(
            transport: server, secrets: InMemorySecretStore(), profiles: InMemoryProfileStore(),
            device: "Render", appVersion: "1.0"
        )
        let model = AccountsModel(accounts: accounts)
        await model.start()
        let found = try await model.discover(address: "http://\(Self.local)", allowsInsecureHTTP: true)
        try await model.signIn(to: found, username: "listener", password: "render")
        try await model.addAlias(address: "https://music.tailnet-name.ts.net", allowsInsecureHTTP: false, to: Self.serverID)
        let chosen = try #require(model.activeProfile?.aliases.first { $0.route == .tailscale })
        #expect(model.addressChoice == .automatic)

        try await render(model, "1-automatic", in: directory)

        try await model.setPreferredAddress(chosen.id, for: Self.serverID)
        #expect(model.addressChoice == .chosen)
        try await render(model, "2-chosen", in: directory)

        server.setDown(Self.tailscale, true)
        await model.networkChanged()
        #expect(model.addressChoice == .fallback(chosen: chosen))
        try await render(model, "3-stand-in", in: directory)

        let banners = VStack(spacing: Spacing.medium) {
            ConnectionBanner(change: .init(alias: chosen))
            if let change = model.addressChange { ConnectionBanner(change: change) }
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .themedBackground()
        try await snapshot(banners, "4-banners", in: directory)
    }

    /// The server's screen, then the Settings rows, in the model's current state.
    private func render(_ model: AccountsModel, _ name: String, in directory: URL) async throws {
        let detail = NavigationStack { ServerDetailView(serverID: Self.serverID) }.environment(model)
        try await snapshot(detail, "\(name)-server", in: directory)
        let settings = NavigationStack {
            List {
                Group {
                    ServerStatusSection(sheet: .constant(nil))
                }
                .themedRows()
            }
            .themedBackground()
            .navigationTitle("Settings")
        }
        .environment(model)
        try await snapshot(settings, "\(name)-settings", in: directory)
    }

    private func snapshot(_ view: some View, _ name: String, in directory: URL) async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: view)
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        // Rows size themselves over a few passes; a picture taken at once shows the first.
        for _ in 0..<3 {
            try await Task.sleep(for: .milliseconds(500))
            window.rootViewController?.view.setNeedsLayout()
            window.layoutIfNeeded()
        }
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        try #require(image.pngData()).write(to: directory.appending(path: "\(name).png"))
    }
}
