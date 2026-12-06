import AudioToolbox
import Foundation

/// What a PCM file's header says about its samples (WAV, AIFF/AIFC or CAF with lpcm), or about
/// its packets when they hold a codec Apple's converter decodes (Phase 36, increment 3: `codec`).
struct PCMFormat: Equatable, Sendable {
    enum Container: String, Equatable, Sendable {
        case wav, aiff, caf
    }

    /// How one sample is stored.
    enum Encoding: Equatable, Sendable {
        /// 8-bit WAV: 128 is zero.
        case unsignedInteger
        case signedInteger(bigEndian: Bool)
        /// IEEE 754, 4 or 8 bytes.
        case float(bigEndian: Bool)
        /// Packets of a codec (`PCMCodec`), decoded by Apple's converter (`PCMCodecTrackReader`).
        case codec(PCMCodec)
    }

    let container: Container
    let sampleRate: Int
    let channels: Int
    /// The header's bits per sample (the valid bits; 32 or 64 for floats; a codec's as the header
    /// says it, 0 too). Reported only.
    let bitsPerSample: Int
    /// Bytes of one sample of one channel in the file (its container: 1, 2, 3, 4 or 8; 0 for a
    /// codec, whose packets have their own size).
    let bytesPerSample: Int
    let encoding: Encoding
    /// The channels' speakers as the header says them (`EngineChannelLayout`): a WAV's channel mask,
    /// an AIFF's `CHAN` or a CAF's `chan` chunk; `unknown` without one.
    var channelLayout: EngineChannelLayout = .unknown

    var bytesPerFrame: Int { bytesPerSample * channels }

    /// The codec's, nil for linear PCM.
    var codec: PCMCodec? {
        if case .codec(let codec) = encoding { codec } else { nil }
    }

    /// Bytes and samples per channel of one packet: a frame for linear PCM, the codec's packet.
    var packetBytes: Int { codec?.bytesPerPacket ?? bytesPerFrame }
    var packetFrames: Int { codec?.framesPerPacket ?? 1 }

    /// Bits per sample of the reader's output: 16 for 8- and 16-bit sources and every codec, 32
    /// for the rest.
    var outputBits: Int {
        switch encoding {
        case .float: 32
        case .codec: 16
        default: bytesPerSample <= 2 ? 16 : 32
        }
    }

    /// Whether a reader has a conversion for it (any other is `.unsupportedEncoding`): 1 to 8
    /// channels (as FLAC), 8-bit unsigned or signed, 16/24/32-bit signed, 32/64-bit float; a codec
    /// whose packets fit its own rules (`PCMCodec.fits(channels:)`).
    var isReadable: Bool {
        guard (1...8).contains(channels), sampleRate > 0 else { return false }
        let bitsFit = bitsPerSample > 0 && bitsPerSample <= bytesPerSample * 8
        switch encoding {
        case .codec(let codec): return codec.fits(channels: channels)
        case .unsignedInteger: return bitsFit && bytesPerSample == 1
        case .signedInteger: return bitsFit && (1...4).contains(bytesPerSample)
        case .float: return bitsFit && (bytesPerSample == 4 || bytesPerSample == 8)
        }
    }
}

/// Where a PCM file's samples are: its format, the first byte of the audio and how many whole
/// frames follow it in the file (for a codec: its whole packets, and the samples they play).
struct PCMLayout: Equatable, Sendable {
    let format: PCMFormat
    let audioStart: Int64
    /// Playable samples per channel. Linear PCM: the data chunk's bytes over the bytes per frame,
    /// whole frames only. A codec: its whole packets' samples, or fewer where the header says
    /// where they end (`PCMHeaderWalk`: a WAV's `fact`, a CAF's `pakt`).
    let frameCount: Int64
    let fileLength: Int64
    /// The whole packets in the file (linear PCM: its frames).
    let packetCount: Int64
    /// Decoded samples before the first playable one (a CAF `pakt`'s priming; 0 otherwise).
    var priming: Int64 = 0

    /// Just after the last whole packet (trailing chunks and a part packet are not audio).
    var audioEnd: Int64 { audioStart + packetCount * Int64(format.packetBytes) }

    /// A codec's layout with a CAF packet table's valid frames and priming (`pakt`, read after the
    /// audio), when the packets hold them; itself otherwise (linear PCM too).
    func applying(packetTable table: PCMHeaderWalk.PacketTable) -> PCMLayout {
        guard format.codec != nil, let total = PCMHeaderWalk.playable(table, packets: packetCount, framesPerPacket: format.packetFrames) else {
            return self
        }
        var layout = PCMLayout(format: format, audioStart: audioStart, frameCount: total.frames, fileLength: fileLength, packetCount: packetCount)
        layout.priming = total.priming
        return layout
    }
}

