import Foundation

/// The top-level boxes of an MP4-family file (M4A, M4B, MP4, MOV), walked by their heads alone
/// (Phase 35, increment 5b; the user's answer D, "Always"): `ftyp`, `moov` and the first `mdat`,
/// wherever `moov` is (before or after `mdat`). A box is jumped by its size: `mdat` (the audio) is
/// never read through to reach a `moov` after it. Asks its caller for bytes (`step`, `feed`), as
/// the other header walks do: one box head (16 bytes, fewer at the file's end) at a time.
///
/// Sizes are checked before any arithmetic: a 32-bit size, a 64-bit one (`size` 1), or 0 (to the
/// file's end); a box shorter than its head is damage; a box running past the file's end is
/// truncation, except `mdat` (a writer may leave its size open), which is cut to the file's end.
/// A `moov` larger than `largestMovie` is refused before any of it is read; the first box has to
/// be `ftyp` (the app's own rule for the MP4 signature, `AudioFileSignature`), and at most
/// `largestBoxCount` boxes are walked.
struct EngineMP4Walk: Sendable {
    struct Boxes: Equatable, Sendable {
        let ftyp: Range<Int64>
        let moov: Range<Int64>
        /// The first `mdat` box, its head included, and its head's length (8 or 16).
        let mdat: Range<Int64>
        let mdatHead: Int64
        /// Whether `moov` comes after `mdat` (one more request for a stream).
        var moovAtEnd: Bool { moov.lowerBound > mdat.lowerBound }
    }

    enum Step: Equatable, Sendable {
        /// Hand over bytes that start at this range's start and hold it (fewer at the file's end).
        case need(Range<Int64>)
        case done(Boxes)
        case failed(EngineFailure.ReadProblem)
    }

    /// The largest `moov` read (32 MiB): a song's is some kilobytes, an audiobook's a few MB.
    static let largestMovie: Int64 = 32 << 20
    /// The most top-level boxes walked before giving up.
    static let largestBoxCount = 256

    let fileLength: Int64
    private(set) var step: Step
    private var position: Int64 = 0
    /// Boxes walked so far.
    private var count = 0
    private var ftyp: Range<Int64>?
    /// The `moov` box once its head was walked.
    private(set) var moov: Range<Int64>?
    private var mdat: (box: Range<Int64>, head: Int64)?

    init(fileLength: Int64) {
        self.fileLength = max(0, fileLength)
        step = fileLength >= 8 ? .need(0..<min(fileLength, 16)) : .failed(.notThisFormat)
    }

    /// `data` holds the file's bytes from `offset` on. Bytes that don't hold what the last `need`
    /// named (a source shorter than it said) fail the walk as truncated: it never asks twice.
    mutating func feed(_ data: Data, at offset: Int64) -> Step {
        guard case .need(let asked) = step else { return step }
        step = advance([UInt8](data.prefix(Int(max(0, asked.upperBound - offset)))), at: offset)
        if step == .need(asked) { step = .failed(.truncated) }
        return step
    }

