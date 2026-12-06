import Foundation
import JellyfinMusicCore
import Testing

/// Measures which server addresses App Transport Security lets through, inside the app
/// process (so the app's real Info.plist applies). Opt-in: `scripts/test-live.sh` passes
/// `JF_ATS_URLS` (space-separated base URLs) as `TEST_RUNNER_JF_ATS_URLS`. Each URL gets one
/// unauthenticated `GET /System/Info/Public`. Results are attached to the test result as
/// `ats-matrix.txt` (not asserted, because they are measurements); `scripts/test-live.sh`
/// exports and prints them. Record them in docs/ARCHITECTURE.md.
@Suite("ATS matrix")
struct ATSMatrixTests {
    static let urls = (ProcessInfo.processInfo.environment["JF_ATS_URLS"] ?? "")
        .split(separator: " ").map(String.init)

    @Test(.enabled(if: !urls.isEmpty, "JF_ATS_URLS not set"))
    func measure() async throws {
        let ats = Bundle.main.object(forInfoDictionaryKey: "NSAppTransportSecurity") as? [String: Any] ?? [:]
        var lines = ["ATS-MATRIX: NSAppTransportSecurity = \(ats)"]
        let transport = URLSessionTransport()
        for (index, string) in Self.urls.enumerated() {
            let url = try #require(URL(string: string))
            var request = URLRequest(url: url.appending(path: "System/Info/Public"))
            request.timeoutInterval = 8
            let outcome: String
            do {
                let (_, response) = try await transport.send(request)
                outcome = "allowed (HTTP \(response.statusCode))"
            } catch let error as URLError {
                outcome = error.code == .appTransportSecurityRequiresSecureConnection
                    ? "BLOCKED by ATS (-1022)" : "failed, URLError \(error.code.rawValue)"
            }
            // The kind, not the host, so the output can be pasted into the docs as-is.
            let kind = HostKind.classify(url.host() ?? "")
            lines.append("ATS-MATRIX: #\(index + 1) \(url.scheme ?? "?") \(kind): \(outcome)")
        }
        Attachment.record(lines.joined(separator: "\n"), named: "ats-matrix.txt")
    }
}
