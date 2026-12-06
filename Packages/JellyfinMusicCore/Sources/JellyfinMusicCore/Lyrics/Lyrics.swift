import Foundation

/// A song's lyrics: synced (every line has a start time) or plain text.
public struct Lyrics: Codable, Hashable, Sendable {
    public enum Source: String, Codable, Sendable {
        /// The Jellyfin server (a lyrics file next to the song or embedded, or a server plugin).
        case server
        /// LRCLIB, looked up by this iPhone (opt-in).
        case lrclib
    }

    public struct Line: Codable, Hashable, Sendable, Identifiable {
        /// Position in the lyrics.
        public let id: Int
        /// Seconds into the song; nil for plain lyrics.
        public let time: Double?
        /// Empty for an instrumental break in synced lyrics.
        public let text: String
        /// Word timings, when the lyrics have them (enhanced LRC, the server's cues); their
        /// texts joined are `text`. Nil for lines timed only as a whole.
        public let words: [Word]?

        public init(id: Int, time: Double?, text: String, words: [Word]? = nil) {
            self.id = id
            self.time = time
            self.text = text
            self.words = words
        }
    }

    /// A timed part of a line: a word with the spaces after it (or a syllable).
    public struct Word: Codable, Hashable, Sendable {
        public let text: String
        /// Seconds into the song.
        public let start: Double
        /// When the lyrics say it ends; nil means at the next word.
        public let end: Double?

        public init(text: String, start: Double, end: Double? = nil) {
            self.text = text
            self.start = start
            self.end = end
        }

        /// Drops empty words and the spaces before the first and after the last, so the
        /// texts joined are the trimmed line. Nil when nothing is left.
        static func normalized(_ words: [Word]) -> [Word]? {
            var kept = words
            while let first = kept.first, first.text.trimmingCharacters(in: .whitespaces).isEmpty { kept.removeFirst() }
            while let last = kept.last, last.text.trimmingCharacters(in: .whitespaces).isEmpty { kept.removeLast() }
            guard !kept.isEmpty else { return nil }
            kept[0] = Word(text: String(kept[0].text.drop(while: \.isWhitespace)), start: kept[0].start, end: kept[0].end)
            let last = kept.count - 1
            kept[last] = Word(text: kept[last].text.trimmingCharacters(in: .whitespaces), start: kept[last].start, end: kept[last].end)
            return kept
        }

        func shifted(by seconds: Double) -> Word {
            Word(text: text, start: max(start - seconds, 0), end: end.map { max($0 - seconds, 0) })
        }
    }

    public let lines: [Line]
    public let source: Source
    /// The provider says the song has no words.
    public let isInstrumental: Bool

    public init(lines: [Line], source: Source, isInstrumental: Bool = false) {
        self.lines = lines
        self.source = source
        self.isInstrumental = isInstrumental
    }

    public var isSynced: Bool { !lines.isEmpty && lines.allSatisfy { $0.time != nil } }

    /// A synced line before sorting: its text is the words' when there are words.
    struct TimedLine {
        var time: Double
        var text: String
        var words: [Word]?

        init(_ time: Double, _ text: String, words: [Word]? = nil) {
            self.time = time
            self.words = words.flatMap(Word.normalized)
            self.text = self.words.map { $0.map(\.text).joined() } ?? text
        }

        func shifted(by seconds: Double) -> TimedLine {
            TimedLine(time - seconds, text, words: words?.map { $0.shifted(by: seconds) })
        }
    }

    /// Synced lines, sorted by time (stable for equal times).
    static func synced(_ timed: [TimedLine], source: Source) -> Lyrics {
        let sorted = timed.enumerated().sorted { $0.element.time != $1.element.time ? $0.element.time < $1.element.time : $0.offset < $1.offset }
        return Lyrics(lines: sorted.enumerated().map {
            Line(id: $0.offset, time: max($0.element.element.time, 0), text: $0.element.element.text, words: $0.element.element.words)
        }, source: source)
    }

    /// Synced lines from (time, text) pairs.
    static func synced(_ timed: [(Double, String)], source: Source) -> Lyrics {
        synced(timed.map { TimedLine($0.0, $0.1) }, source: source)
    }

    /// Plain lines with leading and trailing blank lines dropped and runs of blank lines
    /// collapsed to one (a stanza break).
    static func plain(_ texts: [String], source: Source) -> Lyrics {
        var kept: [String] = []
        for text in texts.map({ $0.trimmingCharacters(in: .whitespaces) }) {
            if text.isEmpty, kept.last?.isEmpty ?? true { continue }
            kept.append(text)
        }
        while kept.last?.isEmpty == true { kept.removeLast() }
        return Lyrics(lines: kept.enumerated().map { Line(id: $0.offset, time: nil, text: $0.element) }, source: source)
    }
}