    private mutating func advance(_ bytes: [UInt8], at offset: Int64) -> Step {
        func has(_ range: Range<Int64>) -> Bool { range.lowerBound >= offset && range.upperBound <= offset + Int64(bytes.count) }
        func big(_ at: Int64, _ width: Int) -> UInt64 { (0..<width).reduce(UInt64(0)) { $0 << 8 | UInt64(bytes[Int(at - offset) + $1]) } }
        while true {
            if let ftyp, let moov, let mdat { return .done(Boxes(ftyp: ftyp, moov: moov, mdat: mdat.box, mdatHead: mdat.head)) }
            guard position + 8 <= fileLength else { return .failed(moov == nil ? .damagedHeader : .noAudio) }
            guard count < Self.largestBoxCount else { return .failed(.damagedHeader) }
            let headRange = position..<min(fileLength, position + 16)
            guard has(position..<position + 8) else { return .need(headRange) }
            var size = Int64(big(position, 4))
            let type = String(bytes: bytes[Int(position - offset) + 4..<Int(position - offset) + 8], encoding: .isoLatin1) ?? ""
            var head: Int64 = 8
            if size == 1 {
                guard position + 16 <= fileLength else { return .failed(.truncated) }
                guard has(position..<position + 16) else { return .need(headRange) }
                size = Int64(clamping: big(position + 8, 8))
                head = 16
            } else if size == 0 {
                size = fileLength - position
            }
            guard size >= head else { return .failed(.damagedHeader) }
            // The first box of an MP4 file is `ftyp`.
            if count == 0, type != "ftyp" { return .failed(.notThisFormat) }
            if type == "moov", moov == nil, size > Self.largestMovie { return .failed(.unsupportedEncoding) }
            let runsPast = size > fileLength - position
            if runsPast, type != "mdat" { return .failed(.truncated) }
            let end = runsPast ? fileLength : position + size
            switch type {
            case "ftyp" where ftyp == nil:
                guard size <= 4_096 else { return .failed(.damagedHeader) }
                ftyp = position..<end
            case "moov" where moov == nil:
                moov = position..<end
            case "mdat" where mdat == nil:
                mdat = (position..<end, head)
            case "moof":
                // A fragmented file: its samples are in fragments, which this reader doesn't read.
                return .failed(.unsupportedEncoding)
            default:
                break
            }
            count += 1
            position = end
        }
    }
}

/// What a `moov` box holds that the reader needs beside Apple's parser, read from its bytes in
/// memory (every size checked): the tracks' handlers, the sound track's time scale, sample entry
/// and sample count (`stts`), whether every track's sample tables fit their boxes (checked before
/// Apple's parser gets them), and the QuickTime→ISO rewrite of a MOV's sound description (the
/// user's answer A, "Rewrite its header").
enum EngineMP4Movie {
    struct Box: Equatable, Sendable {
        let type: String
        /// The box, its head included, in the bytes given.
        let range: Range<Int>
        let head: Int
        var body: Range<Int> { range.lowerBound + head..<range.upperBound }
    }

    struct SoundTrack: Equatable, Sendable {
        /// The media's time scale (`mdhd`).
        let timeScale: Int64
        /// Its first sample entry's type (`mp4a`, `alac`, …).
        let entry: String
        /// The samples of `stts` in the time scale's units: the track's length.
        let duration: Int64
    }

    /// The boxes inside `range` of `bytes`, or nil when a size doesn't fit (damage).
    static func children(_ bytes: [UInt8], _ range: Range<Int>) -> [Box]? {
        var out: [Box] = []
        var at = range.lowerBound
        while at + 8 <= range.upperBound {
            var size = Int(bytes[at]) << 24 | Int(bytes[at + 1]) << 16 | Int(bytes[at + 2]) << 8 | Int(bytes[at + 3])
            let type = String(bytes: bytes[at + 4..<at + 8], encoding: .isoLatin1) ?? ""
            var head = 8
            if size == 1 {
                guard at + 16 <= range.upperBound else { return nil }
                let wide = bytes[at + 8..<at + 16].reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
                guard wide <= UInt64(range.upperBound - at) else { return nil }
                size = Int(wide)
                head = 16
            } else if size == 0 {
                size = range.upperBound - at
            }
            guard size >= head, size <= range.upperBound - at else { return nil }
            out.append(Box(type: type, range: at..<at + size, head: head))
            at += size
        }
        // A few bytes after the last box (a QuickTime terminator of 4 zero bytes) are no box.
        return out
    }

    static func child(_ bytes: [UInt8], _ box: Box, _ type: String) -> Box? {
        children(bytes, box.body)?.first { $0.type == type }
    }

    static func path(_ bytes: [UInt8], _ box: Box, _ types: [String]) -> Box? {
        var current = box
        for type in types {
            guard let next = child(bytes, current, type) else { return nil }
            current = next
        }
        return current
    }

