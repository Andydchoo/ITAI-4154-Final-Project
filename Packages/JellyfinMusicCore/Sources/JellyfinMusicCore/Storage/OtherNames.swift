import CoreFoundation
import Foundation

/// The "other names" of a searched item (schema v8, Phase 32, R27-5): Latin spellings of its
/// names written in another script, made on the device, and the words of its sort name the
/// names lack. They fill one `other_names` column per search index, below the names in rank.
///
/// Reading rule, per name: a name with kana, or with Han and no Hangul, is read as Japanese
/// (`CFStringTokenizer` with locale `ja`, its Latin transcription; a piece it can't read gets
/// `.toLatin`). Any other name with letters outside the Latin script gets `.toLatin` (Hangul,
/// Cyrillic, Greek and the rest, by ICU's rules). Readings are case- and accent-folded.
/// A name of Latin letters, digits and symbols only gets nothing (and costs a scan of its
/// characters).
///
/// Two scripts get a second spelling beside `.toLatin`'s: Hangul syllables the Revised
/// Romanization's letter table (`revisedRomanization`, "norae" beside ICU's "nolae"), Cyrillic
/// the English-style ICU transform "Russian-Latin/BGN" ("zhuk" beside "zuk"), then `.toLatin`
/// for letters it leaves (Ukrainian ї, є).
///
/// For each whitespace-separated word of a name, the reading is indexed joined ("hoshizora")
/// and, when it has several pieces, piece by piece ("hoshi zora"). A word of kana without
/// kanji is joined by the kana rule (`.toLatin`) and split by the tokenizer. A Japanese reading
/// is also indexed in its short-vowel form (`shortVowels`).
enum OtherNames {
    /// The other-names text of one index row, or nil when there is none: the reading words of
    /// `names` (the row's searched names, e.g. a song's title, artist, album, album artist and
    /// composer), then the words of `sortName` and of `aliases` (names a later source stores in
    /// `search_alias`) with their readings. Words the names themselves have are left out, as
    /// are words of only digits from the sort name (the server pads numbers there).
    static func text(names: [String?], sortName: String? = nil, aliases: [String] = [], reader: LatinReader = LatinReader()) -> String? {
        // The usual row (Latin names, the sort name the first name), before any allocation:
        // sync writes every listed row again, changed or not.
        if aliases.isEmpty, sortName == nil || sortName?.isEmpty == true || sortName == (names.first ?? nil),
           !names.contains(where: { $0.map(Self.needsReading) ?? false }) {
            return nil
        }
        let names = names.compactMap { $0 }.filter { !$0.isEmpty }
        let needsReading = names.contains(where: Self.needsReading)
        let sortName = sortName.flatMap { sortName in
            sortName.isEmpty || sortName == names.first || Self.addsNoWord(sortName, to: names.first) ? nil : sortName
        }
        guard needsReading || sortName != nil || !aliases.isEmpty else { return nil }

        var seen = Set(names.flatMap(FuzzyMatch.words))
        var words: [String] = []
        func add(_ word: String) {
            if seen.insert(word).inserted { words.append(word) }
        }
        for name in names where Self.needsReading(name) {
            reader.spellings(of: name).joined().forEach(add)
        }
        if let sortName {
            FuzzyMatch.words(sortName).filter { !$0.allSatisfy(\.isNumber) }.forEach(add)
            reader.spellings(of: sortName).joined().forEach(add)
        }
        for alias in aliases {
            FuzzyMatch.words(alias).forEach(add)
            reader.spellings(of: alias).joined().forEach(add)
        }
        return words.isEmpty ? nil : words.joined(separator: " ")
    }

