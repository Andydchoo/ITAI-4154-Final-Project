import Foundation

/// The frame headers of the two self-framed formats Apple's parser reads for the engine (Phase 35,
/// increment 5): MPEG audio Layer III (MP3) and ADTS AAC. Each frame starts with a header that
/// gives its length in bytes, so the frames of a file can be counted from its first one by their
/// headers alone (`EngineFrameRun`), which is how the reader knows each packet's index, and so its
/// samples, exactly.
enum EngineFrameHeader {
    enum Format: Equatable, Sendable {
        case mp3, adts
    }

    /// One frame's header, as far as the reader needs it.
    struct Fields: Equatable, Sendable {
        /// The frame's bytes, its header included.
        let length: Int
        /// Bytes of the header that Apple's parser leaves out of the packet (ADTS: 7, or 9 with a
        /// CRC; MP3: 0, the packet is the whole frame).
        let packetSkip: Int
        /// What every frame of one stream has in common (MPEG version, layer and sample rate;
        /// ADTS profile, sample rate and channels).
        let stream: UInt32
        /// MP3's bit rate in kbit/s (0 for ADTS).
        let kilobits: Int
        /// The sample rate the header says (ADTS: the base layer's, half the output of HE-AAC).
        let sampleRate: Int
        /// MP3: 1152 (MPEG-1) or 576 (MPEG-2 and 2.5); ADTS: 1024.
        let samplesPerFrame: Int
        /// One channel (MP3's channel mode 3; ADTS's channel configuration 1).
        let isMono: Bool
    }

    /// Bytes a header needs before it can be read.
    static func headerLength(_ format: Format) -> Int { format == .mp3 ? 4 : 7 }

    static let mpeg1Kilobits = [0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320]
    static let mpeg2Kilobits = [0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160]
    static let mpegRates = [44_100, 48_000, 32_000]

    /// The header at `at` in `bytes`, nil when it isn't one (or the bytes end before it).
    static func parse(_ format: Format, _ bytes: UnsafeRawBufferPointer, at: Int) -> Fields? {
        guard at >= 0, at + headerLength(format) <= bytes.count else { return nil }
        let b0 = bytes[at], b1 = bytes[at + 1], b2 = bytes[at + 2], b3 = bytes[at + 3]
        switch format {
        case .mp3:
            // 11 sync bits, a version that exists (not 01), layer III (01).
            guard b0 == 0xFF, b1 & 0xE6 == 0xE2 else { return nil }
            let version = (b1 >> 3) & 0x3
            guard version != 1 else { return nil }
            let bitrateIndex = Int(b2 >> 4), rateIndex = Int((b2 >> 2) & 0x3)
            // Free format (0) and the forbidden index (15) aren't read.
            guard bitrateIndex > 0, bitrateIndex < 15, rateIndex < 3 else { return nil }
            let isMPEG1 = version == 3
            let rate = mpegRates[rateIndex] / (isMPEG1 ? 1 : version == 2 ? 2 : 4)
            let kilobits = (isMPEG1 ? mpeg1Kilobits : mpeg2Kilobits)[bitrateIndex]
            let padding = Int((b2 >> 1) & 0x1)
            let length = (isMPEG1 ? 144_000 : 72_000) * kilobits / rate + padding
            let stream = UInt32(b1 & 0xFE) << 8 | UInt32(b2 & 0x0C)
            return Fields(length: length, packetSkip: 0, stream: stream, kilobits: kilobits, sampleRate: rate,
                          samplesPerFrame: isMPEG1 ? 1_152 : 576, isMono: b3 >> 6 == 3)
        case .adts:
            let b4 = bytes[at + 4], b5 = bytes[at + 5], b6 = bytes[at + 6]
            // 12 sync bits, layer 00.
            guard b0 == 0xFF, b1 & 0xF6 == 0xF0 else { return nil }
            let rateIndex = Int((b2 >> 2) & 0x0F)
            guard rateIndex < ADTSFrames.sampleRates.count else { return nil }
            let skip = b1 & 0x01 == 1 ? 7 : 9
            let length = (Int(b3 & 0x03) << 11) | (Int(b4) << 3) | (Int(b5) >> 5)
            // One raw data block per frame: what Apple's parser makes one packet of 1024 samples.
            guard length > skip, b6 & 0x03 == 0 else { return nil }
            let stream = UInt32(b1 & 0xF6) << 16 | UInt32(b2 & 0xFD) << 8 | UInt32(b3 & 0xC0)
            return Fields(length: length, packetSkip: skip, stream: stream, kilobits: 0,
                          sampleRate: ADTSFrames.sampleRates[rateIndex], samplesPerFrame: 1_024,
                          isMono: (Int(b2 & 0x01) << 2 | Int(b3 >> 6)) == 1)
        }
    }
}