/// Walks a PCM file's header chunk by chunk to its format chunk and its data chunk, asking its
/// caller for bytes as it goes (as `FLACHeaderWalk` does): the caller fetches the range of the
/// step (or more, or less) and hands it over with `feed`; the walk takes everything it can from
/// what it was given before it asks again.
///
/// The format is sniffed from the magic bytes, not from a container word: `RIFF…WAVE` (WAV),
/// `FORM…AIFF` or `FORM…AIFC`, `caff` (version 1). Only chunk heads and the format chunk's
/// body (and AIFF's 8-byte `SSND` head) are read; every other chunk (a `LIST` or `id3 ` with a
/// picture, `bext`, `JUNK`, `free`, `pakt`) is skipped by its size without its body being asked
/// for, except the channel layout's (AIFF's `CHAN`, CAF's `chan`: its first 172 bytes, room for 8
/// channel descriptions), and for a codec a WAV's `fact` (4 bytes), a CAF's `kuki` (up to 1,100
/// bytes) and `pakt` head (24 bytes). The walk ends at the data chunk's head: the audio isn't
/// read, and a chunk after it isn't either (the layout is then unknown; a CAF `pakt` after the
/// audio is the CAF open's, `EngineAudioFileReader.readCAFLayout`).
///
/// **Codecs** (Phase 36, increment 3; `PCMCodec`, the API gotchas of `phases/36-engine-only.md`):
/// WAV format tags 7 (µ-law) and 6 (A-law), also as `WAVE_FORMAT_EXTENSIBLE`'s subformat, 2
/// (Microsoft ADPCM), 0x11 (DVI/IMA ADPCM) and 0x31 (GSM 6.10); AIFC `ulaw`, `alaw` and `ima4`;
/// CAF `ulaw`, `alaw`, `ima4` and the three WAV codecs' Apple IDs. Each one's packet size and
/// samples per packet are checked against its own rule (Apple's converter checks only some of
/// them). The samples: whole packets only; a WAV `fact` count that ends inside the last packet
/// cuts the encoder's padding (Apple's own reading ignores `fact` and plays it), any other is
/// ignored; AIFC's `COMM` counts packets; a CAF `pakt` gives the valid frames and the priming when
/// the packets hold them.
///
/// - **WAV** (little endian, chunks padded to even sizes): `fmt ` with tag 1 (integer PCM; 8 bit
///   unsigned), 3 (IEEE float) or `WAVE_FORMAT_EXTENSIBLE` with the PCM or float subformat GUID;
///   `fmt ` before `data`. The channel mask of `WAVE_FORMAT_EXTENSIBLE` is the layout
///   (`EngineChannelLayout.wave(mask:channels:)`). A `data` size of 0 or `0xFFFFFFFF` (a streaming writer's) means to the
///   end of the file, unless the RIFF size counts bytes after it and a chunk's head follows (a
///   real empty data chunk: no audio). That look is at the 8 bytes after the head, so audio
///   that happens to begin with four printable characters and a size that fits the file reads as
///   a chunk (rare, and only when the RIFF size isn't a streaming writer's 0 or `0xFFFFFFFF`).
///   `RF64`, `BW64` and `RIFX` are unsupported.
/// - **AIFF/AIFC** (big endian, padded to even): `COMM` (the rate an 80-bit extended float, which
///   has to be a whole number) and `SSND` (the audio `offset` bytes after its 8-byte head), in
///   either order. AIFC types `NONE`, `twos`, `sowt`, `fl32`/`FL32`, `fl64`/`FL64`, and `in24`
///   and `in32` (big-endian integers: what Apple's own writer puts in every AIFF file of 24 and
///   32 bits, which it writes as AIFC); others are unsupported. The frames are the fewer of
///   `COMM`'s count and those in `SSND`.
/// - **CAF** (big endian, no padding): `desc` first, format `lpcm` only (Apple Lossless, AAC and
///   the other packetized formats are unsupported), its flags CAF's own (`CAFFile.h`: bit 0
///   float, bit 1 little endian); the `data` body begins with a 4-byte edit count; a negative
///   size means to the end of the file.
///
/// **A data size that claims more than the file holds** is cut to the whole frames the file has
/// (a download cut short, a writer that never fixed its sizes): what is there plays, its total
/// exact. Chunks after the data are not audio.
///
/// **Sizes from the file** are clamped before any arithmetic (`largestChunkSize`), so no header,
/// however damaged, makes an offset overflow (a trap).
///
/// Failures are steps: `EngineFailure.unreadable(.pcm, …)` (`notThisFormat`, `damagedHeader`,
/// `unsupportedEncoding`, `truncated`, `noAudio`), or `.unsupportedSampleRate` for a rate that
/// isn't a whole number. Whether the timeline takes the rate is the reader's check.
struct PCMHeaderWalk: Sendable {
    enum Step: Equatable, Sendable {
        /// Hand over bytes that start at or before this range's start; any part of it is used.
        case need(Range<Int64>)
        case done(PCMLayout)
        case failed(EngineFailure)
    }

    /// A CAF packet table's head (`CAFPacketTableHeader` after its packet count): the valid
    /// frames, the priming frames and the remainder frames.
    struct PacketTable: Equatable, Sendable {
        let validFrames: Int64
        let primingFrames: Int64
        let remainderFrames: Int64

        /// The 24 bytes of the head (big endian), nil when fewer.
        init?(_ b: [UInt8]) {
            guard b.count >= 24 else { return nil }
            func big(_ at: Int, _ width: Int) -> UInt64 { b[at..<at + width].reduce(0) { $0 << 8 | UInt64($1) } }
            validFrames = Int64(bitPattern: big(8, 8))
            primingFrames = Int64(Int32(bitPattern: UInt32(big(16, 4))))
            remainderFrames = Int64(Int32(bitPattern: UInt32(big(20, 4))))
        }
    }

    /// The playable samples and the priming a packet table gives for `packets` packets of
    /// `framesPerPacket` samples: nil when they don't fit (no valid frame, a negative priming, or
    /// more than the packets hold), and the packets' own count is used.
    static func playable(_ table: PacketTable, packets: Int64, framesPerPacket: Int) -> (frames: Int64, priming: Int64)? {
        let all = packets * Int64(framesPerPacket)
        guard table.validFrames > 0, table.primingFrames >= 0, table.validFrames <= all, table.primingFrames <= all - table.validFrames else { return nil }
        return (table.validFrames, table.primingFrames)
    }

    let fileLength: Int64
    /// How many bytes each request asks for at least (fewer only at the end of the file).
    let readAhead: Int
    private(set) var step: Step
    /// The format once its chunk is read (before the data chunk is found).
    private(set) var format: PCMFormat?

    private enum Stage: Sendable {
        case magic
        case chunkHead
        /// A chunk's body (or the first `want` bytes of it), the chunk's id and its size.
        case body(id: UInt32, size: Int64, want: Int)
        /// WAV: the 8 bytes after a `data` head whose size is 0 or `0xFFFFFFFF` (`openData`).
        case dataProbe
    }

    private var stage = Stage.magic
    private var container: PCMFormat.Container = .wav
    private var isAIFC = false
    /// Where the item being read starts.
    private var position: Int64 = 0
    /// The item's bytes that arrived so far (at most `formatChunkRead`), so any split of the bytes works.
    private var pending: [UInt8] = []
    /// AIFF: `COMM`'s frame count, and an `SSND` found before `COMM` (its audio's start and end).
    private var commonFrames: Int64?
    private var sound: (start: Int64, end: Int64)?
    /// WAV: the RIFF header's size (the bytes after its first 8), as written.
    private var riffSize: Int64 = 0
    /// AIFF's `CHAN` or CAF's `chan`, once read: the layout `finish` gives the format.
    private var chunkLayout: EngineChannelLayout?
    /// A codec's: a WAV's `fact` count, a CAF's `kuki` (its magic cookie) and `pakt` head, each
    /// the first one before the audio.
    private var factSamples: Int64?
    private var cookie: [UInt8]?
    private var packetTable: PacketTable?