    static func big32(_ bytes: [UInt8], _ at: Int) -> Int64 { (0..<4).reduce(Int64(0)) { $0 << 8 | Int64(bytes[at + $1]) } }

    /// A track's handler type (`soun`, `vide`, `text`, …).
    static func handler(_ bytes: [UInt8], _ trak: Box) -> String? {
        guard let hdlr = path(bytes, trak, ["mdia", "hdlr"]), hdlr.body.count >= 12 else { return nil }
        let at = hdlr.body.lowerBound + 8
        return String(bytes: bytes[at..<at + 4], encoding: .isoLatin1)
    }

    /// The `moov` (all of `bytes`) and its tracks.
    static func tracks(_ bytes: [UInt8]) -> (moov: Box, traks: [Box])? {
        guard let moov = children(bytes, 0..<bytes.count)?.first, moov.type == "moov",
              let inner = children(bytes, moov.body)
        else { return nil }
        return (moov, inner.filter { $0.type == "trak" })
    }

    /// The first sound track's facts; nil when there is none or its boxes are damaged.
    static func soundTrack(_ bytes: [UInt8]) -> SoundTrack? {
        guard let (_, traks) = tracks(bytes), let trak = traks.first(where: { handler(bytes, $0) == "soun" }),
              let mdhd = path(bytes, trak, ["mdia", "mdhd"]), let stbl = path(bytes, trak, ["mdia", "minf", "stbl"]),
              let stsd = child(bytes, stbl, "stsd"), let stts = child(bytes, stbl, "stts")
        else { return nil }
        let version = mdhd.body.isEmpty ? 0 : bytes[mdhd.body.lowerBound]
        let scaleAt = mdhd.body.lowerBound + (version == 1 ? 20 : 12)
        guard scaleAt + 4 <= mdhd.range.upperBound else { return nil }
        let timeScale = big32(bytes, scaleAt)
        guard stsd.body.count >= 16, let entries = children(bytes, stsd.body.lowerBound + 8..<stsd.range.upperBound), let entry = entries.first
        else { return nil }
        guard stts.body.count >= 8 else { return nil }
        let count = big32(bytes, stts.body.lowerBound + 4)
        guard count >= 0, Int64(stts.body.count) >= 8 + count * 8 else { return nil }
        var duration: Int64 = 0
        for i in 0..<Int(count) {
            let at = stts.body.lowerBound + 8 + i * 8
            let (product, overflow) = big32(bytes, at).multipliedReportingOverflow(by: big32(bytes, at + 4))
            guard !overflow else { return nil }
            let (sum, overflowSum) = duration.addingReportingOverflow(product)
            guard !overflowSum, sum <= 1 << 50 else { return nil }
            duration = sum
        }
        return SoundTrack(timeScale: timeScale, entry: entry.type, duration: duration)
    }

