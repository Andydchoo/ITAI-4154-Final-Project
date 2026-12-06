import Foundation

/// Stricter scrubbing for text that may leave the app's own logic: public log interpolations
/// of errors and everything in an exported diagnostics file. On top of `redact(_:)` (secrets)
/// it removes personal data: URLs, host names and IP addresses, email addresses, Jellyfin's
/// 32-hex IDs, file paths, and any extra strings the caller knows are personal (server and
/// user names, alias hosts). Dashed UUIDs stay: crash reports need the binary UUIDs.
extension Redactor {
    /// The text with secrets and personal data replaced by `<url>`, `<host>`, `<ip>`,
    /// `<email>`, `<id>`, `<path>` and `<name>`.
    public static func scrub(_ text: String, personal: [String] = []) -> String {
        var result = redact(text)
        // Known personal strings first (longest first, so a host isn't cut by a shorter name),
        // as whole words only, so a short name can't break up JSON keys or other words.
        for value in Set(personal.filter { $0.count >= 3 }).sorted(by: { $0.count > $1.count }) {
            let pattern = #"(?<![\p{L}\p{N}_])"# + NSRegularExpression.escapedPattern(for: value) + #"(?![\p{L}\p{N}_])"#
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { continue }
            result = regex.stringByReplacingMatches(
                in: result, range: NSRange(result.startIndex..., in: result), withTemplate: "<name>"
            )
        }
        for rule in scrubRules {
            let range = NSRange(result.startIndex..., in: result)
            result = rule.regex.stringByReplacingMatches(in: result, range: range, withTemplate: rule.template)
        }
        return result
    }

    /// An error's description for a log line or a diagnostics file, scrubbed.
    public static func describe(_ error: any Error) -> String {
        scrub(String(describing: error))
    }

    private struct ScrubRule {
        let regex: NSRegularExpression
        let template: String

        init(_ pattern: String, _ template: String) {
            // The patterns are constants, so a failure here is a programming error.
            regex = try! NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
            self.template = template
        }
    }

    private static let scrubRules: [ScrubRule] = [
        // Any URL with a scheme, e.g. NSErrorFailingURLStringKey=https://host:8096/Items/….
        ScrubRule(#"\b[a-z][a-z0-9+.-]*://[^\s"'<>,;)}\]]*"#, "<url>"),
        // File paths in the app's container, the Mac's home folders or temporary folders.
        ScrubRule(#"(?:file:)?(?:/private)?/(?:var|Users|tmp|Volumes)/[^\s"'<>,;)}\]]*"#, "<path>"),
        ScrubRule(#"[a-z0-9._%+-]+@[a-z0-9-]+(?:\.[a-z0-9-]+)+"#, "<email>"),
        // Tailscale MagicDNS and mDNS names.
        ScrubRule(#"\b[a-z0-9-]+(?:\.[a-z0-9-]+)*\.(?:ts\.net|local)\b"#, "<host>"),
        ScrubRule(#"\b(?:25[0-5]|2[0-4]\d|1?\d?\d)(?:\.(?:25[0-5]|2[0-4]\d|1?\d?\d)){3}\b"#, "<ip>"),
        // IPv6, full form or compressed with "::" (not times such as 17:17:11).
        ScrubRule(#"\b(?:[0-9a-f]{1,4}:){4,7}[0-9a-f]{1,4}\b"#, "<ip>"),
        ScrubRule(#"(?<![0-9a-z:])(?:[0-9a-f]{1,4}:){1,6}:(?:[0-9a-f]{1,4}(?::[0-9a-f]{1,4})*)?(?![0-9a-z:])"#, "<ip>"),
        // Jellyfin server, user and item IDs (and FinMusic's DeviceId): 32 hex digits.
        ScrubRule(#"\b[0-9a-f]{32}\b"#, "<id>"),
    ]
}