    /// The most of a layout chunk read: its 12-byte head and 8 descriptions of 20 bytes.
    static let layoutChunkRead: Int64 = 12 + 8 * 20
    /// The most of a WAV `fmt ` read: `WAVEFORMATEX` (18 bytes) with Microsoft ADPCM's extension of
    /// 256 coefficient pairs (4 + 4 × 256 bytes), more than any other format chunk needs.
    static let formatChunkRead: Int64 = 18 + 4 + 4 * 256
    /// The most of a codec CAF's `kuki` read; a larger one is a failure (`unsupportedEncoding`).
    static let cookieChunkRead: Int64 = 1_100

    /// Larger values are cut to these, so that no offset the walk adds up can overflow: a file
    /// length, and every chunk size as soon as it is read (CAF's are 64-bit and may be anything).
    /// Every offset the walk computes is then below 2^62: a position at most a file length plus a
    /// head past the last one, plus at most one clamped size and a pad byte.
    static let largestFileLength: Int64 = 1 << 60
    static let largestChunkSize: Int64 = 1 << 60

    init(fileLength: Int64, readAhead: Int = 0) {
        self.fileLength = min(max(0, fileLength), Self.largestFileLength)
        self.readAhead = min(max(0, readAhead), FLACHeaderWalk.largestReadAhead)
        step = .failed(.unreadable(.pcm, .notThisFormat))
        step = advance(UnsafeBufferPointer(start: nil, count: 0), base: 0)
    }

    /// Takes bytes that start at file offset `offset` (any `Data`, a slice too) and says what is
    /// needed next, or the result.
    mutating func feed(_ bytes: Data, at offset: Int64) -> Step {
        guard case .need = step else { return step }
        let next = bytes.withUnsafeBytes { raw in
            advance(raw.bindMemory(to: UInt8.self), base: offset)
        }
        step = next
        return next
    }

    private static func fail(_ problem: EngineFailure.ReadProblem) -> Step {
        .failed(.unreadable(.pcm, problem))
    }

    private var headLength: Int { container == .caf ? 12 : 8 }

    private mutating func advance(_ bytes: UnsafeBufferPointer<UInt8>, base: Int64) -> Step {
        while true {
            let want: Int
            switch stage {
            case .magic:
                guard fileLength >= 12 else { return Self.fail(.notThisFormat) }
                want = 12
            case .chunkHead:
                want = headLength
                guard position + Int64(want) <= fileLength else {
                    // The chunks ended without the data chunk (or without the format's).
                    return Self.fail(format == nil ? .damagedHeader : .noAudio)
                }
            case .body(_, _, let bodyWant):
                want = bodyWant
                guard position + Int64(want) <= fileLength else { return Self.fail(.truncated) }
            case .dataProbe:
                // Fewer than a chunk head's bytes follow: they can only be audio.
                guard position + 8 <= fileLength else { return finishOpenData() }
                want = 8
            }

            let from = position + Int64(pending.count)
            if from >= base, from < base + Int64(bytes.count) {
                let start = Int(from - base)
                let take = min(want - pending.count, bytes.count - start)
                pending.append(contentsOf: bytes[start..<start + take])
            }
            guard pending.count == want else {
                // Ask from the first byte not kept yet, not from where this call started.
                let from = position + Int64(pending.count)
                let end = min(fileLength, position + Int64(max(want, readAhead)))
                return .need(from..<max(end, from + 1))
            }
            let item = pending
            pending.removeAll(keepingCapacity: true)
            if let result = take(item) { return result }
        }
    }

    // MARK: - Items

    private mutating func take(_ item: [UInt8]) -> Step? {
        switch stage {
        case .magic:
            let magic = Self.code(item, 0)
            let kind = Self.code(item, 8)
            if magic == Self.riff, kind == Self.wave {
                container = .wav
                riffSize = Int64(Self.little32(item, 4))
                position = 12
            } else if magic == Self.form, kind == Self.aiff || kind == Self.aifc {
                container = .aiff
                isAIFC = kind == Self.aifc
                position = 12
            } else if magic == Self.caff {
                guard Self.big16(item, 4) == 1 else { return Self.fail(.unsupportedEncoding) }
                container = .caf
                position = 8
            } else if magic == Self.rf64 || magic == Self.bw64 || magic == Self.rifx {
                return Self.fail(.unsupportedEncoding)
            } else {
                return Self.fail(.notThisFormat)
            }
            stage = .chunkHead
            return nil

        case .chunkHead:
            return chunk(id: Self.code(item, 0), item: item)

        case .body(let id, let size, _):
            return body(id: id, size: size, item)

        case .dataProbe:
            // A chunk's head here (four printable characters and a size that fits in the file):
            // the data chunk was really empty, and other chunks follow.
            let size = Int64(Self.little32(item, 4))
            let isHead = item[0..<4].allSatisfy { (0x20...0x7E).contains($0) } && position + 8 + size <= fileLength
            return isHead ? Self.fail(.noAudio) : finishOpenData()
        }
    }

    /// The audio of a WAV `data` chunk of size 0 or `0xFFFFFFFF`, from `position` to the end of
    /// the file.
    private func finishOpenData() -> Step {
        guard let format else { return Self.fail(.damagedHeader) }
        return finish(format, start: position, end: fileLength)
    }

