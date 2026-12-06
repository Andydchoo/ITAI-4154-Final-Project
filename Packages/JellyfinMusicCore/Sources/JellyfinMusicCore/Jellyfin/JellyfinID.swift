import CryptoKit
import Foundation

/// Jellyfin item and server IDs: 32 lowercase hex digits on the wire, sometimes GUID-style
/// with dashes or braces. One place normalizes them, checks them before they go into a URL,
/// and turns them into file-name components.
public enum JellyfinID {
    /// Lowercase hex without dashes or braces, so IDs compare equal however the server wrote them.
    public static func normalize(_ id: String) -> String {
        id.lowercased().filter { $0 != "-" && $0 != "{" && $0 != "}" }
    }

    /// Whether `id` may be used in a URL path: hex digits (and dashes), at most 64 characters.
    static func isValid(_ id: String) -> Bool {
        !id.isEmpty && id.count <= 64 && id.allSatisfy { $0.isASCII && ($0.isHexDigit || $0 == "-") }
    }

    /// A file-name component for an ID: the ID itself when it is plain lowercase hex (at most
    /// 64 characters), otherwise its SHA-256, so a server string can never shape a path.
    static func pathComponent(_ id: String) -> String {
        if !id.isEmpty, id.count <= 64, id.allSatisfy({ $0.isASCII && $0.isHexDigit && !$0.isUppercase }) {
            return id
        }
        return SHA256.hash(data: Data(id.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}
