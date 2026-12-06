import Foundation

/// `GET /Audio/{id}/Lyrics` → `LyricDto` (SDK 3.3.0 Entities; server v12.1 `LyricsController`):
/// `{ "Lyrics": [{ "Text", "Start" (ticks, synced only), "Cues" }], "Metadata": { "Offset", … } }`.
/// The server parses `.lrc` files itself (lines get `Start`); a file its LRC parser rejects
/// falls through to the text parser, which would leave the timestamps in the text, so such
/// text is parsed here again.
enum ServerLyrics {
    struct DTO: Decodable {
        struct Line: Decodable {
            let Text: String?
            let Start: Int64?
            let Cues: [Cue]?
        }
        /// A word: `Position..<EndPosition` in `Text` (UTF-16 offsets, as the server counts them).
        struct Cue: Decodable {
            let Position: Int?
            let EndPosition: Int?
            let Start: Int64?
            let End: Int64?
        }
        struct Metadata: Decodable {
            let Offset: Int64?
        }
        let Lyrics: [Line]?
        let Metadata: Metadata?
    }

    static let ticksPerSecond = 10_000_000.0

    /// Nil when the body isn't a `LyricDto` or has no lines.
    static func decode(_ data: Data) -> Lyrics? {
        guard let dto = try? JSONDecoder().decode(DTO.self, from: data), let lines = dto.Lyrics, !lines.isEmpty else { return nil }
        let offset = Double(dto.Metadata?.Offset ?? 0) / ticksPerSecond
        let timed = lines.compactMap { line -> Lyrics.TimedLine? in
            guard let start = line.Start else { return nil }
            let text = line.Text ?? ""
            let time = Double(start) / ticksPerSecond
            return Lyrics.TimedLine(time, text.trimmingCharacters(in: .whitespaces), words: words(text, cues: line.Cues, lineTime: time))
                .shifted(by: offset)
        }
        if !timed.isEmpty {
            return .synced(timed, source: .server)
        }
        let texts = lines.map { $0.Text ?? "" }
        let reparsed = LRCParser.parse(texts.joined(separator: "\n"), source: .server)
        let result = reparsed.isSynced ? reparsed : Lyrics.plain(texts, source: .server)
        return result.lines.isEmpty ? nil : result
    }

    /// The line's words from its cues; nil unless every cue is a valid, increasing range of
    /// `text`. Text before the first cue starts with the line, and each word keeps the spaces
    /// up to the next cue.
    static func words(_ text: String, cues: [DTO.Cue]?, lineTime: Double) -> [Lyrics.Word]? {
        guard let cues, !cues.isEmpty else { return nil }
        let utf16 = Array(text.utf16)
        var bounds: [(position: Int, start: Double, end: Double?)] = []
        for cue in cues {
            guard let position = cue.Position, let start = cue.Start, position > (bounds.last?.position ?? -1),
                  position < utf16.count, (cue.EndPosition ?? position + 1) <= utf16.count
            else { return nil }
            bounds.append((position, Double(start) / ticksPerSecond, cue.End.map { Double($0) / ticksPerSecond }))
        }
        func slice(_ from: Int, _ to: Int) -> String { String(decoding: utf16[from..<to], as: UTF16.self) }
        var words: [Lyrics.Word] = []
        if bounds[0].position > 0 { words.append(Lyrics.Word(text: slice(0, bounds[0].position), start: lineTime)) }
        for (index, bound) in bounds.enumerated() {
            let to = index + 1 < bounds.count ? bounds[index + 1].position : utf16.count
            words.append(Lyrics.Word(text: slice(bound.position, to), start: bound.start, end: bound.end))
        }
        return words
    }
}