    /// A chunk's head at `position`: read its body, skip it, or end the walk at the data.
    private mutating func chunk(id: UInt32, item: [UInt8]) -> Step? {
        let bodyStart = position + Int64(headLength)
        switch container {
        case .wav:
            // At most `0xFFFFFFFF`: below `largestChunkSize`.
            let size = Int64(Self.little32(item, 4))
            if id == Self.fmt {
                guard size >= 16 else { return Self.fail(.damagedHeader) }
                // A size past the file is read as far as the file goes (16 bytes at least).
                return read(id, size: size, want: min(size, Self.formatChunkRead, max(16, fileLength - bodyStart)), at: bodyStart)
            }
            if id == Self.fact, factSamples == nil, size >= 4 { return read(id, size: size, want: 4, at: bodyStart) }
            if id == Self.data {
                guard let format else { return Self.fail(.damagedHeader) }
                guard size == 0 || size == 0xFFFF_FFFF else { return finish(format, start: bodyStart, end: bodyStart + size) }
                return openData(at: bodyStart)
            }
            return skip(to: bodyStart + size + (size & 1))
        case .aiff:
            // At most `0xFFFFFFFF`: below `largestChunkSize`.
            let size = Int64(Self.big32(item, 4))
            if id == Self.comm {
                let want: Int64 = isAIFC ? 22 : 18
                guard size >= want else { return Self.fail(.damagedHeader) }
                return read(id, size: size, want: want, at: bodyStart)
            }
            if id == Self.ssnd {
                guard size >= 8 else { return Self.fail(.damagedHeader) }
                return read(id, size: size, want: 8, at: bodyStart)
            }
            if id == Self.chanUpper, size >= 12 { return read(id, size: size, want: min(size, Self.layoutChunkRead), at: bodyStart) }
            return skip(to: bodyStart + size + (size & 1))
        case .caf:
            let written = Int64(bitPattern: Self.big64(item, 4))
            // A negative size: the last chunk, to the end of the file (only `data` may be that).
            if id == Self.data, position != 8, written < 0 {
                guard let format else { return Self.fail(.damagedHeader) }
                return finish(format, start: bodyStart + 4, end: fileLength)
            }
            guard written >= 0 else { return Self.fail(.damagedHeader) }
            // Clamped before any arithmetic (a size may be up to `Int64.max`).
            let size = min(written, Self.largestChunkSize)
            // `desc` must be the first chunk.
            if position == 8 {
                guard id == Self.desc, size >= 32 else { return Self.fail(.damagedHeader) }
                return read(id, size: size, want: 32, at: bodyStart)
            }
            if id == Self.data {
                guard let format, size >= 4 else { return Self.fail(.damagedHeader) }
                return finish(format, start: bodyStart + 4, end: bodyStart + size)
            }
            if id == Self.chan, size >= 12 { return read(id, size: size, want: min(size, Self.layoutChunkRead), at: bodyStart) }
            // A codec's cookie and packet table; linear PCM's `kuki` and `pakt` (any size) are skipped.
            if id == Self.kuki, cookie == nil, size > 0, format?.codec != nil {
                guard size <= Self.cookieChunkRead else { return Self.fail(.unsupportedEncoding) }
                return read(id, size: size, want: size, at: bodyStart)
            }
            if id == Self.pakt, packetTable == nil, size >= 24, format?.codec != nil { return read(id, size: size, want: 24, at: bodyStart) }
            return skip(to: bodyStart + size)
        }
    }

    /// A WAV `data` chunk of size 0 or `0xFFFFFFFF` at `bodyStart`: a streaming writer's "to the
    /// end of the file", or a real empty chunk (size 0) with other chunks after it. It runs to
    /// the end when the RIFF header's own size agrees that nothing was counted after the data's
    /// head (0, `0xFFFFFFFF`, or ending at or before it, as a streaming writer leaves it), or
    /// else when the 8 bytes after the head aren't a chunk's head (`dataProbe`); otherwise it is
    /// no audio (`.noAudio`), never the following chunks played as noise.
    private mutating func openData(at bodyStart: Int64) -> Step? {
        position = bodyStart
        if riffSize == 0 || riffSize == 0xFFFF_FFFF || 8 + riffSize <= bodyStart { return finishOpenData() }
        stage = .dataProbe
        return nil
    }

    private mutating func read(_ id: UInt32, size: Int64, want: Int64, at bodyStart: Int64) -> Step? {
        position = bodyStart
        stage = .body(id: id, size: size, want: Int(want))
        return nil
    }

    /// On to the next chunk's head (a position past the end ends the walk at the next head).
    private mutating func skip(to next: Int64) -> Step? {
        position = next
        stage = .chunkHead
        return nil
    }

    /// A body read from `position` (its first bytes): a format chunk or AIFF's `SSND` head.
    private mutating func body(id: UInt32, size: Int64, _ item: [UInt8]) -> Step? {
        let bodyStart = position
        let next = bodyStart + size + (container == .caf ? 0 : size & 1)
        switch (container, id) {
        case (.wav, Self.fmt):
            switch Self.wavFormat(item) {
            case .success(let found): format = found
            case .failure(let failure): return .failed(failure)
            }
            return skip(to: next)
        case (.aiff, Self.comm):
            switch Self.aiffFormat(item, isAIFC: isAIFC) {
            case .success(let found):
                format = found.format
                commonFrames = found.frames
            case .failure(let failure):
                return .failed(failure)
            }
            if let sound, let format { return finish(format, start: sound.start, end: sound.end) }
            return skip(to: next)
        case (.aiff, Self.ssnd):
            let offset = Int64(Self.big32(item, 0))
            guard offset <= size - 8 else { return Self.fail(.damagedHeader) }
            let start = bodyStart + 8 + offset
            let end = bodyStart + size
            if let format { return finish(format, start: start, end: end) }
            // `SSND` before `COMM` (allowed): kept, and the walk goes on to find `COMM`.
            sound = (start, end)
            return skip(to: next)
        case (.caf, Self.desc):
            switch Self.cafFormat(item) {
            case .success(let found): format = found
            case .failure(let failure): return .failed(failure)
            }
            return skip(to: next)
        case (.aiff, Self.chanUpper), (.caf, Self.chan):
            // Whether it fits the channels is `EngineChannelLayout.resolved(channels:)`'s check.
            chunkLayout = EngineChannelLayout.chunk(item)
            return skip(to: next)
        case (.wav, Self.fact):
            factSamples = Int64(Self.little32(item, 0))
            return skip(to: next)
        case (.caf, Self.kuki):
            cookie = item
            return skip(to: next)
        case (.caf, Self.pakt):
            packetTable = PacketTable(item)
            return skip(to: next)
        default:
            return skip(to: next)
        }
    }

