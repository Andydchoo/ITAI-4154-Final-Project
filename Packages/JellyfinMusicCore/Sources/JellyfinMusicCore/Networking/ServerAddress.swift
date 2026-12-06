import Foundation

/// Normalizes and validates a server address typed by the user.
public enum ServerURL {
    public enum ValidationError: Error, Equatable, Sendable {
        case empty
        case malformed
        case unsupportedScheme
        case missingHost
        case containsCredentials
        case containsQueryOrFragment
    }

    /// Accepts `host`, `host:port`, `http(s)://host[:port][/base/path]`. Without a scheme,
    /// HTTPS is assumed. The result has a lowercased scheme and host and no trailing slash,
    /// so the same server typed twice compares equal.
    public static func parse(_ input: String) throws(ValidationError) -> URL {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw .empty }
        if !text.contains("://") {
            text = "https://" + text
        }
        guard var components = URLComponents(string: text) else { throw .malformed }
        guard let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            throw .unsupportedScheme
        }
        guard let host = components.host, !host.isEmpty else { throw .missingHost }
        guard components.user == nil, components.password == nil else { throw .containsCredentials }
        guard components.query == nil, components.fragment == nil else { throw .containsQueryOrFragment }

        components.scheme = scheme
        components.host = host.lowercased()
        while components.path.hasSuffix("/") {
            components.path.removeLast()
        }
        guard let url = components.url else { throw .malformed }
        return url
    }
}

/// What kind of network a host name or IP literal points at, judged from the text alone.
///
/// This decides whether plain HTTP may carry credentials (see `TransportPolicy`). It is a
/// conservative syntactic check: names that need DNS to classify, including `*.ts.net`
/// MagicDNS names, count as public.
public enum HostKind: Equatable, Sendable {
    case loopback
    /// RFC 1918 IPv4 (10/8, 172.16/12, 192.168/16) or IPv6 unique local (fc00::/7).
    case privateAddress
    /// IPv4 169.254/16 or IPv6 fe80::/10.
    case linkLocal
    /// Tailscale CGNAT range 100.64.0.0/10.
    case tailscale
    /// mDNS `.local` name.
    case localDomain
    /// A name without dots, e.g. a MagicDNS short name.
    case unqualifiedName
    case publicHost

    public var isPrivate: Bool { self != .publicHost }

    public static func classify(_ rawHost: String) -> HostKind {
        var host = rawHost.lowercased()
        if host.hasPrefix("["), host.hasSuffix("]") {
            host = String(host.dropFirst().dropLast())
        }
        if host.hasSuffix(".") {
            host.removeLast()
        }
        guard !host.isEmpty else { return .publicHost }

        if let octets = ipv4Octets(host) {
            switch (octets[0], octets[1]) {
            case (127, _): return .loopback
            case (10, _), (172, 16...31), (192, 168): return .privateAddress
            case (169, 254): return .linkLocal
            case (100, 64...127): return .tailscale
            default: return .publicHost
            }
        }
        if let bytes = ipv6Bytes(host) {
            if bytes == [UInt8](repeating: 0, count: 15) + [1] { return .loopback }
            if bytes[0] == 0xfe, bytes[1] & 0xc0 == 0x80 { return .linkLocal }
            if bytes[0] & 0xfe == 0xfc { return .privateAddress }
            return .publicHost
        }
        if host.contains(":") { return .publicHost }  // Not a valid IPv6 literal.
        if host == "localhost" { return .loopback }
        if host.hasSuffix(".local") { return .localDomain }
        if !host.contains(".") { return .unqualifiedName }
        return .publicHost
    }

    /// Strict dotted-quad parsing; rejects shorthand forms like `10.1` or octal `010.0.0.1`.
    private static func ipv4Octets(_ host: String) -> [Int]? {
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }
        var octets: [Int] = []
        for part in parts {
            guard (1...3).contains(part.count), part.allSatisfy(\.isASCII), part.allSatisfy(\.isNumber),
                  !(part.count > 1 && part.hasPrefix("0")),
                  let value = Int(part), value <= 255
            else { return nil }
            octets.append(value)
        }
        return octets
    }

    private static func ipv6Bytes(_ host: String) -> [UInt8]? {
        // Drop a zone index such as "%en0" in "fe80::1%en0".
        let address = host.split(separator: "%", maxSplits: 1).first.map(String.init) ?? host
        var storage = in6_addr()
        guard inet_pton(AF_INET6, address, &storage) == 1 else { return nil }
        return withUnsafeBytes(of: &storage) { Array($0) }
    }
}

/// Whether credentials or a token may be sent to an alias.
///
/// HTTPS is always allowed. Plain HTTP is allowed only when the user opted in for that
/// alias **and** the host is private (see `HostKind`). The server-identity check in
/// `ServerAccounts` catches misconfiguration but does not authenticate the server over
/// plain HTTP; only HTTPS (or a WireGuard tunnel such as Tailscale) protects against an
/// attacker on the path.
public enum TransportPolicy {
    public enum Violation: Error, Equatable, Sendable {
        /// HTTP to a host that is not private. The user can't opt in to this.
        case insecurePublicHost
        /// HTTP to a private host without the per-alias opt-in.
        case insecureNotAllowed
    }

    public static func check(url: URL, allowsInsecureHTTP: Bool) throws(Violation) {
        guard url.scheme?.lowercased() != "https" else { return }
        guard let host = url.host(), HostKind.classify(host).isPrivate else { throw .insecurePublicHost }
        guard allowsInsecureHTTP else { throw .insecureNotAllowed }
    }

    /// True if the user may enable "allow unencrypted connection" for this URL.
    public static func canOptIntoInsecureHTTP(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "http", let host = url.host() else { return false }
        return HostKind.classify(host).isPrivate
    }
}
