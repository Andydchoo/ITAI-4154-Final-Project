import CryptoKit
import Foundation

/// Identifies a server + account in widget data and deep links without naming either: the
/// first 16 bytes of SHA-256 over the normalized server and user IDs, as hex. The app
/// compares it with the signed-in account's; the raw IDs never leave the app.
public struct WidgetScopeID: RawRepresentable, Hashable, Codable, Sendable {
    public let rawValue: String

    /// Only 32 lowercase hex characters are accepted.
    public init?(rawValue: String) {
        guard rawValue.count == 32, rawValue.allSatisfy({ $0.isHexDigit && !$0.isUppercase }) else { return nil }
        self.rawValue = rawValue
    }

    /// From already normalized IDs (`LibraryScope` normalizes them).
    public init(serverID: String, userID: String) {
        let digest = SHA256.hash(data: Data("\(serverID)\n\(userID)".utf8))
        rawValue = digest.prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    public init(from decoder: any Decoder) throws {
        let value = try decoder.singleValueContainer().decode(String.self)
        guard let id = WidgetScopeID(rawValue: value) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Not a scope ID"))
        }
        self = id
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

/// The places a widget (or any `finmusic://` link) can open. Links only navigate: none of
/// them plays, changes or deletes anything, since any app or web page can open a URL
/// scheme. Links to an account's items carry its scope and are refused for another one.
///
/// - `finmusic://now-playing`
/// - `finmusic://playlists`
/// - `finmusic://favorites?scope=<scope>`
/// - `finmusic://playlist/<id>?scope=<scope>`
/// - `finmusic://album/<id>?scope=<scope>`
public enum DeepLink: Hashable, Sendable {
    case nowPlaying
    case playlists
    case favorites(scope: WidgetScopeID)
    case playlist(id: String, scope: WidgetScopeID)
    case album(id: String, scope: WidgetScopeID)

    public static let scheme = "finmusic"

    /// The account the link belongs to (nil: any account).
    public var scope: WidgetScopeID? {
        switch self {
        case .nowPlaying, .playlists: nil
        case .favorites(let scope), .playlist(_, let scope), .album(_, let scope): scope
        }
    }

    public var url: URL {
        var components = URLComponents()
        components.scheme = Self.scheme
        switch self {
        case .nowPlaying:
            components.host = "now-playing"
        case .playlists:
            components.host = "playlists"
        case .favorites(let scope):
            components.host = "favorites"
            components.queryItems = [URLQueryItem(name: "scope", value: scope.rawValue)]
        case .playlist(let id, let scope):
            components.host = "playlist"
            components.path = "/" + id
            components.queryItems = [URLQueryItem(name: "scope", value: scope.rawValue)]
        case .album(let id, let scope):
            components.host = "album"
            components.path = "/" + id
            components.queryItems = [URLQueryItem(name: "scope", value: scope.rawValue)]
        }
        return components.url!
    }

    /// Nil for anything that isn't exactly one of the forms above (other schemes, unknown
    /// places, malformed IDs or scopes).
    public init?(url: URL) {
        guard url.scheme?.lowercased() == Self.scheme,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.user == nil, components.password == nil, components.port == nil,
              components.fragment == nil, let host = components.host?.lowercased()
        else { return nil }
        let path = components.path.split(separator: "/", omittingEmptySubsequences: false).dropFirst()
        let items = components.queryItems ?? []
        guard Set(items.map(\.name)).count == items.count, items.allSatisfy({ $0.name == "scope" }) else { return nil }
        let scope = items.first?.value.flatMap(WidgetScopeID.init(rawValue:))
        if !items.isEmpty, scope == nil { return nil }

        switch host {
        case "now-playing", "playlists":
            guard path.isEmpty, items.isEmpty else { return nil }
            self = host == "playlists" ? .playlists : .nowPlaying
        case "favorites":
            guard path.isEmpty, let scope else { return nil }
            self = .favorites(scope: scope)
        case "playlist", "album":
            guard path.count == 1, let id = path.first.map(String.init), Self.isItemID(id), let scope else { return nil }
            self = host == "album" ? .album(id: id, scope: scope) : .playlist(id: id, scope: scope)
        default:
            return nil
        }
    }

    /// Jellyfin item IDs: 32 hex characters, or a GUID with dashes.
    public static func isItemID(_ id: String) -> Bool {
        (1...64).contains(id.count) && id.allSatisfy { $0.isASCII && ($0.isHexDigit || $0 == "-") }
    }

    public enum Resolution: Equatable, Sendable {
        case open(DeepLink)
        /// The link belongs to another server or account than the signed-in one.
        case otherAccount
        /// It belongs to an account, and none is signed in.
        case signedOut
    }

    /// Checks the link's scope against the signed-in account's.
    public func resolve(signedIn current: WidgetScopeID?) -> Resolution {
        guard let scope else { return .open(self) }
        guard let current else { return .signedOut }
        return scope == current ? .open(self) : .otherAccount
    }
}

extension DeepLink: Codable {
    public init(from decoder: any Decoder) throws {
        let value = try decoder.singleValueContainer().decode(URL.self)
        guard let link = DeepLink(url: value) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Not a FinMusic link"))
        }
        self = link
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(url)
    }
}
