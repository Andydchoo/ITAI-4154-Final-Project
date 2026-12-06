import Foundation

public enum LyricsTimeline {
    /// Lines turn current this much before their time, so the highlight doesn't trail the voice.
    public static let lead = 0.2

    /// The line being sung at `time`: the last one starting at or before it (with `lead`).
    /// Nil before the first line and for plain lyrics. Lines must be sorted by time.
    public static func index(at time: Double, in lines: [Lyrics.Line]) -> Int? {
        guard !lines.isEmpty, lines.allSatisfy({ $0.time != nil }) else { return nil }
        let target = time + lead
        var low = 0, high = lines.count
        while low < high {
            let middle = (low + high) / 2
            if lines[middle].time! <= target { low = middle + 1 } else { high = middle }
        }
        return low == 0 ? nil : low - 1
    }

    /// A word of a synced line with when it's sung.
    public struct TimedWord: Hashable, Sendable {
        public let text: String
        public let start: Double
        public let end: Double

        /// How much of the word is sung at `time`, 0…1 (with a little lead, like lines).
        public func progress(at time: Double) -> Double {
            let now = time + LyricsTimeline.wordLead
            guard end > start else { return now >= start ? 1 : 0 }
            return min(max((now - start) / (end - start), 0), 1)
        }
    }

    public static let wordLead = 0.1

    /// The words of synced line `index` with the lyrics' own word timings. Empty for lines
    /// timed only as a whole, which light up whole: an even sweep over such a line doesn't
    /// follow the singing (a line sweep was tried and didn't follow it). Empty for breaks and
    /// plain lyrics too.
    public static func words(of index: Int, in lines: [Lyrics.Line]) -> [TimedWord] {
        guard lines.indices.contains(index), let start = lines[index].time, !lines[index].text.isEmpty,
              let words = lines[index].words, !words.isEmpty else { return [] }
        let next = lines[(index + 1)...].lazy.compactMap(\.time).first { $0 > start }
        return words.enumerated().map { offset, word in
            let following = offset + 1 < words.count ? words[offset + 1].start : nil
            let fallback = min(next ?? .infinity, word.start + Double(word.text.count) * 0.1 + 0.3)
            let end = word.end ?? following ?? fallback
            return TimedWord(text: word.text, start: word.start, end: max(end, word.start))
        }
    }
}

/// The song time for a frame of the word sweep. The player reports its time every half second (and
/// at once after a seek); while it plays, the time is carried forward from the last report, by
/// at most `maximumCarry` so a late report never runs the fill ahead.
public struct LyricsClock: Equatable, Sendable {
    public static let maximumCarry = 0.75

    public var elapsed: Double
    public var reportedAt: Date

    public init(elapsed: Double, reportedAt: Date) {
        self.elapsed = elapsed
        self.reportedAt = reportedAt
    }

    public func time(at date: Date, isPlaying: Bool) -> Double {
        guard isPlaying else { return elapsed }
        return elapsed + min(max(date.timeIntervalSince(reportedAt), 0), Self.maximumCarry)
    }
}

/// Tells a tap on a lyric line from the end of a scroll (Phase 27, R27-19). A line is a
/// button inside the scroll view: a finger that rests on one for half a second and then
/// drags scrolls the lyrics and still ends as that button's tap. The scroll view says when
/// the finger is moving it; a tap that arrives during such a drag, or within `settle` of its
/// end, belongs to the scroll and is dropped.
public struct LyricTapGuard: Equatable, Sendable {
    /// The button's tap and the scroll's end come from the same lifted finger, in either order.
    public static let settle = 0.3

    private var isDragging = false
    private var dragEndedAt: Date?

    public init() {}

    /// `isDragging`: the user's finger is moving the lyrics (not the scroll going on by itself).
    public mutating func scrollChanged(isDragging: Bool, at date: Date) {
        if self.isDragging, !isDragging { dragEndedAt = date }
        self.isDragging = isDragging
    }

    public func allowsTap(at date: Date) -> Bool {
        guard !isDragging else { return false }
        guard let dragEndedAt else { return true }
        return date.timeIntervalSince(dragEndedAt) > Self.settle
    }
}
