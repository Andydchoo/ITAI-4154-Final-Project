import Foundation

/// LRC (`[mm:ss.xx]text`), as written by lyrics editors and returned by LRCLIB.
///
/// - Several time tags on one line repeat the text at each time.
/// - Fractions: 1–3 digits (tenths, hundredths, milliseconds), after `.` or `:`.
/// - `[offset:±ms]` shifts every line: a positive offset shows lines earlier.
/// - ID tags (`[ar:…]`, `[ti:…]`, …) are ignored.
/// - Enhanced word timings (`<mm:ss.xx>` before a word, or after its last one for its end) are
///   kept as the line's words when the line has one time tag.
/// - Text without any time tag is plain lyrics.
enum LRCParser {
    static func parse(_ text: String, source: Lyrics.Source) -> Lyrics {
        let rawLines = text.replacingOccurrences(of: "\u{FEFF}", with: "")
            .replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var offset = 0.0
        var timed: [Lyrics.TimedLine] = []
        var untimed: [String] = []
        for raw in rawLines {
            var rest = Substring(raw.trimmingCharacters(in: .whitespaces))
            var times: [Double] = []
            var isTagLine = false
            while rest.hasPrefix("["), let close = rest.firstIndex(of: "]") {
                let tag = rest[rest.index(after: rest.startIndex)..<close]
                if let time = timestamp(tag) {
                    times.append(time)
                } else if let colon = tag.firstIndex(of: ":"), tag[..<colon].allSatisfy(\.isLetter) {
                    isTagLine = true
                    if tag[..<colon].lowercased() == "offset",
                       let milliseconds = Double(tag[tag.index(after: colon)...].trimmingCharacters(in: .whitespaces)) {
                        offset = milliseconds / 1_000
                    }
                } else {
                    break
                }
                rest = rest[rest.index(after: close)...]
            }
            let (text, words) = wordTimings(String(rest), lineTime: times.first ?? 0)
            if times.count == 1 {
                timed.append(Lyrics.TimedLine(times[0], text, words: words))
            } else if !times.isEmpty {
                timed += times.map { Lyrics.TimedLine($0, text) }
            } else if !isTagLine {
                untimed.append(text)
            }
        }
        guard !timed.isEmpty else { return .plain(untimed, source: source) }
        return .synced(timed.map { $0.shifted(by: offset) }, source: source)
    }

    /// `mm:ss`, `mm:ss.f`, `mm:ss.ff`, `mm:ss.fff` (or `:` before the fraction).
    static func timestamp(_ tag: Substring) -> Double? {
        let parts = tag.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2 || parts.count == 3, let minutes = Int(parts[0]), minutes >= 0 else { return nil }
        var secondsPart = parts[1]
        var fraction: Substring?
        if parts.count == 3 {
            fraction = parts[2]
        } else if let dot = secondsPart.firstIndex(of: ".") {
            fraction = secondsPart[secondsPart.index(after: dot)...]
            secondsPart = secondsPart[..<dot]
        }
        guard (1...2).contains(secondsPart.count), let seconds = Int(secondsPart), seconds < 60 else { return nil }
        var value = Double(minutes * 60 + seconds)
        if let fraction {
            guard (1...3).contains(fraction.count), fraction.allSatisfy(\.isASCII), let digits = Int(fraction) else { return nil }
            value += Double(digits) / pow(10, Double(fraction.count))
        }
        return value
    }

    /// The text without word tags, and its words when it has valid ones. A tag starts the
    /// text after it; a tag followed only by spaces (or nothing) ends the word before it.
    /// Text before the first tag starts at `lineTime`.
    static func wordTimings(_ text: String, lineTime: Double) -> (text: String, words: [Lyrics.Word]?) {
        var segments: [(time: Double?, text: String)] = [(nil, "")]
        var cursor = text.startIndex
        for match in text.matches(of: #/<(\d{1,3}:\d{1,2}(?:[.:]\d{1,3})?)>/#) {
            segments[segments.count - 1].text += text[cursor..<match.range.lowerBound]
            segments.append((timestamp(match.output.1), ""))
            cursor = match.range.upperBound
        }
        segments[segments.count - 1].text += text[cursor...]
        let plain = segments.map(\.text).joined().trimmingCharacters(in: .whitespaces)
        guard segments.count > 1, segments.dropFirst().allSatisfy({ $0.time != nil }) else { return (plain, nil) }
        var words: [Lyrics.Word] = []
        for segment in segments {
            let start = segment.time ?? lineTime
            if segment.text.trimmingCharacters(in: .whitespaces).isEmpty {
                // An end tag: it ends the previous word (and keeps the spaces with it).
                if let last = words.popLast() {
                    words.append(Lyrics.Word(text: last.text + segment.text, start: last.start, end: last.end ?? start))
                }
            } else {
                words.append(Lyrics.Word(text: segment.text, start: start))
            }
        }
        let normalized = Lyrics.Word.normalized(words)
        return (normalized.map { $0.map(\.text).joined() } ?? plain, normalized)
    }
}