    /// The layout of audio from `start` to `end` (cut to the file), in whole frames (a codec's:
    /// whole packets; AIFC's `COMM` counts packets).
    private func finish(_ found: PCMFormat, start: Int64, end: Int64) -> Step {
        var format = found
        if let chunkLayout { format.channelLayout = chunkLayout }
        if case .codec(let codec) = format.encoding, container == .caf, let cookie {
            format = PCMFormat(
                container: format.container, sampleRate: format.sampleRate, channels: format.channels, bitsPerSample: format.bitsPerSample,
                bytesPerSample: 0, encoding: .codec(codec.with(cookie: cookie)), channelLayout: format.channelLayout
            )
        }
        guard format.isReadable else { return Self.fail(.unsupportedEncoding) }
        guard start <= fileLength else { return Self.fail(.truncated) }
        // A packet is at least a byte and at most `PCMCodec.largestPacket`: no product overflows.
        var packets = (min(end, fileLength) - start) / Int64(format.packetBytes)
        if let commonFrames { packets = min(packets, commonFrames) }
        guard packets > 0 else { return Self.fail(.noAudio) }
        let perPacket = Int64(format.packetFrames)
        var layout = PCMLayout(format: format, audioStart: start, frameCount: packets * perPacket, fileLength: fileLength, packetCount: packets)
        guard format.codec != nil else { return .done(layout) }
        if container == .wav, let factSamples, factSamples > (packets - 1) * perPacket, factSamples <= packets * perPacket {
            layout = PCMLayout(format: format, audioStart: start, frameCount: factSamples, fileLength: fileLength, packetCount: packets)
        }
        if container == .caf, let packetTable { layout = layout.applying(packetTable: packetTable) }
        return .done(layout)
    }

    // MARK: - Format chunks

    /// The GUID of `WAVE_FORMAT_EXTENSIBLE`'s subformat after its first two bytes (the tag).
    private static let subformatTail: [UInt8] = [0x00, 0x00, 0x00, 0x00, 0x10, 0x00, 0x80, 0x00, 0x00, 0xAA, 0x00, 0x38, 0x9B, 0x71]

    /// `fmt ` (16 bytes and more: up to `formatChunkRead` of it).
    private static func wavFormat(_ b: [UInt8]) -> Result<PCMFormat, EngineFailure> {
        var tag = little16(b, 0)
        let channels = Int(little16(b, 2))
        let rate = Int(little32(b, 4))
        let blockAlign = Int(little16(b, 12))
        let containerBits = Int(little16(b, 14))
        var bits = containerBits
        var mask: UInt32?
        var isExtensible = false
        if tag == 0xFFFE {
            guard b.count >= 40, little16(b, 16) >= 22 else { return .failure(.unreadable(.pcm, .damagedHeader)) }
            let valid = Int(little16(b, 18))
            if valid > 0 { bits = valid }
            mask = little32(b, 20)
            guard Array(b[26..<40]) == subformatTail else { return .failure(.unreadable(.pcm, .unsupportedEncoding)) }
            tag = little16(b, 24)
            isExtensible = true
        }
        let layout = mask.map { EngineChannelLayout.wave(mask: $0, channels: channels) } ?? .unknown
        if PCMCodec.isWAVCodec(tag) {
            // The ADPCM and GSM extensions aren't `WAVE_FORMAT_EXTENSIBLE`'s.
            guard !isExtensible || tag == 6 || tag == 7 else { return .failure(.unreadable(.pcm, .unsupportedEncoding)) }
            guard channels > 0, rate > 0, blockAlign > 0 else { return .failure(.unreadable(.pcm, .damagedHeader)) }
            return PCMCodec.wav(tag: tag, fmt: b, channels: channels, blockAlign: blockAlign, bits: containerBits).map { codec in
                PCMFormat(container: .wav, sampleRate: rate, channels: channels, bitsPerSample: containerBits, bytesPerSample: 0,
                          encoding: .codec(codec), channelLayout: layout)
            }
        }
        // Any other tag is a format this reader knows of but doesn't play (MP3 in a WAV, 0x55).
        guard tag == 1 || tag == 3 else { return .failure(.unreadable(.pcm, .unsupportedEncoding)) }
        guard channels > 0, rate > 0, containerBits > 0, blockAlign > 0 else { return .failure(.unreadable(.pcm, .damagedHeader)) }
        // The container of a sample: the block over the channels, which must be the header's bits
        // in whole bytes (a sample left-justified in a larger one is ambiguous).
        let bytes = blockAlign / channels
        guard blockAlign % channels == 0, bytes == (containerBits + 7) / 8 else { return .failure(.unreadable(.pcm, .unsupportedEncoding)) }
        let encoding: PCMFormat.Encoding
        switch tag {
        case 1: encoding = bytes == 1 ? .unsignedInteger : .signedInteger(bigEndian: false)
        case 3: encoding = .float(bigEndian: false)
        default: return .failure(.unreadable(.pcm, .unsupportedEncoding))
        }
        return .success(PCMFormat(
            container: .wav, sampleRate: rate, channels: channels, bitsPerSample: bits, bytesPerSample: bytes, encoding: encoding,
            channelLayout: layout
        ))
    }

    /// `COMM` (18 bytes, 22 with AIFC's compression type).
    private static func aiffFormat(_ b: [UInt8], isAIFC: Bool) -> Result<(format: PCMFormat, frames: Int64), EngineFailure> {
        let channels = Int(Int16(bitPattern: big16(b, 0)))
        // Frames, or for a codec packets (Apple's and `ffmpeg`'s IMA4 writers).
        let frames = Int64(big32(b, 2))
        let bits = Int(Int16(bitPattern: big16(b, 6)))
        guard channels > 0 else { return .failure(.unreadable(.pcm, .damagedHeader)) }
        let rate: Int
        switch extendedRate(Array(b[8..<18])) {
        case .success(let value): rate = value
        case .failure(let failure): return .failure(failure)
        }
        if isAIFC, let codec = PCMCodec.aifc(code(b, 18), channels: channels) {
            let format = PCMFormat(container: .aiff, sampleRate: rate, channels: channels, bitsPerSample: max(0, bits), bytesPerSample: 0, encoding: .codec(codec))
            return .success((format, frames))
        }
        guard bits > 0 else { return .failure(.unreadable(.pcm, .damagedHeader)) }
        var encoding = PCMFormat.Encoding.signedInteger(bigEndian: true)
        var bytes = (bits + 7) / 8
        if isAIFC {
            switch code(b, 18) {
            case Self.none, Self.twos: break
            // The type names the width; fewer bits are left-justified in it.
            case Self.in24: bytes = 3
            case Self.in32: bytes = 4
            case Self.sowt: encoding = .signedInteger(bigEndian: false)
            case Self.fl32, Self.fl32Upper:
                encoding = .float(bigEndian: true)
                bytes = 4
            case Self.fl64, Self.fl64Upper:
                encoding = .float(bigEndian: true)
                bytes = 8
            default: return .failure(.unreadable(.pcm, .unsupportedEncoding))
            }
            // More bits than the type's width (`in24` of 32 bits, `fl32` of 64).
            guard bits <= bytes * 8 else { return .failure(.unreadable(.pcm, .unsupportedEncoding)) }
        }
        let format = PCMFormat(container: .aiff, sampleRate: rate, channels: channels, bitsPerSample: bits, bytesPerSample: bytes, encoding: encoding)
        return .success((format, frames))
    }