/// Where a file's audio ends: before the tags at its end, found backwards from the file's end as
/// TagLib finds them, by small reads and jumps by their own sizes (no tag is ever read through):
/// an ID3v1 tag (the last 128 bytes, `TAG`, and an extended `TAG+` of 227 bytes before it), an
/// APE tag by its footer (`APETAGEX`, APEv1 or v2, with or without a header: its size gives its
/// start), Lyrics3 v2 (`LYRICS200` after its 6-digit size, checked at its `LYRICSBEGIN`) and v1
/// (`LYRICSEND`, its `LYRICSBEGIN` searched in the 5,100 bytes before), and an appended ID3v2 tag by
/// its footer (`3DI`, checked at its `ID3`). In any order, each before the one after it. An
/// appended ID3v2 tag without a footer is found by the frame run (`EngineFrameRun`) at its header.
///
/// The walk gives every end it found, from the file's length down (`Step.done`): a tag's size is
/// the tag's word only, so the frame run trusts an end only where its frames end exactly, and falls
/// back to the next one up otherwise (an APE footer's size can be anything: its 32 bytes are an
/// end of their own before the start its size gives). An end at the audio's start is never one.
///
/// Asks its caller for bytes as the walks do (`step`, then `feed`).
struct EngineAudioTail: Equatable, Sendable {
    enum Step: Equatable, Sendable {
        /// Hand over bytes that hold this range.
        case need(Range<Int64>)
        /// The ends found, from the file's length down: the audio ends at the last one the frames
        /// agree with.
        case done([Int64])
    }

    private enum Check: Equatable, Sendable {
        /// The bytes before `end`: which tag ends there.
        case look
        /// A tag's start found by its size: the mark has to be there.
        case mark(at: Int64, text: [UInt8])
        /// Lyrics3 v1: the last `LYRICSBEGIN` in these bytes.
        case lyricsBegin(Range<Int64>)
        /// A footer-only APE tag's start by its size: its first item has to be there (`footer` is
        /// where the items end).
        case apeItem(at: Int64, footer: Int64)
    }

    /// The tags' bytes looked at before `end` at once: an ID3v1 tag with its extension (355) and
    /// what comes before it.
    static let window: Int64 = 512
    /// Lyrics3 v1 is at most 5,100 bytes between its marks.
    static let lyrics1Reach: Int64 = 5_100

    /// Never at or below this (the first audio frame).
    let floor: Int64
    private(set) var end: Int64
    /// Every end found, from the file's length down.
    private(set) var ends: [Int64]
    /// A tag was found whose size, mark or first item disagrees with where it says it starts: not
    /// trusted (the walk stopped there); the reader logs it.
    private(set) var rejected = false
    private(set) var step: Step
    private var check = Check.look
    private var rounds = 0

    init(fileLength: Int64, floor: Int64) {
        self.floor = max(0, floor)
        end = max(fileLength, self.floor)
        ends = [end]
        step = .done(ends)
        step = advance(Data(), at: 0)
    }

    /// Takes bytes from file offset `offset` (any `Data`) and says what is needed next, or the end.
    mutating func feed(_ bytes: Data, at offset: Int64) -> Step {
        guard case .need = step else { return step }
        step = advance(bytes, at: offset)
        return step
    }