    /// Whether every track's sample tables fit their boxes and each other (`fileLength` bounds a
    /// table that gives one size for all samples). Every track is checked, not only the sound
    /// track (Apple's parser reads them all), so an oddity in a picture or video track's tables
    /// refuses the whole file. Checked before Apple's parser gets the `moov`:
    /// given a sample count its tables don't hold (`stsz`'s count set to 4 billion, found by
    /// fuzzing on macOS 27.2), `AudioFileStreamParseBytes` walks every claimed sample, each with a
    /// failed read and a log line, for minutes.
    ///
    /// - Each table's entry count fits its box: `stts` and `ctts` (8 bytes an entry), `stss` (4),
    ///   `stsc` (12), `stco` (4), `co64` (8), `stsz` (4, or none when one size is given for all:
    ///   then at most `largestUniformCount` samples, which fit in the file), `stz2` (its field
    ///   size), and an edit list's (12 or 20).
    /// - A track has at most one table of sample sizes (`stsz` or `stz2`), one of chunk offsets
    ///   (`stco` or `co64`) and one `stsc`: Apple's parser reads the first of each, so a second one
    ///   would be checked here in its place (a first `stsz` of 8.3 million entries before the real
    ///   one took the parser 6.8 s and 2 GB, found in review).
    /// - The chunks hold the samples: `stsc`'s runs of chunks (the first run from chunk 1, each
    ///   later one from a higher chunk) times their samples per chunk, up to the chunk count of
    ///   `stco` or `co64`, are no fewer than the sample count.
    static func sampleTablesFit(_ bytes: [UInt8], fileLength: Int64) -> Bool {
        guard let (_, traks) = tracks(bytes) else { return false }
        for trak in traks {
            guard let stbl = path(bytes, trak, ["mdia", "minf", "stbl"]), let tables = children(bytes, stbl.body) else { return false }
            /// The 32-bit number `offset` bytes into `box`'s body, and the bytes after it.
            func field(_ box: Box, _ offset: Int) -> (value: Int64, rest: Int64)? {
                guard box.body.count >= offset + 4 else { return nil }
                return (big32(bytes, box.body.lowerBound + offset), Int64(box.body.count - offset - 4))
            }
            func entriesFit(_ box: Box, _ entry: Int64) -> Int64? {
                guard let count = field(box, 4), count.value * entry <= count.rest else { return nil }
                return count.value
            }
            var samples: Int64 = 0
            var chunks: Int64?
            var runs: Box?
            var sizeTables = 0
            var offsetTables = 0
            for table in tables {
                switch table.type {
                case "stts", "ctts":
                    guard entriesFit(table, 8) != nil else { return false }
                case "stss":
                    guard entriesFit(table, 4) != nil else { return false }
                case "stsc":
                    guard runs == nil, entriesFit(table, 12) != nil else { return false }
                    runs = table
                case "stco", "co64":
                    offsetTables += 1
                    guard offsetTables == 1, let count = entriesFit(table, table.type == "stco" ? 4 : 8) else { return false }
                    chunks = count
                case "stsz":
                    sizeTables += 1
                    guard sizeTables == 1, let size = field(table, 4), let count = field(table, 8) else { return false }
                    if size.value == 0 {
                        guard count.value * 4 <= count.rest else { return false }
                    } else {
                        guard count.value <= largestUniformCount, count.value * size.value <= fileLength else { return false }
                    }
                    samples = count.value
                case "stz2":
                    sizeTables += 1
                    guard sizeTables == 1, let size = field(table, 4), let count = field(table, 8), [4, 8, 16].contains(size.value & 0xFF),
                          (count.value * (size.value & 0xFF) + 7) / 8 <= count.rest
                    else { return false }
                    samples = count.value
                default:
                    break
                }
            }
            if let edits = path(bytes, trak, ["edts", "elst"]) {
                guard !edits.body.isEmpty, entriesFit(edits, bytes[edits.body.lowerBound] == 1 ? 20 : 12) != nil else { return false }
            }
            guard samples > 0 else { continue }
            guard let chunks, let runs, let runCount = field(runs, 4)?.value else { return false }
            var held: Int64 = 0
            var last: Int64 = 0
            for index in 0..<Int(runCount) where held < samples {
                let at = runs.body.lowerBound + 8 + index * 12
                let first = big32(bytes, at)
                let next = index + 1 < Int(runCount) ? big32(bytes, at + 12) : chunks + 1
                guard index == 0 ? first == 1 : first > last, first <= chunks else { return false }
                last = first
                let span = max(0, min(next, chunks + 1) - first)
                let perChunk = big32(bytes, at + 4)
                // Without the product of two 32-bit counts: enough chunks for what is still to hold?
                let missing = samples - held
                if perChunk > 0, span >= (missing + perChunk - 1) / perChunk { held = samples } else { held += span * perChunk }
            }
            guard held >= samples else { return false }
        }
        return true
    }

