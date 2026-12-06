import Foundation

/// One address of a server (LAN, Tailscale, public HTTPS…). All aliases of a profile must
/// answer `/System/Info/Public` with the profile's `Id` before credentials are sent there.
public struct ServerAlias: Codable, Hashable, Sendable, Identifiable {
    public let id: UUID
    public var url: URL
    /// The user's per-alias opt-in for plain HTTP. Only honored for private hosts.
    public var allowsInsecureHTTP: Bool

    public init(id: UUID = UUID(), url: URL, allowsInsecureHTTP: Bool = false) {
        self.id = id
        self.url = url
        self.allowsInsecureHTTP = allowsInsecureHTTP
    }

    public var isEncrypted: Bool { url.scheme == "https" }

    /// How this address reaches the server, from its host alone (no DNS).
    public var route: NetworkRoute {
        let host = (url.host(percentEncoded: false) ?? "").lowercased()
        if host.hasSuffix(".ts.net") || host.hasSuffix(".ts.net.") { return .tailscale }
        switch HostKind.classify(host) {
        case .tailscale: return .tailscale
        case .publicHost: return .internet
        case .loopback, .privateAddress, .linkLocal, .localDomain, .unqualifiedName: return .localNetwork
        }
    }
}

/// How an address reaches the server, for choosing between verified aliases and for the UI
/// ("Connected via Tailscale").
public enum NetworkRoute: Equatable, Sendable {
    /// A private, link-local, `.local` or unqualified host.
    case localNetwork
    /// Tailscale: `100.64.0.0/10` or a `*.ts.net` name.
    case tailscale
    /// Any other host.
    case internet

    /// Lower is preferred: the local network is fastest and needs no VPN.
    public var preference: Int {
        switch self {
        case .localNetwork: 0
        case .tailscale: 1
        case .internet: 2
        }
    }
}

/// A server and its single account. Holds no secrets: the token is in the `SecretStore`
/// under `tokenKey`. Everything else the app stores per server is scoped by `id`.
public struct ServerProfile: Codable, Equatable, Sendable, Identifiable {
    /// Normalized Jellyfin `ServerId`, the identity all aliases are checked against.
    public let id: String
    public var name: String
    public var version: String
    public var aliases: [ServerAlias]
    /// The signed-in account, or nil after sign-out.
    public var user: AuthenticatedUser?
    /// The address the user chose under "Connect Via"; nil is Automatic (also what a file
    /// saved before the choice existed reads as). It is used whenever it answers as this
    /// server; when it doesn't, the automatic order applies for the time being.
    public var preferredAliasID: UUID?

    public init(
        id: String, name: String, version: String, aliases: [ServerAlias], user: AuthenticatedUser?,
        preferredAliasID: UUID? = nil
    ) {
        self.id = id
        self.name = name
        self.version = version
        self.aliases = aliases
        self.user = user
        self.preferredAliasID = preferredAliasID
    }

    /// The chosen address, if it is still one of this server's.
    public var preferredAlias: ServerAlias? {
        preferredAliasID.flatMap { id in aliases.first { $0.id == id } }
    }

    var tokenKey: String? {
        user.map { SecretKey.token(serverID: id, userID: $0.id) }
    }
}

/// Everything persisted about servers, without secrets.
public struct ServerRegistry: Codable, Equatable, Sendable {
    public var profiles: [ServerProfile]
    public var activeServerID: String?

    public init(profiles: [ServerProfile] = [], activeServerID: String? = nil) {
        self.profiles = profiles
        self.activeServerID = activeServerID
    }

    public var activeProfile: ServerProfile? {
        profiles.first { $0.id == activeServerID }
    }

    public func profile(_ id: String) -> ServerProfile? {
        profiles.first { $0.id == id }
    }
}

enum SecretKey {
    static let deviceID = "device-id"
    static let tokenPrefix = "token."

    static func token(serverID: String, userID: String) -> String {
        "\(tokenPrefix)\(serverID).\(JellyfinID.normalize(userID))"
    }
}
