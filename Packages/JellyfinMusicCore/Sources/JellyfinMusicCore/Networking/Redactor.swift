import Foundation

/// Scrubs secrets from anything that might be logged: URLs, header dictionaries and
/// free text such as request/response bodies. Every networking log line goes through here.
///
/// Matching is case-insensitive and covers the `api_key`/`ApiKey` query items, the
/// `Authorization`, `X-Emby-Authorization`, `X-Emby-Token` and `X-MediaBrowser-Token`
/// headers, `Token="…"` fragments, access tokens in JSON, and password fields.
public enum Redactor {
    /// Needs no percent-encoding, so it reads the same inside URLs.
    public static let placeholder = "REDACTED"

    /// Lowercased header names whose whole value is a secret.
    static let sensitiveHeaders: Set<String> = [
        "authorization", "x-emby-authorization", "x-emby-token", "x-mediabrowser-token",
    ]

    /// Lowercased query, form and JSON field names whose value is a secret.
    static let sensitiveFields: Set<String> = [
        "api_key", "apikey", "accesstoken", "access_token", "token",
        "pw", "password", "currentpw", "newpw", "currentpassword", "newpassword",
    ]

    public static func redact(_ url: URL) -> String {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return redact(url.absoluteString)
        }
        if components.password != nil {
            components.password = placeholder
        }
        if let items = components.queryItems {
            components.queryItems = items.map { item in
                sensitiveFields.contains(item.name.lowercased())
                    ? URLQueryItem(name: item.name, value: placeholder)
                    : item
            }
        }
        // The text pass also catches tokens hidden in paths or malformed queries.
        return redact(components.string ?? url.absoluteString)
    }

    public static func redact(headers: [String: String]) -> [String: String] {
        var result: [String: String] = [:]
        for (name, value) in headers {
            result[name] = sensitiveHeaders.contains(name.lowercased()) ? placeholder : redact(value)
        }
        return result
    }

    public static func redact(body: Data) -> String {
        redact(String(decoding: body, as: UTF8.self))
    }

    public static func redact(_ text: String) -> String {
        var result = text
        for rule in rules {
            let range = NSRange(result.startIndex..., in: result)
            result = rule.regex.stringByReplacingMatches(
                in: result, range: range, withTemplate: rule.template
            )
        }
        return result
    }

    private struct Rule {
        let regex: NSRegularExpression
        let template: String

        init(_ pattern: String, _ template: String) {
            // The patterns are constants, so a failure here is a programming error.
            regex = try! NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
            self.template = template
        }
    }

    private static var fieldAlternation: String {
        sensitiveFields.sorted().map(NSRegularExpression.escapedPattern(for:)).joined(separator: "|")
    }

    private static var headerAlternation: String {
        sensitiveHeaders.sorted().map(NSRegularExpression.escapedPattern(for:)).joined(separator: "|")
    }

    private static let rules: [Rule] = [
        // Header lines, e.g. "X-Emby-Token: abc" in a dumped request.
        Rule(#"(^|[\r\n])([ \t]*(?:\#(headerAlternation))[ \t]*:)[^\r\n]*"#, "$1$2 \(placeholder)"),
        // JSON string fields, e.g. "Pw":"secret" or "AccessToken": "abc".
        Rule(#"("(?:\#(fieldAlternation))"\s*:\s*)"(?:[^"\\]|\\.)*""#, "$1\"\(placeholder)\""),
        // MediaBrowser header fragments, quoted or not: Token="abc" / Token=abc.
        // Not after ?, & or ;, where the query rule below applies instead.
        Rule(#"((?<![?&;])\bToken\s*=\s*)(?:"[^"]*"|[^,\s&"]+)"#, "$1\"\(placeholder)\""),
        // Query and form fields, e.g. ?api_key=abc&x=1 or Pw=secret. Quoted values were
        // handled above.
        Rule(#"((?:^|[?&;\s])(?:\#(fieldAlternation))=)(?!")[^&;#\s"]*"#, "$1\(placeholder)"),
    ]
}