    private static let id3v1 = Array("TAG".utf8), id3v1Extended = Array("TAG+".utf8), ape = Array("APETAGEX".utf8)
    private static let lyrics200 = Array("LYRICS200".utf8), lyricsEnd = Array("LYRICSEND".utf8), lyricsBegin = Array("LYRICSBEGIN".utf8)
    private static let id3Footer = Array("3DI".utf8), id3Header = Array("ID3".utf8)

    /// A tag starts at `start`: the audio ends there, if that lies above the audio's start and below
    /// the end so far.
    private mutating func reject() -> Step {
        rejected = true
        return .done(ends)
    }

    @discardableResult
    private mutating func take(_ start: Int64) -> Bool {
        guard start > floor, start < end else { return false }
        end = start
        ends.append(start)
        return true
    }

    private mutating func advance(_ data: Data, at offset: Int64) -> Step {
        let bytes = [UInt8](data)
        func has(_ range: Range<Int64>) -> Bool { range.lowerBound >= offset && range.upperBound <= offset + Int64(bytes.count) }
        func byte(_ at: Int64) -> UInt8 { bytes[Int(at - offset)] }
        func matches(_ at: Int64, _ mark: [UInt8]) -> Bool {
            guard at >= floor, at + Int64(mark.count) <= end, has(at..<at + Int64(mark.count)) else { return false }
            return mark.indices.allSatisfy { byte(at + Int64($0)) == mark[$0] }
        }
        func little32(_ at: Int64) -> Int64 { (0..<4).reduce(Int64(0)) { $0 | Int64(byte(at + Int64($1))) << (8 * Int64($1)) } }
        while rounds < 32 {
            rounds += 1
            switch check {
            case .look:
                let range = max(floor, end - Self.window)..<end
                guard !range.isEmpty else { return .done(ends) }
                guard has(range) else { return .need(range) }
                if end - floor >= 128, matches(end - 128, Self.id3v1) {
                    take(end - 128)
                    if end - floor >= 227, matches(end - 227, Self.id3v1Extended) { take(end - 227) }
                } else if end - floor >= 32, matches(end - 32, Self.ape), little32(end - 32 + 20) & (1 << 29) == 0 {
                    // A footer (bit 29 clear): its 32 bytes are a tag's end in any case. Its size
                    // counts the items and the footer; bit 31 says a 32-byte header comes before
                    // them, which has to be there.
                    let size = little32(end - 32 + 12)
                    let hasHeader = little32(end - 32 + 20) & (1 << 31) != 0
                    let footer = end - 32
                    guard take(footer), size >= 32 else { return reject() }
                    let start = footer + 32 - size - (hasHeader ? 32 : 0)
                    if hasHeader {
                        guard start > floor else { return reject() }
                        check = .mark(at: start, text: Self.ape)
                    } else if start != footer {
                        guard start > floor else { return reject() }
                        check = .apeItem(at: start, footer: footer)
                    }
                    // (An empty tag, size 32, is its footer alone: the walk goes on before it.)
                } else if end - floor >= 15 + 11, matches(end - 9, Self.lyrics200) {
                    let digits = (0..<6).map { byte(end - 15 + Int64($0)) }
                    guard digits.allSatisfy({ (0x30...0x39).contains($0) }) else { return reject() }
                    let size = digits.reduce(Int64(0)) { $0 * 10 + Int64($1 - 0x30) }
                    let start = end - 15 - size
                    guard start > floor else { return reject() }
                    check = .mark(at: start, text: Self.lyricsBegin)
                } else if end - floor >= 9 + 11, matches(end - 9, Self.lyricsEnd) {
                    check = .lyricsBegin(max(floor, end - 9 - Self.lyrics1Reach)..<end - 9)
                } else if end - floor >= 20, matches(end - 10, Self.id3Footer) {
                    let size = (0..<4).reduce(Int64(0)) { $0 << 7 | Int64(byte(end - 4 + Int64($1)) & 0x7F) }
                    let start = end - 20 - size
                    guard start > floor else { return reject() }
                    check = .mark(at: start, text: Self.id3Header)
                } else {
                    return .done(ends)
                }
            case .mark(let at, let text):
                let range = at..<at + Int64(text.count)
                guard has(range) else { return .need(range) }
                // A mark missing where the size says: the tag's size isn't trusted, the walk stops.
                guard matches(at, text), take(at) else { return reject() }
                check = .look
            case .apeItem(let at, let footer):
                // An item: its value's size and flags (4 bytes each, little endian), a key of 2 to
                // 255 printable ASCII characters and a NUL, then the value, within the tag.
                let range = at..<min(footer, at + 8 + 256)
                guard range.count >= 11 else { return reject() }
                guard has(range) else { return .need(range) }
                let size = little32(at)
                var key = at + 8
                while key < range.upperBound, (0x20...0x7E).contains(byte(key)) { key += 1 }
                let keyLength = key - at - 8
                guard key < range.upperBound, byte(key) == 0, (2...255).contains(keyLength), key + 1 + size <= footer, take(at)
                else { return reject() }
                check = .look
            case .lyricsBegin(let range):
                guard has(range) else { return .need(range) }
                let window = Data(bytes[Int(range.lowerBound - offset)..<Int(range.upperBound - offset)])
                guard let found = window.range(of: Data(Self.lyricsBegin), options: .backwards),
                      take(range.lowerBound + Int64(found.lowerBound - window.startIndex))
                else { return reject() }
                check = .look
            }
        }
        return .done(ends)
    }
}

