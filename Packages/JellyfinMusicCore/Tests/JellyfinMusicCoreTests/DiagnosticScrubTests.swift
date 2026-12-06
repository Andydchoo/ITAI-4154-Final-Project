import Foundation
import Testing
@testable import JellyfinMusicCore

@Suite("Diagnostic scrubbing")
struct DiagnosticScrubTests {
    static let token = "0123456789abcdef0123456789abcdef"

    @Test func aURLErrorLosesItsURLHostAndToken() {
        let error = URLError(.timedOut, userInfo: [
            NSURLErrorFailingURLStringErrorKey: "https://jelly.tail1234.ts.net/Audio/\(Self.token)/stream?ApiKey=abc&static=true",
            NSLocalizedDescriptionKey: "The request timed out.",
        ])
        let text = Redactor.describe(error)
        #expect(!text.contains("tail1234"))
        #expect(!text.contains(Self.token))
        #expect(!text.contains("ApiKey=abc"))
        #expect(text.contains("<url>"))
        #expect(text.contains("-1001"))
    }

    @Test(arguments: [
        ("connect to 192.168.1.20 port 8096", "192.168.1.20"),
        ("route via 100.101.102.103", "100.101.102.103"),
        ("peer fe80::1c2b:3aff:fe4d:5e6f%en0", "fe80::1c2b"),
        ("peer 2001:db8:85a3:0:0:8a2e:370:7334", "2001:db8"),
        ("host jelly.local refused", "jelly.local"),
        ("host nas.tail1234.ts.net refused", "tail1234"),
        ("contact me@example.org", "me@example.org"),
        ("server 9f2c4e6a8b0d1f3e5a7c9e1b3d5f7a9c", "9f2c4e6a8b0d1f3e5a7c9e1b3d5f7a9c"),
        ("file /var/mobile/Containers/Data/Application/ABC/Library/x.m4a missing", "/var/mobile"),
        ("file /Users/someone/Library/x missing", "someone"),
        ("Token=\"abc123\"", "abc123"),
    ])
    func removesPersonalData(text: String, leaked: String) {
        #expect(!Redactor.scrub(text).contains(leaked))
    }

    @Test(arguments: [
        "2026-10-26T17:17:11.452 open C349DE57 direct at 0.0 quality original",
        "player waiting 12.5",
        "binaryUUID 1F2E3D4C-5B6A-4978-8695-A4B3C2D1E0F9 offset 12345",
        "SQLite error 19: UNIQUE constraint failed: tracks.id",
        "FinMusic 1.0 (7) com.AC.FinMusic",
    ])
    func keepsHarmlessText(text: String) {
        #expect(Redactor.scrub(text) == text)
    }

    @Test func knownPersonalStringsAreReplaced() {
        let text = Redactor.scrub("Signed in as Andy on Home Server", personal: ["Andy", "Home Server", "x"])
        #expect(text == "Signed in as <name> on <name>")
    }

    @Test func personalStringsMatchWholeWordsOnly() {
        #expect(Redactor.scrub(#"{"appVersion":"1.0","name":"app"}"#, personal: ["app"]) == #"{"appVersion":"1.0","name":"<name>"}"#)
    }
}
