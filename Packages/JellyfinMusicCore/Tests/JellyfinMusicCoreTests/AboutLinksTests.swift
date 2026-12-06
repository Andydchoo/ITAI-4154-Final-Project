import Foundation
import Testing
@testable import JellyfinMusicCore

/// Phase 17 (N2/O6): Settings › About shows a link row only when its build setting is set.
@Suite("About links")
struct AboutLinksTests {
    static let all: [String: String] = [
        "FinMusicPrivacyPolicyURL": "https://finmusic.example.org/privacy",
        "FinMusicTermsURL": "finmusic.example.org/terms",
        "FinMusicSupportURL": "https://finmusic.example.org/support?from=app",
        "FinMusicSupportEmail": "support@finmusic.example.org",
    ]

    @Test func noRowsWhenNothingIsSet() {
        #expect(AboutLinks(info: [:]).rows.isEmpty)
        let empty = Dictionary(uniqueKeysWithValues: AboutLinks.Kind.allCases.map { ($0.infoKey, " ") })
        #expect(AboutLinks(info: empty).rows.isEmpty)
    }

    @Test func everySetValueBecomesARowInOrder() {
        let rows = AboutLinks(info: Self.all).rows
        #expect(rows.map(\.kind) == [.privacyPolicy, .terms, .support, .email])
        #expect(rows.map(\.url.absoluteString) == [
            "https://finmusic.example.org/privacy",
            "https://finmusic.example.org/terms",
            "https://finmusic.example.org/support?from=app",
            "mailto:support@finmusic.example.org",
        ])
    }

    @Test func onlyTheSetRowsAppear() {
        let rows = AboutLinks(info: ["FinMusicPrivacyPolicyURL": "finmusic.example.org/privacy", "FinMusicTermsURL": ""]).rows
        #expect(rows.map(\.kind) == [.privacyPolicy])
    }

    @Test(arguments: [
        "http://finmusic.example.org/privacy",
        "javascript:alert(1)",
        "ftp://finmusic.example.org/terms",
        "https://user:secret@finmusic.example.org/",
        "https://localhost/privacy",
        "$(FINMUSIC_PRIVACY_POLICY_URL)",
        "not a web address",
    ])
    func unusableWebAddressesAreHidden(_ value: String) {
        #expect(AboutLinks(info: ["FinMusicPrivacyPolicyURL": value]).rows.isEmpty)
    }

    @Test(arguments: [
        "support",
        "@finmusic.example.org",
        "support@localhost",
        "support@finmusic.example.org?subject=hi",
        "a@b@finmusic.example.org",
        "support@.example.org",
        "support me@finmusic.example.org",
        "$(FINMUSIC_SUPPORT_EMAIL)",
    ])
    func unusableEmailAddressesAreHidden(_ value: String) {
        #expect(AboutLinks(info: ["FinMusicSupportEmail": value]).rows.isEmpty)
    }

    /// The committed configuration ships with every row hidden, so no address (and never a
    /// personal email) is in the repository; real values go in the gitignored local config.
    @Test func committedConfigurationLeavesEveryRowEmpty() throws {
        let root = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../../")
        let shared = try String(contentsOf: root.appending(path: "Config/Shared.xcconfig"), encoding: .utf8)
        let settings = ["FINMUSIC_PRIVACY_POLICY_URL", "FINMUSIC_TERMS_URL", "FINMUSIC_SUPPORT_URL", "FINMUSIC_SUPPORT_EMAIL"]
        for setting in settings {
            let lines = shared.split(separator: "\n").filter { $0.hasPrefix(setting + " ") || $0.hasPrefix(setting + "=") }
            #expect(lines.count == 1, "\(setting) is declared once")
            #expect(lines.first?.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).last?.trimmingCharacters(in: .whitespaces) == "",
                    "\(setting) is empty")
        }
        let plist = try String(contentsOf: root.appending(path: "Config/FinMusic-Info.plist"), encoding: .utf8)
        for (kind, setting) in zip(AboutLinks.Kind.allCases, settings) {
            #expect(plist.contains("<key>\(kind.infoKey)</key>\n\t<string>$(\(setting))</string>"), "\(kind)")
        }
    }
}