/// Frames counted by their headers, one after the other, from a frame whose index is known: the
/// first audio frame (index 0), or a CBR MP3's frame found by arithmetic (`EngineAudioStreamReader`).
///
/// Every header is checked: the frame sync, a header of the same stream as the first, and its
/// length within the audio. What follows the last frame ends the run: the frame count of the file's
/// tag (`limit`), the audio's end (`audioEnd`: before the tags at the file's end, `EngineAudioTail`;
/// a frame, or a header, cut by it is left out), an appended ID3v2 tag that runs to it (found by its
/// header), or zeros that run all the way to it (padding). The frames may end so before the tag's
/// count: the user's ruling of 2026-11-23 ("End where the audio ends"), the song then ends where its
/// audio does (`endedShort`). Anything else where a header has to be (zeros followed by frames
/// again, other bytes) is damage (`isDamaged`), never a skip.
///
/// A stream's run starts with the file's length as its end, the tags not looked for yet; at the
/// first place where a header isn't, it waits (`awaitsTail`) for its reader to find the tags
/// (`setAudioEnds`), which is a few small reads at the file's end, never a wait for a tag's bytes.
///
/// **An end from the tags is trusted only where the frames end exactly**, at or after every frame
/// counted: an end inside the counted frames, or one that would cut a frame, is ignored for the
/// next end up (`ignoredTags`, which the reader logs), down to the file's length. Only the file's
/// own end cuts a frame (the audio ends before it: a cut download, the user's ruling).
///
/// **A source whose length isn't known yet** (a converted song still arriving, `fileLength` nil):
/// the run has no end by bytes and counts on as they come. It has no tags to look for, so what
/// isn't a header where one has to be is damage at once (zeros too). `setFileLength(_:)` tells it
/// the end once the transfer has ended; `endsInsideAFrame` then says whether the bytes stopped
/// inside a frame or a header (a cut transfer, which the source fails) or on a frame's edge.
struct EngineFrameRun: Equatable, Sendable {
    enum State: Equatable, Sendable {
        /// More frames may follow: the bytes after `next` haven't been looked at.
        case open
        /// The last frame is counted.
        case ended
        /// A header that should be there isn't, and neither the audio's end nor padding to it is.
        case damaged
    }

    let format: EngineFrameHeader.Format
    /// The first frame's `Fields.stream`: every frame's has to be the same.
    let stream: UInt32
    /// The index of the first frame counted.
    let firstIndex: Int
    /// Where the audio ends: the file's length, or the start of the tags at its end once known.
    private(set) var audioEnd: Int64
    /// The ends further up, to fall back on (the file's length first).
    private var fallbackEnds: [Int64] = []
    /// Whether the tags have been looked for (their ends set), not only the file's length known.
    private(set) var knowsTags: Bool
    /// An end the tags gave disagreed with the frames and was ignored.
    private(set) var ignoredTags = false
    /// Whether the first frame counted is mono: a frame at a tag's end has to match it to show that
    /// the end is wrong.
    private var firstIsMono: Bool?
    /// Whether the bytes' end is known (false: a converted song still arriving).
    private(set) var endIsKnown: Bool
    /// The file's own end lies inside a frame or a frame's header: for a download, the audio ends
    /// before it (the user's ruling); for a converted song, the transfer was cut.
    private(set) var endsInsideAFrame = false

