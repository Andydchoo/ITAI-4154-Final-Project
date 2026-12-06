import Foundation

/// Everything that can go wrong while reaching, verifying or signing in to a server,
/// with a user-facing explanation and a suggested next step.
public enum ConnectionError: Error, Equatable, Sendable {
    case invalidURL(ServerURL.ValidationError)
    case insecureTransport(TransportPolicy.Violation)
    /// App Transport Security refused a plain-HTTP load.
    case blockedByATS
    case localNetworkDenied
    case offline
    case timedOut
    case unreachable
    case tlsFailure
    /// The server answered with a redirect, which is never followed.
    case redirected
    /// The address didn't answer like a Jellyfin server.
    case notJellyfin
    case unsupportedServerVersion(String)
    /// The alias answered with a different server `Id` than the account belongs to.
    case serverMismatch
    case invalidCredentials
    case sessionExpired
    case accessDenied
    case serverError(Int)
    case invalidResponse
    /// The Keychain or the profile file couldn't be written.
    case storageFailure
    /// The request is for an account other than the one signed in and connected now (the
    /// account changed, or was signed out, while the caller still held the old one).
    case notCurrentAccount
    /// No server with that ID is set up (it was removed meanwhile).
    case unknownServer
    case cancelled

    /// Maps any error thrown by networking or account code.
    public init(_ error: any Error) {
        switch error {
        case let error as ConnectionError: self = error
        case let error as URLError: self.init(urlError: error)
        case is CancellationError: self = .cancelled
        case is DecodingError: self = .invalidResponse
        case is KeychainError, is CocoaError: self = .storageFailure
        default: self = .unreachable
        }
    }

    init(urlError: URLError) {
        switch urlError.code {
        case .appTransportSecurityRequiresSecureConnection:
            self = .blockedByATS
        case .notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff:
            self = .offline
        case .timedOut:
            self = .timedOut
        case .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed, .networkConnectionLost,
             .resourceUnavailable:
            self = .unreachable
        case .secureConnectionFailed, .serverCertificateHasBadDate, .serverCertificateUntrusted,
             .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid,
             .clientCertificateRejected, .clientCertificateRequired:
            self = .tlsFailure
        case .cancelled:
            self = .cancelled
        case .userAuthenticationRequired:
            self = .sessionExpired
        default:
            self = .unreachable
        }
    }

    /// The caller's account or server is no longer the current one, or the work was
    /// cancelled: nothing to retry and nothing to report for this account.
    var isSuperseded: Bool {
        switch self {
        case .cancelled, .notCurrentAccount, .unknownServer: true
        default: false
        }
    }

    /// Network-level failures where Local Network permission could be the cause.
    var isConnectivityFailure: Bool {
        switch self {
        case .timedOut, .unreachable, .offline: true
        default: false
        }
    }
}