    /// Whether the first sound track's chunks lie in the file one after another: each starts at or
    /// after the end of the one before it (that one's offset in `stco` or `co64` plus the bytes of
    /// its samples, by `stsc` and `stsz` or `stz2`), so a chunk without samples may share its
    /// offset with the next, and one that starts before, at or inside a predecessor that holds
    /// samples is refused. Call after `sampleTablesFit`, which bounds the tables (it walks every
    /// sample's size once: 4 ms for a table of 1.5 million, macOS 27.2, built with `-O`).
    ///
    /// Apple's parser gives no more packets from the first chunk that lies before its predecessor,
    /// and packets that aren't the file's from one that lies on it (both found in review), so such
    /// a file would open and then fail mid-song. Not caught: a chunk that overlaps one that is not
    /// its predecessor, and offsets that point outside the audio (the parser then gives packets
    /// that don't decode, which fails the song where it happens).
    static func soundChunksAscend(_ bytes: [UInt8]) -> Bool {
        guard let (_, traks) = tracks(bytes), let trak = traks.first(where: { handler(bytes, $0) == "soun" }),
              let stbl = path(bytes, trak, ["mdia", "minf", "stbl"]), let tables = children(bytes, stbl.body),
              let offsets = tables.first(where: { $0.type == "stco" || $0.type == "co64" }), offsets.body.count >= 8,
              let runs = tables.first(where: { $0.type == "stsc" }), runs.body.count >= 8,
              let sizes = tables.first(where: { $0.type == "stsz" || $0.type == "stz2" }), sizes.body.count >= 12
        else { return false }
        let width = offsets.type == "stco" ? 4 : 8
        let count = Int(big32(bytes, offsets.body.lowerBound + 4))
        let runCount = Int(big32(bytes, runs.body.lowerBound + 4))
        guard count * width <= offsets.body.count - 8, runCount * 12 <= runs.body.count - 8 else { return false }
        let samples = Int(big32(bytes, sizes.body.lowerBound + 8))
        // `stsz`: one size for all, or a table of 32-bit sizes; `stz2`: sizes of 4, 8 or 16 bits.
        let field = sizes.type == "stsz" ? 32 : Int(bytes[sizes.body.lowerBound + 7])
        let uniform = sizes.type == "stsz" ? big32(bytes, sizes.body.lowerBound + 4) : 0
        let table = sizes.body.lowerBound + 12
        func size(_ sample: Int) -> Int64? {
            if uniform != 0 { return uniform }
            let at = table + sample * field / 8
            guard at + max(1, field / 8) <= sizes.range.upperBound else { return nil }
            switch field {
            case 32: return big32(bytes, at)
            case 16: return Int64(bytes[at]) << 8 | Int64(bytes[at + 1])
            case 8: return Int64(bytes[at])
            case 4: return Int64(sample % 2 == 0 ? bytes[at] >> 4 : bytes[at] & 0x0F)
            default: return nil
            }
        }
        var run = 0
        var sample = 0
        /// Where the chunk before ended.
        var end: UInt64 = 0
        for index in 0..<count {
            while run + 1 < runCount, big32(bytes, runs.body.lowerBound + 8 + (run + 1) * 12) <= Int64(index + 1) { run += 1 }
            let perChunk = runCount > 0 ? big32(bytes, runs.body.lowerBound + 8 + run * 12 + 4) : 0
            let at = offsets.body.lowerBound + 8 + index * width
            let offset = bytes[at..<at + width].reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
            guard offset >= end else { return false }
            var length: UInt64 = 0
            for _ in 0..<min(perChunk, Int64(samples - sample)) {
                guard let bytes = size(sample) else { return false }
                length += UInt64(bytes)
                sample += 1
            }
            let (sum, overflow) = offset.addingReportingOverflow(length)
            guard !overflow else { return false }
            end = sum
        }
        return true
    }

    /// The most samples a `stsz` that gives one size for all of them may count (4 million: 49
    /// hours of AAC; compressed audio's packets differ in size, so such a table is not expected).
    static let largestUniformCount: Int64 = 1 << 22

    enum Rewrite: Equatable, Sendable {
        case rewritten([UInt8])
        case unsupported
    }