    /// The end the tags gave is reached; it holds only if no frame of the stream starts there.
    private var isAtTagsEnd: Bool { next >= audioEnd && !fallbackEnds.isEmpty }
    /// The file's own end.
    private var fileEnd: Int64 { fallbackEnds.first ?? audioEnd }
    /// The frames the file's tag says it has (MP3's Xing/Info or VBRI count); nil when it says none.
    let limit: Int?
    private(set) var offsets: [Int64]
    /// Only the frames' number and the last one's start are kept, not every frame's (a converted
    /// song's fetcher counts its frames to check the transfer's end and never looks one up: a
    /// 10-hour song has 1.7 million frames, 13 MB of offsets). `bounds(of:)` is nil then.
    let countsOnly: Bool
    private var counted = 0
    /// Where the frame counted last starts.
    private(set) var lastFrameStart: Int64?
    /// Where the next frame's header has to be: the end of the last frame counted.
    private(set) var next: Int64
    private(set) var state: State
    /// No header at `next`: the tags at the file's end are to be found first (`setAudioEnd`).
    private(set) var awaitsTail = false
    /// Zeros at `next`: padding only if they run all the way to `audioEnd`, read to tell.
    private(set) var awaitsPadding = false

    /// The most bytes of zeros between the last frame and the audio's end read as padding.
    static let largestPadding: Int64 = 4 << 20

    /// A run whose first frame (index `firstIndex`) starts at `offset`; nothing counted yet.
    /// `tagEnds`: the ends the tags gave at the open (a download, `EngineAudioTail`), from the
    /// file's length down; nil for a stream (the file's length until its tags are found).
    /// `fileLength` nil: not known yet (`setFileLength(_:)` says it later; no tags are looked for).
    init(
        format: EngineFrameHeader.Format, stream: UInt32, firstIndex: Int, offset: Int64, fileLength: Int64?, tagEnds: [Int64]?,
        tagsRejected: Bool = false, limit: Int?, countsOnly: Bool = false
    ) {
        self.countsOnly = countsOnly
        self.format = format
        self.stream = stream
        self.firstIndex = firstIndex
        self.limit = limit
        offsets = []
        next = offset
        state = .open
        audioEnd = fileLength ?? .max
        endIsKnown = fileLength != nil
        knowsTags = fileLength == nil
        if let tagEnds, fileLength != nil { setAudioEnds(tagEnds, rejected: tagsRejected) }
        settle()
    }

    /// The bytes end at `length`, learnt after the frames before it were counted (a converted
    /// song's transfer has ended). A frame counted by its header that runs past the end is taken
    /// back; bytes after the last frame that haven't been looked at yet are counted by the next
    /// `extend` as before, now against this end. Nothing happens when the end was known already.
    mutating func setFileLength(_ length: Int64) {
        guard !endIsKnown else { return }
        endIsKnown = true
        audioEnd = max(length, 0)
        // (Only the frame counted last can run past the end: its header was the last one seen.)
        if next > audioEnd, let last = lastFrameStart, endIndex > firstIndex {
            if countsOnly { counted -= 1 } else { offsets.removeLast() }
            lastFrameStart = countsOnly ? nil : offsets.last
            next = last
            endsInsideAFrame = true
        }
        guard state == .open else { return }
        if endsInsideAFrame {
            state = .ended
        } else if audioEnd - next < Int64(EngineFrameHeader.headerLength(format)), next < audioEnd {
            // Fewer bytes than a header after the last frame.
            endsInsideAFrame = true
            state = .ended
        } else {
            settle()
        }
    }