extension ConnectionError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .invalidURL(.empty): "Enter a server address."
        case .invalidURL(.unsupportedScheme): "Use an address that starts with http:// or https://."
        case .invalidURL(.containsCredentials): "Don't put a user name or password in the address."
        case .invalidURL(.containsQueryOrFragment): "Remove everything after ? or # from the address."
        case .invalidURL: "That isn't a valid server address."
        case .insecureTransport(.insecurePublicHost):
            "This address needs HTTPS."
        case .insecureTransport(.insecureNotAllowed):
            "This address uses unencrypted HTTP."
        case .blockedByATS: "iOS allows unencrypted http:// only on your local network."
        case .localNetworkDenied: "FinMusic can't access your local network."
        case .offline: "You're offline."
        case .timedOut: "The server didn't respond in time."
        case .unreachable: "Couldn't reach the server."
        case .tlsFailure: "Couldn't establish a secure connection."
        case .redirected: "The server redirected to a different address."
        case .notJellyfin: "No Jellyfin server answered at this address."
        case .unsupportedServerVersion(let version):
            "This server runs Jellyfin \(version). FinMusic needs \(ServerVersion.minimumSupported) or newer."
        case .serverMismatch: "This address belongs to a different Jellyfin server."
        case .invalidCredentials: "Incorrect user name or password."
        case .sessionExpired: "Your session has expired."
        case .accessDenied: "This account isn't allowed to do that."
        case .serverError(let status): "The server returned an error (\(status))."
        case .invalidResponse: "The server sent an unexpected response."
        case .storageFailure: "FinMusic couldn't save this to secure storage."
        case .notCurrentAccount: "The signed-in account changed."
        case .unknownServer: "This server is no longer set up in FinMusic."
        case .cancelled: "The request was cancelled."
        }
    }

    public var recoverySuggestion: String? {
        switch self {
        case .insecureTransport(.insecurePublicHost):
            "FinMusic uses unencrypted http:// only on your local network, for example 192.168.1.20:8096. Elsewhere, use your server's https:// address."
        case .insecureTransport(.insecureNotAllowed):
            "Turn on “Allow unencrypted connection” for this address, or use HTTPS."
        case .blockedByATS:
            "Use your server's https:// address. With Tailscale, use the HTTPS address from Tailscale Serve."
        case .localNetworkDenied:
            "Turn on Local Network for FinMusic in Settings › Privacy & Security › Local Network."
        case .offline, .timedOut, .unreachable:
            "Check the address and port, that the server is running, and that this iPhone is on the same network or connected to your VPN (such as Tailscale)."
        case .tlsFailure:
            "Check that this port uses HTTPS and that iOS trusts its certificate."
        case .notJellyfin:
            "Check the address and port. Jellyfin usually uses 8096 (http) or 8920 (https), or no port behind a reverse proxy. Include a subfolder if it has one, for example https://example.com/jellyfin."
        case .redirected:
            "Enter the final address directly, for example with https:// instead of http://."
        case .unsupportedServerVersion:
            "Update Jellyfin to \(ServerVersion.minimumSupported) or newer."
        case .serverMismatch:
            "Check the address. If the server was reinstalled, remove it and add it again."
        case .sessionExpired:
            "Sign in again."
        case .invalidCredentials:
            "Use the password you sign in to Jellyfin with. Quick Connect codes and single sign-on aren't supported."
        default:
            nil
        }
    }
}

/// A dotted Jellyfin version such as `10.11.2` or `12.1.0`, compared numerically. A suffix
/// after the numbers (`12.1.0-rc1`) is ignored.
public struct ServerVersion: Comparable, Sendable, CustomStringConvertible {
    public static let minimumSupported = ServerVersion("10.9.0")!
    /// The newest release FinMusic was tested with (major and minor; any patch counts).
    public static let latestTested = ServerVersion("12.1")!

    public let components: [Int]

    public init?(_ string: String) {
        let numbers = string.prefix { $0.isASCII && ($0.isNumber || $0 == ".") }
        let parts = numbers.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        guard parts.allSatisfy({ $0 != nil }) else { return nil }
        components = parts.compactMap { $0 }
    }

    public var description: String { components.map(String.init).joined(separator: ".") }

    /// Every Jellyfin release is 10.0 or later; a lower number (an Emby server, for example)
    /// means the address isn't Jellyfin.
    var isJellyfinNumbering: Bool { components[0] >= 10 }

    /// Newer than the tested major and minor release, e.g. 12.2.0 or 13.0.0 (not 12.1.5).
    public var isNewerThanTested: Bool {
        Self.latestTested.components.lexicographicallyPrecedes(components.prefix(2))
    }

    public static func < (lhs: ServerVersion, rhs: ServerVersion) -> Bool {
        let count = max(lhs.components.count, rhs.components.count)
        let left = lhs.components + Array(repeating: 0, count: count - lhs.components.count)
        let right = rhs.components + Array(repeating: 0, count: count - rhs.components.count)
        return left.lexicographicallyPrecedes(right)
    }

    public static func == (lhs: ServerVersion, rhs: ServerVersion) -> Bool {
        !(lhs < rhs) && !(rhs < lhs)
    }
}