    /// A QuickTime `moov` as ISO's for Apple's parser: each entry of the sound track's `stsd` from
    /// QuickTime's sound description (version 0 or 1) to ISO's `mp4a` of version 0: the 16 bytes
    /// version 1 adds dropped, its version, compression ID and packet size zeroed, and of what
    /// follows only the `esds` kept (QuickTime puts it inside a `wave` box, and may add a `chan`).
    /// The size of every box above it is fixed; nothing else changes: a video track (the user's
    /// answer of 2026-11-24, "Play the sound of both") or any other track that isn't sound stays
    /// as it is, and Apple's parser reads the sound past it (measured with `ffmpeg`'s MOV with a
    /// picture track). Every sound track is rewritten (measured with two: the parser then gives
    /// the first one's packets, as for an MP4), and each has to be AAC (`mp4a` with an `esds`);
    /// anything else (another codec, a version 2 description, no sound track, a damaged size) is
    /// `.unsupported`. Sample tables (`stco`) hold absolute offsets, so the `moov`'s new size
    /// doesn't move the audio.
    static func isoMovie(fromQuickTime bytes: [UInt8]) -> Rewrite {
        guard let (moov, traks) = tracks(bytes), let top = children(bytes, moov.body) else { return .unsupported }
        let sound = traks.filter { handler(bytes, $0) == "soun" }
        guard !sound.isEmpty else { return .unsupported }
        /// `box` with the box at `path` under it rewritten (the first of each type), every other
        /// box as it is.
        func rebuild(_ box: Box, _ path: ArraySlice<String>) -> [UInt8]? {
            guard let type = path.first else { return soundDescriptions(box) }
            guard let kids = children(bytes, box.body), let target = kids.first(where: { $0.type == type }) else { return nil }
            var body: [UInt8] = []
            for kid in kids {
                if kid == target {
                    guard let rebuilt = rebuild(kid, path.dropFirst()) else { return nil }
                    body += rebuilt
                } else {
                    body += bytes[kid.range]
                }
            }
            return wrap(box.type, body)
        }
        func soundDescriptions(_ stsd: Box) -> [UInt8]? {
            guard stsd.body.count >= 8, let entries = children(bytes, stsd.body.lowerBound + 8..<stsd.range.upperBound), !entries.isEmpty else { return nil }
            var body = Array(bytes[stsd.body.lowerBound..<stsd.body.lowerBound + 8])
            for entry in entries {
                // The sample entry's 8 bytes (6 reserved, the data reference), then the sound
                // description's 20: version, revision, vendor, channels, sample size, compression
                // ID, packet size, sample rate.
                guard entry.type == "mp4a", entry.head == 8, entry.range.count >= 36 else { return nil }
                let base = entry.range.lowerBound
                let version = Int(bytes[base + 16]) << 8 | Int(bytes[base + 17])
                guard version == 0 || version == 1 else { return nil }
                var fixed = Array(bytes[base + 8..<base + 36])
                for index in [8, 9, 20, 21, 22, 23] { fixed[index] = 0 }
                let extensions = base + 36 + (version == 1 ? 16 : 0)
                guard extensions <= entry.range.upperBound, let kids = children(bytes, extensions..<entry.range.upperBound) else { return nil }
                var esds: Box?
                for kid in kids {
                    if kid.type == "esds" { esds = kid }
                    if kid.type == "wave", let found = children(bytes, kid.body)?.first(where: { $0.type == "esds" }) { esds = found }
                }
                guard let esds else { return nil }
                body += wrap("mp4a", fixed + bytes[esds.range])
            }
            return wrap("stsd", body)
        }
        var body: [UInt8] = []
        for box in top {
            if sound.contains(box) {
                guard let rebuilt = rebuild(box, ["mdia", "minf", "stbl", "stsd"]) else { return .unsupported }
                body += rebuilt
            } else {
                body += bytes[box.range]
            }
        }
        return .rewritten(wrap("moov", body))
    }