    /// The 80-bit extended rate of `COMM`: a whole number of 1 Hz or more, or a failure.
    static func extendedRate(_ b: [UInt8]) -> Result<Int, EngineFailure> {
        guard b.count == 10, b[0] & 0x80 == 0 else { return .failure(.unreadable(.pcm, .damagedHeader)) }
        let exponent = (Int(b[0] & 0x7F) << 8 | Int(b[1])) - 16383
        let mantissa = b[2..<10].reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
        // From 1 Hz to under 2^31 Hz, with the explicit integer bit set.
        guard (0...30).contains(exponent), mantissa >> 63 == 1 else { return .failure(.unreadable(.pcm, .damagedHeader)) }
        let shift = UInt64(63 - exponent)
        let whole = Int(mantissa >> shift)
        guard mantissa & ((1 << shift) - 1) == 0 else { return .failure(.unsupportedSampleRate(whole)) }
        return .success(whole)
    }

    /// `desc` (32 bytes).
    private static func cafFormat(_ b: [UInt8]) -> Result<PCMFormat, EngineFailure> {
        let rateValue = Double(bitPattern: big64(b, 0))
        let formatID = big32(b, 8)
        let flags = big32(b, 12)
        let bytesPerPacket = Int(big32(b, 16))
        let framesPerPacket = Int(big32(b, 20))
        let channels = Int(big32(b, 24))
        let bits = Int(big32(b, 28))
        if PCMCodec.isCAFCodec(formatID) {
            guard rateValue.isFinite, rateValue >= 1, rateValue < 2_147_483_648, channels > 0 else { return .failure(.unreadable(.pcm, .damagedHeader)) }
            guard rateValue.rounded() == rateValue else { return .failure(.unsupportedSampleRate(Int(rateValue))) }
            return PCMCodec.caf(formatID, channels: channels, bytesPerPacket: bytesPerPacket, framesPerPacket: framesPerPacket).map { codec in
                PCMFormat(container: .caf, sampleRate: Int(rateValue), channels: channels, bitsPerSample: bits, bytesPerSample: 0, encoding: .codec(codec))
            }
        }
        guard formatID == kAudioFormatLinearPCM else { return .failure(.unreadable(.pcm, .unsupportedEncoding)) }
        guard rateValue.isFinite, rateValue >= 1, rateValue < 2_147_483_648, channels > 0, bits > 0, framesPerPacket == 1, bytesPerPacket > 0 else {
            return .failure(.unreadable(.pcm, .damagedHeader))
        }
        guard rateValue.rounded() == rateValue else { return .failure(.unsupportedSampleRate(Int(rateValue))) }
        // CAF's own flags (`CAFFile.h`), not the ASBD's: bit 0 float, bit 1 little endian.
        let isFloat = flags & cafIsFloat != 0
        let isLittle = flags & cafIsLittleEndian != 0
        let bytes = bytesPerPacket / channels
        guard bytesPerPacket % channels == 0, bytes == (bits + 7) / 8 else { return .failure(.unreadable(.pcm, .unsupportedEncoding)) }
        let encoding: PCMFormat.Encoding = isFloat ? .float(bigEndian: !isLittle) : .signedInteger(bigEndian: !isLittle)
        return .success(PCMFormat(container: .caf, sampleRate: Int(rateValue), channels: channels, bitsPerSample: bits, bytesPerSample: bytes, encoding: encoding))
    }

    // MARK: - Bytes

    static func code(_ text: String) -> UInt32 { text.utf8.reduce(0) { $0 << 8 | UInt32($1) } }
    private static func code(_ b: [UInt8], _ at: Int) -> UInt32 { big32(b, at) }
    private static func big16(_ b: [UInt8], _ at: Int) -> UInt16 { UInt16(b[at]) << 8 | UInt16(b[at + 1]) }
    private static func big32(_ b: [UInt8], _ at: Int) -> UInt32 { b[at..<at + 4].reduce(0) { $0 << 8 | UInt32($1) } }
    private static func big64(_ b: [UInt8], _ at: Int) -> UInt64 { b[at..<at + 8].reduce(0) { $0 << 8 | UInt64($1) } }
    private static func little16(_ b: [UInt8], _ at: Int) -> UInt16 { UInt16(b[at]) | UInt16(b[at + 1]) << 8 }
    private static func little32(_ b: [UInt8], _ at: Int) -> UInt32 { b[at..<at + 4].reversed().reduce(0) { $0 << 8 | UInt32($1) } }

    /// `kCAFLinearPCMFormatFlagIsFloat` and `kCAFLinearPCMFormatFlagIsLittleEndian` (`CAFFile.h`).
    private static let cafIsFloat: UInt32 = 1 << 0
    private static let cafIsLittleEndian: UInt32 = 1 << 1

    private static let riff = code("RIFF"), wave = code("WAVE"), rf64 = code("RF64"), bw64 = code("BW64"), rifx = code("RIFX")
    private static let form = code("FORM"), aiff = code("AIFF"), aifc = code("AIFC"), caff = code("caff")
    private static let fmt = code("fmt "), data = code("data"), comm = code("COMM"), ssnd = code("SSND"), desc = code("desc")
    private static let chan = code("chan"), chanUpper = code("CHAN"), fact = code("fact"), kuki = code("kuki"), pakt = code("pakt")
    private static let none = code("NONE"), twos = code("twos"), sowt = code("sowt"), in24 = code("in24"), in32 = code("in32")
    private static let fl32 = code("fl32"), fl32Upper = code("FL32"), fl64 = code("fl64"), fl64Upper = code("FL64")
}