    /// Hangul syllables (U+AC00–U+D7A3) spelled by the Revised Romanization's letter table,
    /// letter by letter: initial ㄹ is "r", final ㄹ "l", a final cluster the sound it is said
    /// with on its own (ㄳ ㄺ k, ㄵ ㄶ n, ㄻ m, ㄼ ㄽ ㄾ ㅀ l, ㄿ ㅄ p), no sound changes between syllables ("바람" → "baram", "한국어" → "hangukeo"). Everything
    /// else stays as it is.
    static func revisedRomanization(_ text: String) -> String {
        var result = ""
        for scalar in text.unicodeScalars {
            guard (0xAC00...0xD7A3).contains(scalar.value) else {
                result.unicodeScalars.append(scalar)
                continue
            }
            let index = Int(scalar.value) - 0xAC00
            result += initials[index / (21 * 28)] + medials[index / 28 % 21] + finals[index % 28]
        }
        return result
    }

    private static let initials = ["g", "kk", "n", "d", "tt", "r", "m", "b", "pp", "s", "ss", "", "j", "jj", "ch", "k", "t", "p", "h"]
    private static let medials = [
        "a", "ae", "ya", "yae", "eo", "e", "yeo", "ye", "o", "wa", "wae", "oe", "yo", "u", "wo", "we", "wi", "yu", "eu", "ui", "i",
    ]
    private static let finals = [
        "", "k", "k", "k", "n", "n", "n", "t", "l", "k", "m", "l", "l", "l", "p", "l", "m", "p", "p", "t", "t", "ng", "t", "t",
        "k", "t", "p", "t",
    ]

    /// Whether `name` has a letter outside the Latin script (and so gets a reading).
    static func needsReading(_ name: String) -> Bool {
        // UTF-8 bytes below 0xCA are ASCII or characters below U+0280 (Latin): no lookup.
        if name.utf8.allSatisfy({ $0 < 0xCA }) { return false }
        // Everything below U+02B0 is Latin, a digit or a symbol: no table lookup for it.
        return name.unicodeScalars.contains { $0.value >= 0x2B0 && isLetter($0) && !isLatin($0) }
    }

    /// The Japanese long vowels written short, for typing without them: "ou" and "oo" become
    /// "o", "uu" becomes "u" ("toukyou" → "tokyo", "oosaka" → "osaka", "chuu" → "chu"), left
    /// to right. Nothing else changes.
    static func shortVowels(_ word: String) -> String {
        var result = ""
        var previous: Character?
        for character in word {
            if character == "u", previous == "o" || previous == "u" {
                previous = nil
                continue
            }
            if character == "o", previous == "o" {
                previous = nil
                continue
            }
            result.append(character)
            previous = character
        }
        return result
    }

    /// Whether an ASCII sort name's words are all words of the ASCII `name` (lowercase,
    /// split at anything but letters and digits): the usual case, decided without folding.
    private static func addsNoWord(_ sortName: String, to name: String?) -> Bool {
        guard let name, let sortWords = asciiWords(sortName), let nameWords = asciiWords(name) else { return false }
        let set = Set(nameWords)
        return sortWords.allSatisfy { set.contains($0) || $0.allSatisfy(\.isNumber) }
    }

    private static func asciiWords(_ text: String) -> [Substring]? {
        guard text.utf8.allSatisfy({ $0 < 0x80 }) else { return nil }
        return text.lowercased().split { !$0.isLetter && !$0.isNumber }
    }

    private static func isLetter(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter: true
        default: false
        }
    }

    /// The Latin script's letters (the basic, supplement, extended and phonetic blocks).
    private static func isLatin(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x41...0x5A, 0x61...0x7A, 0xAA, 0xBA, 0xC0...0x2AF, 0x1D00...0x1DBF, 0x1E00...0x1EFF,
             0x2C60...0x2C7F, 0xA720...0xA7FF, 0xAB30...0xAB6F, 0xFB00...0xFB06: true
        default: false
        }
    }

    static func isKana(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x3040...0x30FF, 0x31F0...0x31FF, 0xFF66...0xFF9F: true
        default: false
        }
    }

    static func isHan(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x3005...0x3007, 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0x20000...0x3134F: true
        default: false
        }
    }

    static func isCyrillic(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x400...0x52F, 0x1C80...0x1C8F, 0x2DE0...0x2DFF, 0xA640...0xA69F: true
        default: false
        }
    }

    static func isHangul(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x1100...0x11FF, 0x3130...0x318F, 0xA960...0xA97F, 0xAC00...0xD7FF, 0xFFA0...0xFFDC: true
        default: false
        }
    }
}

