import Foundation

/// The gapless information an MP3 file carries, read from its first bytes: the own engine's
/// MP3 reader takes its total and delay from it (Phase 35, decision 7 and answer C). MP3 itself
/// has no field for the encoder delay and padding, so encoders add their own:
/// - the Xing/Info frame (the first frame, no audio) with the frame count, and LAME's tag
///   inside it with the delay and padding (12 bits each, bytes 21–23 of the tag);
/// - Fraunhofer's VBRI frame (frame count and a delay);
/// - iTunes' `iTunSMPB` comment in the ID3v2 tag (priming, padding, sample count in hex).
/// Exact length = frames × samples per frame − delay − padding.
struct MP3GaplessInfo: Equatable, Sendable {
    enum Tag: String, Sendable { case xing = "Xing", info = "Info", vbri = "VBRI" }

    var sampleRate: Int
    var samplesPerFrame: Int
    var bitrate: Int
    var tag: Tag?
    /// Audio frames, without the Xing/Info/VBRI frame itself.
    var frames: Int?
    var encoder: String?
    var delay: Int?
    var padding: Int?
    /// Priming, padding and sample count from an `iTunSMPB` comment, if there is one.
    var iTunes: (priming: Int, padding: Int, samples: Int)?

    static func == (a: Self, b: Self) -> Bool {
        a.sampleRate == b.sampleRate && a.samplesPerFrame == b.samplesPerFrame && a.bitrate == b.bitrate && a.tag == b.tag
            && a.frames == b.frames && a.encoder == b.encoder && a.delay == b.delay && a.padding == b.padding
            && a.iTunes?.priming == b.iTunes?.priming && a.iTunes?.padding == b.iTunes?.padding
            && a.iTunes?.samples == b.iTunes?.samples
    }

    /// Samples the encoder was given, when the tags say.
    var exactSamples: Int? {
        if let iTunes, iTunes.samples > 0 { return iTunes.samples }
        guard let frames, let delay, let padding else { return nil }
        return frames * samplesPerFrame - delay - padding
    }

    var exactSeconds: Double? { exactSamples.map { Double($0) / Double(sampleRate) } }

    /// One line without names or IDs, for the measurement logs.
    var summary: String {
        var parts = ["\(sampleRate) Hz", "\(bitrate) kbps first frame", tag.map { "\($0.rawValue) frame" } ?? "no Xing/Info/VBRI frame"]
        if let frames { parts.append("\(frames) frames") }
        parts.append(encoder.map { "encoder \($0)" } ?? "no encoder tag")
        if let delay, let padding { parts.append("delay \(delay) padding \(padding)") }
        if let iTunes { parts.append("iTunSMPB priming \(iTunes.priming) padding \(iTunes.padding) samples \(iTunes.samples)") }
        if let exactSeconds { parts.append(String(format: "exact %.4f s", exactSeconds)) }
        return parts.joined(separator: ", ")
    }