/// The PCM reader behind the track-reader seam (`EngineTrackReader`, Phase 35 decision 2): WAV,
/// AIFF/AIFC and CAF (lpcm) read directly, with no decoder. The header walk (`PCMHeaderWalk`)
/// finds the format and the audio's bytes; then every sample is at a computed byte, so a start
/// at any sample is exact and needs no search.
///
/// - **Packets** are up to `packetFrames` (4096) frames from the next sample on, as many whole
///   frames as the bytes handed over hold (fewer at the end, or where those bytes end); `.needs`
///   asks for whole frames, at most one packet's. `EnginePCM.frame` (`EnginePacket`) is the
///   packet's own bytes and samples: its offset in the file, its length, its first sample and
///   its frames; nothing is dropped (`dropped` 0), since a start begins its packet exactly at the
///   asked sample.
/// - **The output** is what `EngineVolume` scales: interleaved signed integers in the device's
///   byte order, 16 bit for 8-bit sources (WAV's unsigned and AIFF's signed shifted up by 8) and
///   16-bit ones, 32 bit with the sample in the high bits for 24- and 32-bit integers, and 32-bit
///   integers for floats (`value * 2^31`, rounded to the nearest, clamped; NaN is 0). Big-endian
///   sources are swapped.
/// - **The total** is the layout's whole frames (`PCMLayout.frameCount`), exact.
/// - **`secondsArrived(in:)`**: the bytes arrived in one piece from the next sample's byte over
///   the bytes per second; `.infinity` once every byte to the audio's end is there (trailing
///   chunks don't count), or at the end.
/// - Bytes handed over for a `.needs` that still hold no whole frame there (a file shorter than
///   it was at the open) fail as `.unreadable(.pcm, .truncated)`: never a skip.
final class PCMTrackReader: EngineTrackReader {
    /// Frames per packet (4096, by choice: as a typical FLAC block, about 93 ms at 44.1 kHz).
    static let packetFrames = 4096
    /// The walk's first read when it asks only for what it needs: a canonical WAV header through
    /// the data chunk's head with `WAVE_FORMAT_EXTENSIBLE` (12 + 8 + 40 + 8 bytes). A CAF or AIFF
    /// header from Apple's writer is a little longer; the walk asks for the rest.
    static let neededFirstRead: Int64 = 68

    let layout: PCMLayout
    let format: EngineTrackFormat
    let outputFormat: AudioStreamBasicDescription
    /// The header's (`PCMFormat.channelLayout`): the samples are in the file's order.
    var channelLayout: EngineChannelLayout { layout.format.channelLayout }
    var codec: EngineCodec { .pcm }

    private var nextSample: Int64 = 0
    private var chunk = Data()
    private var chunkOffset: Int64 = 0
    /// The last `.needs`, and whether bytes were handed over since.
    private var asked: Range<Int64>?
    private var suppliedSinceAsked = false

    init(layout: PCMLayout) throws(EngineFailure) {
        let pcm = layout.format
        guard EngineTime.ticksPerSample(pcm.sampleRate) != nil else { throw EngineFailure.unsupportedSampleRate(pcm.sampleRate) }
        guard pcm.isReadable, pcm.codec == nil else { throw EngineFailure.unreadable(.pcm, .unsupportedEncoding) }
        self.layout = layout
        format = EngineTrackFormat(
            sampleRate: pcm.sampleRate, channels: pcm.channels, bitsPerSample: pcm.bitsPerSample, totalSamples: layout.frameCount,
            largestPacketSamples: Self.packetFrames, audioStart: layout.audioStart, fileLength: layout.fileLength
        )
        let bytesPerFrame = pcm.outputBits / 8 * pcm.channels
        outputFormat = AudioStreamBasicDescription(
            mSampleRate: Double(pcm.sampleRate), mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
            mBytesPerPacket: UInt32(bytesPerFrame), mFramesPerPacket: 1, mBytesPerFrame: UInt32(bytesPerFrame),
            mChannelsPerFrame: UInt32(pcm.channels), mBitsPerChannel: UInt32(pcm.outputBits), mReserved: 0
        )
    }

    private var bytesPerFrame: Int64 { Int64(layout.format.bytesPerFrame) }

    private func byte(of sample: Int64) -> Int64 { layout.audioStart + sample * bytesPerFrame }

    func start(at sample: Int64) {
        nextSample = min(max(0, sample), layout.frameCount)
        asked = nil
    }

    func supply(_ bytes: Data, at offset: Int64) {
        chunk = bytes
        chunkOffset = offset
        suppliedSinceAsked = true
    }

    func next() -> EngineTrackStep {
        let total = layout.frameCount
        guard nextSample < total else { return .end }
        let start = byte(of: nextSample)
        let chunkEnd = chunkOffset + Int64(chunk.count)
        let wanted = min(Int64(Self.packetFrames), total - nextSample)
        var frames: Int64 = 0
        if start >= chunkOffset, start < chunkEnd {
            frames = min(wanted, (chunkEnd - start) / bytesPerFrame)
        }
        guard frames > 0 else {
            let range = start..<start + wanted * bytesPerFrame
            if asked == range, suppliedSinceAsked { return .failed(.unreadable(.pcm, .truncated)) }
            asked = range
            suppliedSinceAsked = false
            return .needs(range)
        }
        let first = chunk.startIndex + Int(start - chunkOffset)
        let length = Int(frames * bytesPerFrame)
        let pcm = chunk[first..<first + length].withUnsafeBytes { raw in
            Self.convert(raw, values: Int(frames) * layout.format.channels, layout.format)
        }
        let packet = EnginePacket(offset: start, length: length, firstSample: nextSample, blockSize: Int(frames))
        let out = EnginePCM(firstSample: nextSample, frameCount: Int(frames), bytes: pcm, frame: packet, dropped: 0)
        nextSample += frames
        return .pcm(out)
    }