    /// One past the index of the last frame counted.
    var endIndex: Int { firstIndex + (countsOnly ? counted : offsets.count) }
    var isEnded: Bool { state == .ended }
    var isDamaged: Bool { state == .damaged }
    /// The frames ended before the tag's count.
    var endedShort: Bool { state == .ended && limit.map { endIndex < $0 } == true }

    /// The bytes the run needs next to count on: a few headers' (`ask`), or the padding to the
    /// audio's end.
    func neededBytes(ask: Int64) -> Range<Int64> {
        if isAtTagsEnd { return next..<min(fileEnd, next + ask) }
        return awaitsPadding ? next..<audioEnd : next..<min(audioEnd, next + ask)
    }

    /// The bytes of frame `index`, nil when it isn't counted.
    func bounds(of index: Int) -> Range<Int64>? {
        guard !countsOnly, index >= firstIndex, index < endIndex else { return nil }
        let i = index - firstIndex
        return offsets[i]..<(i + 1 < offsets.count ? offsets[i + 1] : next)
    }

    /// The ends the tags at the file's end gave (`EngineAudioTail`, from the file's length down):
    /// the audio ends at the last one, unless it lies inside the frames counted (then the next one
    /// up). The frames counted are never cut.
    /// `rejected`: the walk found a tag it didn't trust (`EngineAudioTail.rejected`).
    mutating func setAudioEnds(_ ends: [Int64], rejected: Bool = false) {
        guard !knowsTags else { return }
        knowsTags = true
        if rejected { ignoredTags = true }
        awaitsTail = false
        var list = ends.filter { $0 <= audioEnd }
        if list.first != audioEnd { list.insert(audioEnd, at: 0) }
        while list.count > 1, let last = list.last, last < next {
            list.removeLast()
            ignoredTags = true
        }
        audioEnd = list.removeLast()
        fallbackEnds = list
        if state == .open { settle() }
    }

    /// Counts the frames whose headers lie in `bytes` (the file's bytes from `offset` on), from
    /// `next` on, as far as they go.
    mutating func extend(_ bytes: Data, at offset: Int64) {
        guard state == .open, !awaitsTail, next >= offset, next < offset + Int64(bytes.count) else { return }
        bytes.withUnsafeBytes { raw in
            while state == .open {
                let at = Int(next - offset)
                guard at < raw.count else { return }
                if isAtTagsEnd {
                    // At a tag's end: a frame of the stream starting there shows the tag's size is
                    // wrong (an APE size can land on any frame's start): the next end up.
                    let headerLength = EngineFrameHeader.headerLength(format)
                    guard at + headerLength <= raw.count || next + Int64(raw.count - at) >= fileEnd else { return }
                    if let fields = EngineFrameHeader.parse(format, raw, at: at), fields.stream == stream, fields.isMono == firstIsMono,
                       next + Int64(fields.length) <= fileEnd, let up = fallbackEnds.popLast() {
                        ignoredTags = true
                        audioEnd = up
                        continue
                    }
                    state = .ended
                    return
                }
                let left = audioEnd - next
                guard at + EngineFrameHeader.headerLength(format) <= raw.count || Int64(raw.count - at) >= left else { return }
                if let fields = EngineFrameHeader.parse(format, raw, at: at), fields.stream == stream {
                    let end = next + Int64(fields.length)
                    if end > audioEnd, let up = fallbackEnds.popLast() {
                        // A tag's end that cuts a frame: not trusted, the next one up.
                        ignoredTags = true
                        audioEnd = up
                        continue
                    }
                    guard end <= audioEnd else {
                        // A frame cut by the file's end: the audio ends before it.
                        endsInsideAFrame = true
                        state = .ended
                        return
                    }
                    if firstIsMono == nil { firstIsMono = fields.isMono }
                    if countsOnly { counted += 1 } else { offsets.append(next) }
                    lastFrameStart = next
                    next = end
                    settle()
                    continue
                }
                if left < Int64(EngineFrameHeader.headerLength(format)) {
                    // A header cut by the audio's end.
                    if fallbackEnds.isEmpty { endsInsideAFrame = true }
                    state = .ended
                    return
                }
                // An appended ID3v2 tag that runs to the audio's end (its 10-byte header says).
                if raw[at] == 0x49, left >= 10 {
                    guard at + 10 <= raw.count else { return }
                    let head = Data(UnsafeRawBufferPointer(rebasing: raw[at..<at + 10]))
                    if let length = EngineID3.tagLength(head), length == left {
                        state = .ended
                        return
                    }
                }
                guard knowsTags else {
                    awaitsTail = true
                    return
                }
                guard raw[at] == 0, left <= Self.largestPadding else {
                    state = .damaged
                    return
                }
                awaitsPadding = true
                guard Int64(raw.count - at) >= left else { return }
                awaitsPadding = false
                let padding = UnsafeRawBufferPointer(rebasing: raw[at..<at + Int(left)])
                state = padding.allSatisfy { $0 == 0 } ? .ended : .damaged
            }
        }
    }

