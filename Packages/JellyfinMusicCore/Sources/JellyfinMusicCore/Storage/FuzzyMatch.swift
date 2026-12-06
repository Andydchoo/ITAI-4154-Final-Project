import Foundation

/// Typo tolerance for search: how far a typed word may be from a word of the
/// library, measured as edits (insert, delete, substitute, or swap two neighbors).
enum FuzzyMatch {
    /// Edits allowed for a typed word of `length` characters: none for one or two (too many
    /// false matches), one from 3 characters, two from 7. Only the typo pass's corrections
    /// use it, and a word of `wholeWordLength` characters is compared with whole words only.
    static func limit(forLength length: Int) -> Int {
        length < 3 ? 0 : length < 7 ? 1 : 2
    }

    /// Typed words this long are corrected to whole words only, even the word still being
    /// typed: compared with word starts, one typo in three letters matches too many names.
    static let wholeWordLength = 3

    /// The case-, accent- and width-folded words of `text`, split at anything that isn't a
    /// letter or digit (like the FTS5 `unicode61` tokenizer).
    static func words(_ text: String) -> [String] {
        fold(text).split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    /// Optimal string alignment distance (a swap of two neighbors counts as one edit), or nil
    /// when it is over `limit`. With `prefix`, `b` may go on after the match: the distance is
    /// to the closest start of `b`, for the word still being typed.
    static func distance(_ a: [Unicode.Scalar], _ b: [Unicode.Scalar], limit: Int, prefix: Bool = false) -> Int? {
        let n = a.count
        let m = prefix ? min(b.count, n + limit) : b.count
        if !prefix, abs(n - m) > limit { return nil }
        if m < n - limit { return nil }
        if n == 0 { return m <= limit || prefix ? 0 : nil }
        var beforePrevious = [Int](repeating: 0, count: m + 1)
        var previous = Array(0...m)
        var current = [Int](repeating: 0, count: m + 1)
        for i in 1...n {
            current[0] = i
            var rowMinimum = i
            if m > 0 {
                for j in 1...m {
                    let cost = a[i - 1] == b[j - 1] ? 0 : 1
                    var value = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + cost)
                    if i > 1, j > 1, a[i - 1] == b[j - 2], a[i - 2] == b[j - 1] {
                        value = min(value, beforePrevious[j - 2] + 1)
                    }
                    current[j] = value
                    rowMinimum = min(rowMinimum, value)
                }
            }
            if rowMinimum > limit { return nil }
            (beforePrevious, previous, current) = (previous, current, beforePrevious)
        }
        let result = prefix ? previous.min()! : previous[m]
        return result <= limit ? result : nil
    }
}