    /// Reads the tags from the start of a file (64 KB is plenty unless the ID3 tag holds a
    /// large picture: then pass more). Nil if no MPEG audio frame is found.
    static func read(_ data: Data) -> MP3GaplessInfo? {
        let bytes = [UInt8](data)
        var offset = 0
        var iTunes: (Int, Int, Int)?
        if bytes.count >= 10, bytes[0] == 0x49, bytes[1] == 0x44, bytes[2] == 0x33 {  // "ID3"
            let size = (Int(bytes[6]) << 21) | (Int(bytes[7]) << 14) | (Int(bytes[8]) << 7) | Int(bytes[9])
            let footer = bytes[5] & 0x10 != 0 ? 10 : 0
            let end = min(bytes.count, 10 + size + footer)
            iTunes = Self.iTunSMPB(in: Array(bytes[10..<end]))
            offset = 10 + size + footer
        }
        // The first frame header: 11 sync bits, layer III.
        while offset + 4 <= bytes.count, !(bytes[offset] == 0xFF && bytes[offset + 1] & 0xE6 == 0xE2) {
            offset += 1
        }
        guard offset + 4 <= bytes.count else { return nil }
        let versionBits = (bytes[offset + 1] >> 3) & 0x3  // 3 = MPEG-1, 2 = MPEG-2, 0 = MPEG-2.5
        let isMPEG1 = versionBits == 3
        let rateIndex = Int((bytes[offset + 2] >> 2) & 0x3)
        let bitrateIndex = Int(bytes[offset + 2] >> 4)
        let rates = [44_100, 48_000, 32_000]
        guard rateIndex < 3, versionBits != 1, bitrateIndex > 0, bitrateIndex < 15 else { return nil }
        let sampleRate = rates[rateIndex] / (isMPEG1 ? 1 : versionBits == 2 ? 2 : 4)
        let bitrates1 = [0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320]
        let bitrates2 = [0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160]
        let mono = (bytes[offset + 3] >> 6) == 3
        var info = MP3GaplessInfo(
            sampleRate: sampleRate, samplesPerFrame: isMPEG1 ? 1_152 : 576,
            bitrate: (isMPEG1 ? bitrates1 : bitrates2)[bitrateIndex], tag: nil,
            iTunes: iTunes.map { (priming: $0.0, padding: $0.1, samples: $0.2) }
        )
        func u32(_ at: Int) -> Int? {
            guard at + 4 <= bytes.count else { return nil }
            return (Int(bytes[at]) << 24) | (Int(bytes[at + 1]) << 16) | (Int(bytes[at + 2]) << 8) | Int(bytes[at + 3])
        }
        func ascii(_ at: Int, _ count: Int) -> String? {
            guard at + count <= bytes.count else { return nil }
            return String(bytes: bytes[at..<at + count], encoding: .isoLatin1)
        }
        let sideInfo = isMPEG1 ? (mono ? 17 : 32) : (mono ? 9 : 17)
        let xing = offset + 4 + sideInfo
        if let name = ascii(xing, 4), let tag = Tag(rawValue: name), tag != .vbri, let flags = u32(xing + 4) {
            info.tag = tag
            var at = xing + 8
            if flags & 0x1 != 0 { info.frames = u32(at); at += 4 }
            if flags & 0x2 != 0 { at += 4 }
            if flags & 0x4 != 0 { at += 100 }
            if flags & 0x8 != 0 { at += 4 }
            if let encoder = ascii(at, 9), encoder.hasPrefix("LAME") || encoder.hasPrefix("Lavc") || encoder.hasPrefix("Lavf") {
                info.encoder = encoder.trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters))
                if at + 24 <= bytes.count {
                    info.delay = (Int(bytes[at + 21]) << 4) | Int(bytes[at + 22] >> 4)
                    info.padding = (Int(bytes[at + 22] & 0x0F) << 8) | Int(bytes[at + 23])
                }
            }
        } else if ascii(offset + 36, 4) == "VBRI", offset + 54 <= bytes.count {
            // "VBRI", version (2), delay (2), quality (2), bytes (4), frames (4); no padding.
            info.tag = .vbri
            info.encoder = "VBRI"
            info.delay = (Int(bytes[offset + 42]) << 8) | Int(bytes[offset + 43])
            info.frames = u32(offset + 50)
        }
        return info
    }

    /// `iTunSMPB` in an ID3v2 comment: " 00000000 00000210 0000037C 0000000000A3C4F4 …"
    /// (Latin-1 or UTF-16 text, so NUL bytes are dropped before searching).
    static func iTunSMPB(in tag: [UInt8]) -> (Int, Int, Int)? {
        let text = String(decoding: tag.filter { $0 != 0 }, as: UTF8.self)
        guard let range = text.range(of: "iTunSMPB") else { return nil }
        let words = text[range.upperBound...].split(whereSeparator: { !$0.isHexDigit }).prefix(4).map(String.init)
        guard words.count == 4, let priming = Int(words[1], radix: 16), let padding = Int(words[2], radix: 16),
              let samples = Int(words[3], radix: 16) else { return nil }
        return (priming, padding, samples)
    }
}