    /// Ends the run when its count or the audio's end is reached.
    private mutating func settle() {
        guard state == .open else { return }
        if let limit, endIndex >= limit {
            state = .ended
        } else if next >= audioEnd, !isAtTagsEnd {
            // (At a tag's end the bytes there are looked at first: `extend`.)
            state = .ended
        }
    }
}

/// ID3v2 tags before the audio (MP3, sometimes ADTS): their length from their 10-byte header, and
/// the frame heads inside them, so a reader skips a tag by its size and reads only the `COMM`
/// frames (for iTunes' `iTunSMPB`), never a picture.
enum EngineID3 {
    /// A tag's whole length (header, body, footer) from its first 10 bytes; nil when they aren't
    /// an ID3v2 header.
    static func tagLength(_ head: Data) -> Int64? {
        let b = [UInt8](head.prefix(10))
        guard b.count == 10, b[0] == 0x49, b[1] == 0x44, b[2] == 0x33, b[3] < 0xFF, b[4] < 0xFF,
              b[6] & 0x80 == 0, b[7] & 0x80 == 0, b[8] & 0x80 == 0, b[9] & 0x80 == 0
        else { return nil }
        let size = Int64(b[6]) << 21 | Int64(b[7]) << 14 | Int64(b[8]) << 7 | Int64(b[9])
        let footer: Int64 = b[5] & 0x10 != 0 ? 10 : 0
        return 10 + size + footer
    }

    /// Whether the frames of the tag with this header can be walked: versions 2.2 to 2.4, without
    /// unsynchronisation or an extended header (which this walk doesn't read: an `iTunSMPB` in
    /// such a tag is not found).
    static func isWalkable(_ head: Data) -> Bool {
        let b = [UInt8](head.prefix(10))
        guard b.count == 10, (2...4).contains(b[3]) else { return false }
        return b[5] & 0xC0 == 0
    }

    /// Bytes of a frame head in a tag of `version` (2: 6, else 10).
    static func frameHeadLength(version: UInt8) -> Int { version == 2 ? 6 : 10 }

    /// A frame head: its id and its body's size; nil at the padding (a zero byte) or on damage.
    static func frameHead(_ bytes: Data, version: UInt8) -> (id: String, size: Int64)? {
        let b = [UInt8](bytes.prefix(frameHeadLength(version: version)))
        guard b.count == frameHeadLength(version: version), b[0] != 0 else { return nil }
        let idLength = version == 2 ? 3 : 4
        guard b[0..<idLength].allSatisfy({ (0x30...0x39).contains($0) || (0x41...0x5A).contains($0) }) else { return nil }
        let id = String(decoding: b[0..<idLength], as: UTF8.self)
        let size: Int64 = switch version {
        case 2: Int64(b[3]) << 16 | Int64(b[4]) << 8 | Int64(b[5])
        case 3: Int64(b[4]) << 24 | Int64(b[5]) << 16 | Int64(b[6]) << 8 | Int64(b[7])
        default: Int64(b[4] & 0x7F) << 21 | Int64(b[5] & 0x7F) << 14 | Int64(b[6] & 0x7F) << 7 | Int64(b[7] & 0x7F)
        }
        return (id, size)
    }

    /// The comment frame's id in a tag of `version`.
    static func commentID(version: UInt8) -> String { version == 2 ? "COM" : "COMM" }
}