    static func wrap(_ type: String, _ body: [UInt8]) -> [UInt8] {
        let size = UInt32(clamping: body.count + 8)
        return [UInt8(size >> 24), UInt8(size >> 16 & 0xFF), UInt8(size >> 8 & 0xFF), UInt8(size & 0xFF)] + Array(type.utf8) + body
    }

    /// The `ftyp` box Apple's parser takes a rewritten MOV with (`M4A `).
    static let isoFileType: [UInt8] = wrap("ftyp", Array("M4A ".utf8) + [0, 0, 2, 0] + Array("M4A mp42isom".utf8))

    /// Whether an `ftyp` box (all of `bytes`) is QuickTime's: its major brand is `qt  `.
    static func isQuickTime(_ bytes: [UInt8]) -> Bool {
        guard bytes.count >= 12 else { return false }
        let major = String(bytes: bytes[8..<12], encoding: .isoLatin1)
        return major == "qt  "
    }
}

/// The chunks of a CAF file around its audio (Phase 35, increment 5b): its `desc` (the format,
/// which tells PCM from Apple Lossless or AAC), where the `data` chunk starts, and the packet
/// table (`pakt`) when it comes after the audio (`ffmpeg` writes it there; Apple's writers put it
/// before), walked by chunk heads (`CAFFile.h`: big-endian, a 12-byte head, `desc` first, no
/// padding; a `data` size of −1 runs to the file's end). The audio is jumped by its size, never
/// read through. Asks for bytes as the other walks do.
struct EngineCAFWalk: Sendable {
    struct Chunks: Equatable, Sendable {
        /// `desc`'s format ID (`lpcm`, `alac`, `aac `, …).
        let format: UInt32
        /// The `data` chunk's head's start, and where its audio (after the 4-byte edit count) starts.
        let dataChunk: Int64
        let audioStart: Int64
        /// Where the audio ends (the `data` chunk's end, or the file's).
        let audioEnd: Int64
        /// The packet table's chunk (`pakt`), its head included: the first one before the audio,
        /// else the first one after it; nil when the file has none.
        let table: Range<Int64>?
        /// The packet table follows the audio: Apple's parser is given it before the audio's
        /// head, as a `moov` after `mdat`.
        var tableAfterAudio: Range<Int64>? { table.flatMap { $0.lowerBound >= audioEnd ? $0 : nil } }
    }

    enum Step: Equatable, Sendable {
        case need(Range<Int64>)
        case done(Chunks)
        case failed(EngineFailure.ReadProblem)
    }

    /// The most bytes of chunks before the audio fed to Apple's parser.
    static let largestHeader: Int64 = 32 << 20
    /// The most chunks walked before the audio.
    static let largestChunkCount = 512

    let fileLength: Int64
    private(set) var step: Step
    private var position: Int64 = 8
    /// `desc`'s format ID, once the file's first 52 bytes were fed.
    private(set) var format: UInt32?
    /// Chunks walked after `desc`.
    private var count = 0
    private var table: Range<Int64>?
    /// The audio, once its chunk was walked and the walk goes on to a packet table after it.
    private var audio: (chunk: Int64, start: Int64, end: Int64)?

    init(fileLength: Int64) {
        self.fileLength = max(0, fileLength)
        step = fileLength >= 8 + 12 + 32 ? .need(0..<min(fileLength, 8 + 12 + 32)) : .failed(.notThisFormat)
    }

    /// `data` holds the file's bytes from `offset` on. Bytes that don't hold what the last `need`
    /// named (a source shorter than it said) fail the walk as truncated: it never asks twice.
    mutating func feed(_ data: Data, at offset: Int64) -> Step {
        guard case .need(let asked) = step else { return step }
        step = advance([UInt8](data.prefix(Int(max(0, asked.upperBound - offset)))), at: offset)
        if step == .need(asked) { step = .failed(.truncated) }
        return step
    }