/// Makes Latin readings of names. It holds a Japanese word tokenizer, created on first use and
/// reused for every name after: `CFStringTokenizer` keeps the current string and token, so it
/// isn't safe to share between threads (and isn't `Sendable`). Use one reader per batch, in one
/// function or one isolated owner; never store it where another thread can reach it.
final class LatinReader {
    private var tokenizer: CFStringTokenizer?
    /// Spellings already made (a song's artist and album repeat on every song), emptied when
    /// it holds `cacheLimit` names, so a reader the writer keeps stays small.
    private var cache: [String: [[String]]] = [:]
    private static let cacheLimit = 10_000

    init() {}

    /// The Latin spellings of `name`, each a list of folded words in the name's order: the
    /// reading joined per word of the name, then piece by piece when they differ, then the same
    /// for the second spelling (Hangul, Cyrillic) and (for a Japanese reading) the short-vowel
    /// forms. Words of the name that are Latin already stay as they are. Empty when the name
    /// needs no reading.
    func spellings(of name: String) -> [[String]] {
        guard OtherNames.needsReading(name) else { return [] }
        if let cached = cache[name] { return cached }
        // A kanji-only word is read as Japanese unless the name has Hangul (Korean with hanja).
        let korean = name.unicodeScalars.contains(where: OtherNames.isHangul)
        // (word, whether it is a Japanese reading, which gets the short-vowel form) per spelling.
        var joined: [(String, Bool)] = []
        var pieces: [(String, Bool)] = []
        var secondJoined: [(String, Bool)] = []
        var secondPieces: [(String, Bool)] = []
        var hasSecond = false
        var hasJapanese = false
        for word in name.split(whereSeparator: \.isWhitespace).map(String.init) {
            guard OtherNames.needsReading(word) else {
                let words = FuzzyMatch.words(word).map { ($0, false) }
                joined += words
                pieces += words
                secondJoined += words
                secondPieces += words
                continue
            }
            // The script, word by word: kana, or kanji in a name without Hangul, is Japanese.
            let scalars = word.unicodeScalars
            let hasHan = scalars.contains(where: OtherNames.isHan)
            let japanese = scalars.contains(where: OtherNames.isKana) || (hasHan && !korean)
            let parts = japanese ? japaneseReading(word) : Self.latin(word)
            guard !parts.isEmpty else { continue }
            hasJapanese = hasJapanese || japanese
            // A kana word without kanji: joined by the kana rule, which doesn't split it at
            // the tokenizer's word guesses ("disuko" where the tokenizer reads de|~i|suko).
            let kana = japanese && !hasHan ? Self.latin(word) : []
            joined.append(((kana.isEmpty ? parts : kana).joined(), japanese))
            pieces += parts.map { ($0, japanese) }
            let second = japanese ? nil : Self.secondSpelling(word)
            if let second, !second.isEmpty, second != parts { hasSecond = true }
            let secondParts = second.flatMap { $0.isEmpty ? nil : $0 } ?? parts
            secondJoined.append((secondParts.joined(), japanese))
            secondPieces += secondParts.map { ($0, japanese) }
        }
        var spellings = [joined, pieces]
        if hasSecond { spellings += [secondJoined, secondPieces] }
        if hasJapanese {
            spellings += spellings.map { $0.map { word, isJapanese in (isJapanese ? OtherNames.shortVowels(word) : word, isJapanese) } }
        }
        var result: [[String]] = []
        for spelling in spellings.map({ $0.map(\.0) }) where !spelling.isEmpty && !result.contains(spelling) {
            result.append(spelling)
        }
        if cache.count >= Self.cacheLimit { cache.removeAll(keepingCapacity: true) }
        cache[name] = result
        return result
    }

