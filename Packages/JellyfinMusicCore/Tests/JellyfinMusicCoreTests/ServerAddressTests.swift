import Foundation
import Testing
@testable import JellyfinMusicCore

@Suite("Server URL validation")
struct ServerURLTests {
    @Test(arguments: [
        ("https://music.example.com", "https://music.example.com"),
        ("  https://Music.Example.com/  ", "https://music.example.com"),
        ("music.example.com", "https://music.example.com"),
        ("192.168.1.20:8096", "https://192.168.1.20:8096"),
        ("HTTP://192.168.1.20:8096/", "http://192.168.1.20:8096"),
        ("https://example.com/jellyfin/", "https://example.com/jellyfin"),
    ])
    func normalizes(input: String, expected: String) throws {
        #expect(try ServerURL.parse(input).absoluteString == expected)
    }

    @Test(arguments: [
        ("", ServerURL.ValidationError.empty),
        ("   ", .empty),
        ("ftp://example.com", .unsupportedScheme),
        ("file:///etc/passwd", .unsupportedScheme),
        ("https://", .missingHost),
        ("https://user:pass@example.com", .containsCredentials),
        ("https://user@example.com", .containsCredentials),
        ("https://example.com/?api_key=1", .containsQueryOrFragment),
        ("https://example.com/#x", .containsQueryOrFragment),
        ("https://exa mple.com", .malformed),
    ])
    func rejects(input: String, expected: ServerURL.ValidationError) {
        #expect(throws: expected) { try ServerURL.parse(input) }
    }

    @Test func endpointPathsKeepTheBasePath() throws {
        let base = try ServerURL.parse("https://example.com/jellyfin")
        #expect(base.appending(path: "System/Info/Public").absoluteString
            == "https://example.com/jellyfin/System/Info/Public")
    }
}

@Suite("Host classification")
struct HostKindTests {
    @Test(arguments: [
        ("127.0.0.1", HostKind.loopback),
        ("localhost", .loopback),
        ("::1", .loopback),
        ("[::1]", .loopback),
        ("10.0.0.5", .privateAddress),
        ("172.16.0.1", .privateAddress),
        ("172.31.255.255", .privateAddress),
        ("192.168.1.20", .privateAddress),
        ("fd00::1", .privateAddress),
        ("fd7a:115c:a1e0::1", .privateAddress),
        ("169.254.10.1", .linkLocal),
        ("fe80::1", .linkLocal),
        ("fe80::1%en0", .linkLocal),
        ("100.64.0.1", .tailscale),
        ("100.101.102.103", .tailscale),
        ("100.127.255.255", .tailscale),
        ("jellyfin.local", .localDomain),
        ("Jellyfin.LOCAL.", .localDomain),
        ("jellyfin", .unqualifiedName),
    ])
    func classifiesPrivateHosts(host: String, expected: HostKind) {
        #expect(HostKind.classify(host) == expected)
        #expect(HostKind.classify(host).isPrivate)
    }

    @Test(arguments: [
        "8.8.8.8", "172.32.0.1", "172.15.0.1", "192.169.0.1", "100.63.255.255", "100.128.0.1",
        "2001:4860::8888", "music.example.com", "host.tailnet-name.ts.net",
        "192.168.1.1.example.com", "10.example.com", "local", "notlocal.example",
        "010.0.0.1", "10.1", "10.0.0.256", "",
    ])
    func classifiesPublicHosts(host: String) {
        // "local" alone is an unqualified name, which the policy treats as private.
        if host == "local" {
            #expect(HostKind.classify(host) == .unqualifiedName)
        } else {
            #expect(HostKind.classify(host) == .publicHost, "\(host)")
        }
    }
}

@Suite("Transport policy")
struct TransportPolicyTests {
    @Test(arguments: ["https://music.example.com", "https://host.tailnet.ts.net", "https://192.168.1.2:8920"])
    func allowsHTTPSWithoutOptIn(string: String) throws {
        try TransportPolicy.check(url: try #require(URL(string: string)), allowsInsecureHTTP: false)
    }

    @Test(arguments: ["http://192.168.1.20:8096", "http://100.101.102.103:8096", "http://jellyfin.local:8096",
                      "http://jellyfin:8096", "http://[fe80::1]:8096"])
    func allowsPrivateHTTPOnlyWithOptIn(string: String) throws {
        let url = try #require(URL(string: string))
        try TransportPolicy.check(url: url, allowsInsecureHTTP: true)
        #expect(throws: TransportPolicy.Violation.insecureNotAllowed) {
            try TransportPolicy.check(url: url, allowsInsecureHTTP: false)
        }
        #expect(TransportPolicy.canOptIntoInsecureHTTP(url))
    }

    @Test(arguments: ["http://music.example.com", "http://host.tailnet.ts.net:8096", "http://8.8.8.8"])
    func refusesPublicHTTPEvenWithOptIn(string: String) throws {
        let url = try #require(URL(string: string))
        #expect(throws: TransportPolicy.Violation.insecurePublicHost) {
            try TransportPolicy.check(url: url, allowsInsecureHTTP: true)
        }
        #expect(!TransportPolicy.canOptIntoInsecureHTTP(url))
    }
}
