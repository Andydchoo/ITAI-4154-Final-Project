import Foundation

/// The rows of Settings › About that open a web page or Mail. Each comes from a
/// build setting (`FINMUSIC_PRIVACY_POLICY_URL`, `FINMUSIC_TERMS_URL`, `FINMUSIC_SUPPORT_URL`,
/// `FINMUSIC_SUPPORT_EMAIL`, empty in the committed `Config/Shared.xcconfig`) copied into the
/// Info.plist. A row exists only when its setting holds a usable value.
public struct AboutLinks: Equatable, Sendable {
    public enum Kind: String, CaseIterable, Sendable {
        case privacyPolicy, terms, support, email

        /// The Info.plist key the build setting is copied to.
        public var infoKey: String {
            switch self {
            case .privacyPolicy: "FinMusicPrivacyPolicyURL"
            case .terms: "FinMusicTermsURL"
            case .support: "FinMusicSupportURL"
            case .email: "FinMusicSupportEmail"
            }
        }
    }

    public struct Row: Identifiable, Equatable, Sendable {
        public let kind: Kind
        public let url: URL
        public var id: Kind { kind }
    }

    /// In the order shown: privacy policy, Terms of Use, support page, support email.
    public let rows: [Row]

    public init(info: [String: Any]) {
        rows = Kind.allCases.compactMap { kind in
            let value = info[kind.infoKey] as? String
            let url = kind == .email ? Self.mailURL(value) : Self.webURL(value)
            return url.map { Row(kind: kind, url: $0) }
        }
    }

    /// An HTTPS address. `//` starts a comment in an `.xcconfig` file, so the setting may
    /// leave out `https://` (`example.com/privacy`); any other scheme is refused.
    static func webURL(_ raw: String?) -> URL? {
        guard let value = usable(raw) else { return nil }
        let text = value.contains("://") ? value : "https://" + value
        guard let components = URLComponents(string: text), components.scheme?.lowercased() == "https",
              let host = components.host, host.contains("."),
              components.user == nil, components.password == nil
        else { return nil }
        return components.url
    }

    /// A `mailto:` link for one plain address, with nothing else (no subject or body).
    static func mailURL(_ raw: String?) -> URL? {
        guard let value = usable(raw) else { return nil }
        let parts = value.split(separator: "@", omittingEmptySubsequences: false)
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: ".-_+"))
        guard parts.count == 2, !parts[0].isEmpty, parts[1].contains("."),
              !parts[1].hasPrefix("."), !parts[1].hasSuffix("."),
              parts.allSatisfy({ $0.unicodeScalars.allSatisfy(allowed.contains) })
        else { return nil }
        var components = URLComponents()
        components.scheme = "mailto"
        components.path = value
        return components.url
    }

    /// Trimmed, non-empty, and not an unexpanded `$(SETTING)`.
    private static func usable(_ raw: String?) -> String? {
        guard let value = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !value.isEmpty, !value.contains("$(")
        else { return nil }
        return value
    }
}