    func secondsArrived(in snapshot: EngineByteSnapshot) -> Double {
        guard nextSample < layout.frameCount else { return .infinity }
        let start = byte(of: nextSample)
        guard let range = snapshot.cachedRanges.first(where: { $0.contains(start) }) else { return 0 }
        if range.upperBound >= layout.audioEnd { return .infinity }
        return Double(range.upperBound - start) / bytesPerSecond
    }

    var bytesPerSecond: Double { Double(Int64(layout.format.sampleRate) * bytesPerFrame) }

    // MARK: - Conversion

    /// `values` samples (frames times channels) of `format` as the reader's output.
    static func convert(_ raw: UnsafeRawBufferPointer, values: Int, _ format: PCMFormat) -> Data {
        let width = format.bytesPerSample
        var out = Data(count: values * format.outputBits / 8)
        out.withUnsafeMutableBytes { dest in
            switch (format.encoding, width) {
            case (.unsignedInteger, _):
                for i in 0..<values { dest.storeBytes(of: Int16(Int(raw[i]) - 128) << 8, toByteOffset: i * 2, as: Int16.self) }
            case (.signedInteger, 1):
                for i in 0..<values { dest.storeBytes(of: Int16(Int8(bitPattern: raw[i])) << 8, toByteOffset: i * 2, as: Int16.self) }
            case (.signedInteger(let big), 2):
                for i in 0..<values {
                    let value = raw.loadUnaligned(fromByteOffset: i * 2, as: UInt16.self)
                    dest.storeBytes(of: Int16(bitPattern: big ? UInt16(bigEndian: value) : UInt16(littleEndian: value)), toByteOffset: i * 2, as: Int16.self)
                }
            case (.signedInteger(let big), 3):
                for i in 0..<values {
                    let b0 = UInt32(raw[i * 3]), b1 = UInt32(raw[i * 3 + 1]), b2 = UInt32(raw[i * 3 + 2])
                    let value = big ? b0 << 24 | b1 << 16 | b2 << 8 : b2 << 24 | b1 << 16 | b0 << 8
                    dest.storeBytes(of: Int32(bitPattern: value), toByteOffset: i * 4, as: Int32.self)
                }
            case (.signedInteger(let big), _):
                for i in 0..<values {
                    let value = raw.loadUnaligned(fromByteOffset: i * 4, as: UInt32.self)
                    dest.storeBytes(of: Int32(bitPattern: big ? UInt32(bigEndian: value) : UInt32(littleEndian: value)), toByteOffset: i * 4, as: Int32.self)
                }
            case (.float(let big), 4):
                for i in 0..<values {
                    let bits = raw.loadUnaligned(fromByteOffset: i * 4, as: UInt32.self)
                    let value = Float(bitPattern: big ? UInt32(bigEndian: bits) : UInt32(littleEndian: bits))
                    dest.storeBytes(of: integer(Double(value)), toByteOffset: i * 4, as: Int32.self)
                }
            case (.float(let big), _):
                for i in 0..<values {
                    let bits = raw.loadUnaligned(fromByteOffset: i * 8, as: UInt64.self)
                    let value = Double(bitPattern: big ? UInt64(bigEndian: bits) : UInt64(littleEndian: bits))
                    dest.storeBytes(of: integer(value), toByteOffset: i * 4, as: Int32.self)
                }
            case (.codec, _):
                // Unreachable (the switch has to be exhaustive): the init refuses a codec's layout,
                // which `PCMCodecTrackReader` decodes. Silence, never a trap.
                break
            }
        }
        return out
    }

    /// A float sample (full scale ±1) as a 32-bit integer: times 2^31, rounded to the nearest
    /// (half away from zero), clamped; NaN is 0.
    static func integer(_ value: Double) -> Int32 {
        guard !value.isNaN else { return 0 }
        let scaled = (value * 2_147_483_648).rounded()
        if scaled >= 2_147_483_647 { return .max }
        if scaled <= -2_147_483_648 { return .min }
        return Int32(scaled)
    }

    // MARK: - The header walk (Sendable all through, so the actor calls it without handing anything over)

    /// Walks the header chunks through `source` (`PCMHeaderWalk`), with the FLAC walk's reads
    /// (`FLACTrackReader.walkRead`): `readAhead` 0 for the song the output loads (its fill is on,
    /// the walk waits only for what it needs while the running request reads on, so a streamed
    /// file opens on one request), 64 KiB for a next song opened ahead (one request serves its
    /// header). A jump over a chunk the walk doesn't need (a picture) farther than the reach rule
    /// of `FLACTrackReader.readLayout` is a new request, not a read through it. The first read
    /// teaches the source the file's length: a source that doesn't know it fails as
    /// `.unknownLength`.
    static func readLayout(from source: any EngineByteSource, readAhead: Int = FLACHeaderWalk.defaultReadAhead) async throws -> PCMLayout {
        let readAhead = max(0, readAhead)
        let first = try await FLACTrackReader.walkRead(0..<max(Int64(readAhead), neededFirstRead), from: source, jumping: false)
        guard let length = await source.snapshot.totalLength else { throw EngineFailure.unknownLength }
        var walk = PCMHeaderWalk(fileLength: length, readAhead: readAhead)
        var step = walk.feed(first, at: 0)
        while true {
            switch step {
            case .need(let range):
                let bytes = try await FLACTrackReader.walkRead(range, from: source, jumping: true)
                guard !bytes.isEmpty else { throw EngineFailure.unreadable(.pcm, .truncated) }
                step = walk.feed(bytes, at: range.lowerBound)
            case .done(let layout):
                return layout
            case .failed(let failure):
                throw failure
            }
        }
    }
}

extension PCMLayout: EngineTrackHeader {
    /// The PCM reader, or for a codec the reader that decodes it with Apple's converter.
    func makeReader() throws(EngineFailure) -> any EngineTrackReader {
        if format.codec != nil { return try PCMCodecTrackReader(layout: self) }
        return try PCMTrackReader(layout: self)
    }

    /// The codec's word for the log, when the open found one.
    var openNote: String? {
        guard let codec = format.codec else { return nil }
        return "codec \(codec.word.rawValue), \(packetCount) packets of \(codec.bytesPerPacket) bytes and \(codec.framesPerPacket) samples, total \(frameCount) priming \(priming)"
    }
}