    private mutating func advance(_ bytes: [UInt8], at offset: Int64) -> Step {
        func has(_ range: Range<Int64>) -> Bool { range.lowerBound >= offset && range.upperBound <= offset + Int64(bytes.count) }
        func big(_ at: Int64, _ width: Int) -> UInt64 { (0..<width).reduce(UInt64(0)) { $0 << 8 | UInt64(bytes[Int(at - offset) + $1]) } }
        if format == nil {
            guard has(0..<8 + 12 + 32) else { return .need(0..<52) }
            guard big(0, 4) == 0x6361_6666, big(4, 2) == 1 else { return .failed(.notThisFormat) }  // "caff", version 1
            // `desc` first, 32 bytes.
            guard big(8, 4) == 0x6465_7363, big(12, 8) == 32 else { return .failed(.damagedHeader) }
            format = UInt32(big(20 + 8, 4))
            position = 20 + 32
        }
        guard let format else { return .failed(.damagedHeader) }
        while true {
            if let audio {
                // After the audio: only a packet table is looked for; without one the file is
                // taken as it is (Apple's parser then says whether it reads it).
                let done = Step.done(Chunks(format: format, dataChunk: audio.chunk, audioStart: audio.start, audioEnd: audio.end, table: nil))
                guard count < Self.largestChunkCount, position + 12 <= fileLength else { return done }
                guard has(position..<position + 12) else { return .need(position..<position + 12) }
                let size = Int64(bitPattern: big(position + 4, 8))
                guard size >= 0, size <= fileLength - position - 12 else { return done }
                if big(position, 4) == 0x7061_6B74 {  // "pakt"
                    guard size <= Self.largestHeader else { return .failed(.unsupportedEncoding) }
                    let table = position..<position + 12 + size
                    return .done(Chunks(format: format, dataChunk: audio.chunk, audioStart: audio.start, audioEnd: audio.end, table: table))
                }
                count += 1
                position += 12 + size
                continue
            }
            guard count < Self.largestChunkCount, position + 12 <= fileLength else { return .failed(.noAudio) }
            guard position <= Self.largestHeader else { return .failed(.unsupportedEncoding) }
            guard has(position..<position + 12) else { return .need(position..<position + 12) }
            let type = big(position, 4)
            let size = Int64(bitPattern: big(position + 4, 8))
            if type == 0x6461_7461 {  // "data"
                let start = position + 12 + 4
                guard start <= fileLength else { return .failed(.truncated) }
                let end = size < 0 ? fileLength : min(fileLength, position + 12 + min(size, fileLength))
                guard end >= start else { return .failed(.noAudio) }
                // A packet table before the audio, PCM (which has none), or audio that runs to the
                // file's end: nothing to look for after it.
                if table != nil || format == 0x6C70_636D || end == fileLength {
                    return .done(Chunks(format: format, dataChunk: position, audioStart: start, audioEnd: end, table: table))
                }
                audio = (position, start, end)
                count += 1
                position = end
                continue
            }
            guard size >= 0, size <= fileLength - position - 12 else { return .failed(.damagedHeader) }
            if type == 0x7061_6B74, table == nil { table = position..<position + 12 + size }  // "pakt"
            count += 1
            position += 12 + size
        }
    }

    /// Whether a `pakt` chunk (`chunk`: its 12-byte head and its body) can hold the packets it
    /// counts (`CAFPacketTableHeader`: the packet count, the valid frames, the priming and the
    /// remainder, 24 bytes, then at least one byte a packet for formats whose packets differ in
    /// size, as AAC's and Apple Lossless's do). Checked before Apple's parser gets the table.
    static func packetTableFits(_ chunk: [UInt8]) -> Bool {
        guard chunk.count >= 12 + 24 else { return false }
        let packets = Int64(bitPattern: chunk[12..<20].reduce(UInt64(0)) { $0 << 8 | UInt64($1) })
        return packets >= 0 && packets <= Int64(chunk.count - 12 - 24)
    }
}