    /// The second spelling of a word with Hangul syllables or Cyrillic letters (nil for any
    /// other word): the Revised Romanization, the English-style transform, then `.toLatin`
    /// for what is left.
    private static func secondSpelling(_ word: String) -> [String]? {
        var text = word
        var changed = false
        if text.unicodeScalars.contains(where: { (0xAC00...0xD7A3).contains($0.value) }) {
            text = OtherNames.revisedRomanization(text)
            changed = true
        }
        if text.unicodeScalars.contains(where: OtherNames.isCyrillic) {
            // An ICU transform ID (CFString.h: "any valid ICU transform ID"); nil if it isn't one.
            text = text.applyingTransform(StringTransform("Russian-Latin/BGN"), reverse: false) ?? text
            changed = true
        }
        return changed ? latin(text) : nil
    }

    /// `.toLatin`, then `words(ofReading:)`.
    private static func latin(_ text: String) -> [String] {
        words(ofReading: text.applyingTransform(.toLatin, reverse: false) ?? "")
    }

    /// The folded words of a reading, only those that are Latin now. Spacing modifier letters
    /// (U+02B0–U+02FF: ʹ for ь, ʺ for ъ, ʿ and ʻ for Arabic and Hebrew letters) and combining
    /// marks are left out first, without splitting the word: "Lûbovʹ" → "lubov", as typed.
    /// (`FuzzyMatch.words` would keep a modifier letter inside the word, as the FTS5
    /// tokenizer does, and the word would no longer be Latin.)
    private static func words(ofReading reading: String) -> [String] {
        var text = String.UnicodeScalarView()
        for scalar in reading.unicodeScalars {
            switch scalar.properties.generalCategory {
            case .nonspacingMark, .spacingMark, .enclosingMark: continue
            case .modifierLetter where (0x2B0...0x2FF).contains(scalar.value): continue
            default: text.append(scalar)
            }
        }
        return FuzzyMatch.words(String(text)).filter { !OtherNames.needsReading($0) }
    }

    /// The Japanese tokenizer's reading of one word of a name, piece by piece. A piece without
    /// a transcription (nil, or empty for a character it doesn't know) gets `.toLatin`.
    private func japaneseReading(_ word: String) -> [String] {
        let tokenizer = tokenizer ?? Self.makeTokenizer()
        self.tokenizer = tokenizer
        let string = word as CFString
        CFStringTokenizerSetString(tokenizer, string, CFRange(location: 0, length: CFStringGetLength(string)))
        let utf16 = word as NSString
        var parts: [String] = []
        while CFStringTokenizerAdvanceToNextToken(tokenizer) != [] {
            let range = CFStringTokenizerGetCurrentTokenRange(tokenizer)
            let piece = utf16.substring(with: NSRange(location: range.location, length: range.length))
            guard OtherNames.needsReading(piece) else {
                parts += FuzzyMatch.words(piece)
                continue
            }
            let transcription = CFStringTokenizerCopyCurrentTokenAttribute(tokenizer, kCFStringTokenizerAttributeLatinTranscription) as? String
            let reading = Self.words(ofReading: transcription ?? "")
            parts += reading.isEmpty ? Self.latin(piece) : reading
        }
        return parts.isEmpty ? Self.latin(word) : parts
    }

    private static func makeTokenizer() -> CFStringTokenizer {
        let locale = CFLocaleCreate(kCFAllocatorDefault, CFLocaleIdentifier("ja" as CFString))
        return CFStringTokenizerCreate(kCFAllocatorDefault, "" as CFString, CFRange(location: 0, length: 0),
                                       kCFStringTokenizerUnitWord, locale)
    }
}
