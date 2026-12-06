import AudioToolbox
import Foundation

/// What the open of an MP4-family file (M4A, M4B, MP4, MOV) or a CAF with AAC or Apple Lossless
/// found (`EngineAudioFileReader`): plain values, from which the output makes the song's reader on
/// its own actor.
struct EngineAudioFileLayout: Equatable, Sendable {
    /// `.mp4` or `.caf`.
    let kind: EngineReaderKind
    /// The decoder's input format (Apple's parser's `FormatList` first: HE-AAC's full rate).
    let formatID: AudioFormatID
    let formatFlags: AudioFormatFlags
    let sampleRate: Int
    let channels: Int
    /// Decoded samples per channel of one packet (AAC-LC 1024, HE-AAC 2048, Apple Lossless 4096).
    let framesPerPacket: Int
    let cookie: [UInt8]
    /// The PCM's bits per sample: 16, or 32 (the sample in the high bits) for Apple Lossless of
    /// more than 16 bits.
    let outputBits: Int
    /// The source's bits per sample, for the log: Apple Lossless's 16, 20, 24 or 32; 0 for AAC
    /// (a lossy format has none) and when the file doesn't say.
    let sourceBits: Int
    /// What a new parser is given first: `ftyp`, `moov` (a MOV's rewritten) and `mdat`'s head; a
    /// CAF's chunks before its audio, its packet table among them wherever the file has it.
    let parserHeader: Data
    let fileType: AudioFileTypeID
    /// The first audio packet's byte: for MP4 Apple's `DataOffset` (its sample table's first
    /// chunk); for CAF where the `data` chunk's audio starts in the file.
    let audioStart: Int64
    /// Where the bytes that may hold audio end: the CAF `data` chunk's end; for MP4 the file's (the
    /// sample table says where each packet is, in whichever `mdat`, and Apple's parser follows it
    /// over any bytes between them).
    let audioEnd: Int64
    let packetCount: Int
    let fileLength: Int64
    /// Decoded samples before the first playable one (the packet table's priming, HE-AAC's
    /// doubled).
    let priming: Int64
    let totalSamples: Int64
    /// Bytes of the file per second of audio from the first packet on, for `secondsArrived`: the
    /// audio's own bytes, or the bytes up to the last packet when that is more (another track's
    /// packets between this one's).
    let bytesPerSecond: Double
    /// Whether `moov` came after `mdat` (a CAF's packet table after its audio): for a stream, a
    /// request for it at the open and another back to the audio.
    let movieAtEnd: Bool
    /// What the open found, for the output's log (numbers and words).
    let note: String?

    var decoderDelay: Int { EngineAudioCodec.decoderDelay(formatID) }
    var preroll: Int { EngineAudioCodec.preroll(formatID) }

    var decoderFormat: AudioStreamBasicDescription {
        AudioStreamBasicDescription(
            mSampleRate: Double(sampleRate), mFormatID: formatID, mFormatFlags: formatFlags, mBytesPerPacket: 0,
            mFramesPerPacket: UInt32(framesPerPacket), mBytesPerFrame: 0, mChannelsPerFrame: UInt32(channels), mBitsPerChannel: 0, mReserved: 0
        )
    }

    /// Whether this reader decodes `format`: AAC (LC, HE, HE v2) and Apple Lossless.
    static func takes(_ format: AudioFormatID) -> Bool {
        [kAudioFormatMPEG4AAC, kAudioFormatMPEG4AAC_HE, kAudioFormatMPEG4AAC_HE_V2, kAudioFormatAppleLossless].contains(format)
    }
}

extension EngineAudioFileLayout: EngineTrackHeader {
    func makeReader() throws(EngineFailure) -> any EngineTrackReader {
        try EngineAudioFileReader(layout: self)
    }

    var openNote: String? { note }
}

/// The reader of MP4-family files and CAF with AAC or Apple Lossless behind the track-reader seam
/// (Phase 35, decision 2, increment 5b): Apple's parser, given the file's header first (the user's
/// answer D: `ftyp`, the `moov` wherever it is, then `mdat`'s head), knows every packet's place
/// from the sample table (or CAF's packet table), and Apple's converter decodes them.
///
/// - **Positions** and the decoder's counts as `EngineDecodeCursor` says; Apple Lossless's decoder
///   cuts the last packet itself.
/// - **Seeks** are `AudioFileStreamSeek` to the packet `preroll` before the target's (exact for
///   MP4 and CAF, measured), its byte given as the parser's next bytes with a discontinuity; the
///   output before the target dropped. Every start is one, the song's first too: the parser was
///   given the header out of the file's order, so it is always told where the next bytes are.
/// - **The total** is the packet table's (priming and valid frames, HE-AAC's doubled; Apple's
///   parser makes it from `iTunSMPB` or the edit list, measured). Without one: for AAC in an MP4
///   file every packet's samples after 2112 of priming (in the base layer's samples; what Apple's
///   file reading assumes), for Apple Lossless (`ffmpeg`'s) the sound track's `stts` in the sample
///   rate, else every packet's samples.
/// - The bytes go to the parser in pieces as they arrive, the bytes between packets too (another
///   track's, which the parser passes over: measured with two interleaved sound tracks); the
///   packets come back in order, counted from the seek's. A failing parser call, a decoder count
///   that doesn't fit, or packets missing at the audio's end are failures.
final class EngineAudioFileReader: EngineTrackReader {
    /// How far a feed asks ahead of the next byte to give the parser (it waits only for these).
    static let feedAsk: Int64 = 8 * 1024
    /// The most bytes given to the parser at once.
    static let feedPiece = 64 * 1024

    let layout: EngineAudioFileLayout
    let outputFormat: AudioStreamBasicDescription
    /// Apple's converter's (`EngineAudioPacketDecoder.outputLayout`), not the file's `chan` box or
    /// chunk: Apple Lossless decodes in its own order whatever a CAF's `chan` says (measured).
    let channelLayout: EngineChannelLayout
    var codec: EngineCodec { EngineCodec(formatID: layout.formatID) }

    private let cursor: EngineDecodeCursor
    private var parser: EngineAudioStreamParser?
    private var chunk = Data()
    private var chunkOffset: Int64 = 0
    /// The next byte to give the parser, and the index of the next packet it gives.
    private var fedTo: Int64 = 0
    private var nextPacket = 0
    /// Where the last packet the parser gave ended in the file: where the next one begins when the
    /// parser doesn't say (a packet that began in an earlier piece; exact unless another track's
    /// bytes lie between the two, and for the log only).
    private var packetEnd: Int64 = 0
    private var isFirstFeed = true
    private var decodable: [(index: Int, data: Data, bytes: Range<Int64>)] = []
    private var flushed = false
    private var drained = false
    private var finished = false
    private var failure: EngineFailure?
    private var asked: Range<Int64>?
    private var suppliedSinceAsked = false

    init(layout: EngineAudioFileLayout) throws(EngineFailure) {
        guard EngineTime.ticksPerSample(layout.sampleRate) != nil else { throw EngineFailure.unsupportedSampleRate(layout.sampleRate) }
        guard layout.packetCount > 0,
              let decoder = EngineAudioPacketDecoder(format: layout.decoderFormat, cookie: layout.cookie, bits: layout.outputBits)
        else { throw EngineFailure.unreadable(layout.kind, .unsupportedEncoding) }
        self.layout = layout
        cursor = EngineDecodeCursor(
            decoder: decoder, samplesPerPacket: layout.framesPerPacket, delay: layout.decoderDelay, priming: layout.priming,
            total: layout.totalSamples, shortLastPacket: layout.formatID == kAudioFormatAppleLossless
        )
        outputFormat = decoder.outputFormat
        channelLayout = decoder.outputLayout
        start(at: 0)
    }

    var format: EngineTrackFormat {
        EngineTrackFormat(
            sampleRate: layout.sampleRate, channels: layout.channels, bitsPerSample: layout.sourceBits, totalSamples: cursor.total,
            largestPacketSamples: layout.framesPerPacket, audioStart: layout.audioStart, fileLength: layout.fileLength
        )
    }

    // MARK: - EngineTrackReader

    func start(at sample: Int64) {
        decodable = []
        drained = false
        finished = false
        failure = nil
        asked = nil
        let playable = min(max(0, sample), EngineOutput.farthestSample)
        var holding = cursor.aim(at: playable)
        if cursor.total > 0, playable >= cursor.total {
            finished = true
            return
        }
        holding = min(holding, layout.packetCount - 1)
        var first = max(0, holding - layout.preroll)
        guard let parser = readyParser(), var place = parser.seek(toPacket: Int64(first)) else {
            failure = .unreadable(layout.kind, .damagedHeader)
            return
        }
        if place.isEstimate {
            // Never for MP4 or CAF (their tables give every packet's byte); if it were, the
            // packets are counted from the first one instead.
            first = 0
            guard let start = parser.seek(toPacket: 0), !start.isEstimate else {
                failure = .unreadable(layout.kind, .damagedHeader)
                return
            }
            place = start
        }
        // A table that puts a packet before the audio's start or past its end is damage.
        guard place.offset >= 0, place.offset < layout.audioEnd - layout.audioStart else {
            failure = .unreadable(layout.kind, .damagedHeader)
            return
        }
        _ = parser.takePackets()
        nextPacket = first
        fedTo = layout.audioStart + place.offset
        packetEnd = fedTo
        isFirstFeed = true
        cursor.reset(at: first)
    }

    func supply(_ bytes: Data, at offset: Int64) {
        chunk = bytes
        chunkOffset = offset
        suppliedSinceAsked = true
    }

    func next() -> EngineTrackStep {
        for _ in 0..<10_000 {
            if !cursor.pending.isEmpty { return .pcm(cursor.pending.removeFirst()) }
            if let failure { return .failed(failure) }
            if finished { return .end }
            if let step = advance() { return step }
        }
        return fail(.damagedAudio)
    }

    var bytesPerSecond: Double { layout.bytesPerSecond }

    func secondsArrived(in snapshot: EngineByteSnapshot) -> Double {
        // Every packet has come out of the parser: no byte is waited for (what follows the last
        // packet in the file, a `moov` or another box, isn't audio).
        if finished || nextPacket >= layout.packetCount || fedTo >= layout.audioEnd { return .infinity }
        guard failure == nil, let range = snapshot.cachedRanges.first(where: { $0.contains(fedTo) }) else { return 0 }
        if range.upperBound >= layout.audioEnd { return .infinity }
        return Double(range.upperBound - fedTo) / layout.bytesPerSecond
    }

    // MARK: - The steps

    /// A parser given the file's header: the one at hand, or a new one when that one ended
    /// (flushed at the audio's end, or closed after a failing call).
    private func readyParser() -> EngineAudioStreamParser? {
        if let parser, !flushed, parser.isReady { return parser }
        flushed = false
        guard let parser = EngineAudioStreamParser(hint: layout.fileType), parser.parse(layout.parserHeader), parser.isReady else {
            self.parser = nil
            return nil
        }
        self.parser = parser
        return parser
    }

    private func advance() -> EngineTrackStep? {
        if let end = cursor.end, cursor.target >= end {
            finished = true
            return nil
        }
        if !decodable.isEmpty {
            let packet = decodable.removeFirst()
            guard cursor.decode(packet.data, index: packet.index, packet: packet.bytes, last: layout.packetCount - 1) else {
                return fail(.damagedAudio)
            }
            return nil
        }
        if nextPacket >= layout.packetCount { return finish() }
        guard let parser else { return fail(.damagedHeader) }
        if fedTo >= layout.audioEnd {
            // The audio's bytes have all gone to the parser and packets are missing: what it
            // holds, then nothing more.
            guard !flushed else { return fail(.truncated) }
            flushed = true
            guard parser.flush() else { return fail(.damagedAudio) }
            collect(from: parser, pieceAt: fedTo)
            return nil
        }
        let chunkEnd = chunkOffset + Int64(chunk.count)
        guard fedTo >= chunkOffset, fedTo < chunkEnd else {
            return needs(fedTo..<min(layout.audioEnd, fedTo + Self.feedAsk))
        }
        let end = min(chunkEnd, layout.audioEnd, fedTo + Int64(Self.feedPiece))
        let first = chunk.startIndex + Int(fedTo - chunkOffset)
        let piece = chunk.subdata(in: first..<first + Int(end - fedTo))
        guard parser.parse(piece, discontinuity: isFirstFeed) else { return fail(.damagedAudio) }
        isFirstFeed = false
        collect(from: parser, pieceAt: fedTo)
        fedTo = end
        return nil
    }

    /// Every packet has been decoded: what the decoder holds, then the end.
    private func finish() -> EngineTrackStep? {
        if !drained {
            drained = true
            guard cursor.drain(afterPackets: layout.packetCount, packet: packetEnd..<packetEnd) else { return fail(.damagedAudio) }
            return nil
        }
        // The packets gave fewer samples than the total said (a table that claims more): the end
        // is where they end (as for MP3, the user's ruling "End where the audio ends").
        if let end = cursor.end, cursor.target < end { cursor.settleTotal(reaching: cursor.reached) }
        finished = true
        return nil
    }

    /// The packets the parser gave for the piece that began at file byte `piece`, each with its
    /// bytes in the file: where the parser says it lay in the piece, else right after the last one.
    private func collect(from parser: EngineAudioStreamParser, pieceAt piece: Int64) {
        for packet in parser.takePlacedPackets() where nextPacket < layout.packetCount {
            let start = packet.place.map { piece + Int64($0) } ?? packetEnd
            packetEnd = start + Int64(packet.data.count)
            decodable.append((nextPacket, packet.data, start..<packetEnd))
            nextPacket += 1
        }
    }

    private func needs(_ range: Range<Int64>) -> EngineTrackStep {
        if asked == range, suppliedSinceAsked { return fail(.truncated) }
        asked = range
        suppliedSinceAsked = false
        return .needs(range)
    }

    private func fail(_ problem: EngineFailure.ReadProblem) -> EngineTrackStep {
        let failure = EngineFailure.unreadable(layout.kind, problem)
        self.failure = failure
        return .failed(failure)
    }
}

// MARK: - The header walks (Sendable all through)

extension EngineAudioFileReader {
    /// The largest packet a file's tables may claim (1 MiB; a packet of Apple Lossless at 8
    /// channels of 32 bits is 131 KiB): Apple's parser keeps a packet's bytes until it is whole.
    static let largestPacket = 1 << 20

    /// The MP4 walk through `source`: the top-level box heads (`EngineMP4Walk`, `mdat` jumped), then
    /// `ftyp`, `moov` and `mdat`'s head; a MOV's `moov` rewritten for Apple's parser. `readAhead` as
    /// the FLAC walk's: 0 for the song the output loads (each read waits only for its bytes), 64 KiB
    /// for one opened ahead.
    ///
    /// The requests of a stream whose fill is on: with `moov` first, the one that starts the song
    /// reads the header and goes on into the audio (the `moov` is read with the head after it,
    /// never jumped over and come back to; a box between it and `mdat` is read through when it
    /// ends within the FLAC walk's 128 KiB, else jumped). With `moov` after `mdat`: that request,
    /// one at `mdat`'s end for the `moov` (the audio between is not waited for), and one back to
    /// the audio where the first one stopped. A `moov` that begins within the FLAC walk's reach of
    /// where the first request has got to (128 KiB from the file's start) is waited for instead:
    /// a small file is read through, as a small picture is.
    static func readMP4Layout(from source: any EngineByteSource, readAhead: Int = FLACHeaderWalk.defaultReadAhead) async throws -> EngineAudioFileLayout {
        var window = EngineWalkWindow(source: source)
        let first = try await window.bytes(0..<max(Int64(max(0, readAhead)), 16), first: true)
        guard let length = await source.snapshot.totalLength else { throw EngineFailure.unknownLength }
        var walk = EngineMP4Walk(fileLength: length)
        var step = walk.feed(first, at: 0)
        var movie: [UInt8]?
        while case .need(let range) = step {
            if movie == nil, let moov = walk.moov, moov.upperBound == range.lowerBound {
                // The head right after `moov`: the `moov` is wanted whole anyway, so one read
                // takes both and the running request reads on through it.
                let both = try await exactly(moov.lowerBound..<range.upperBound, &window)
                let split = Int(moov.upperBound - moov.lowerBound)
                movie = Array(both[..<split])
                step = walk.feed(Data(both[split...]), at: range.lowerBound)
            } else {
                step = walk.feed(try await window.bytes(range), at: range.lowerBound)
            }
        }
        guard case .done(let boxes) = step else {
            if case .failed(let problem) = step { throw EngineFailure.unreadable(.mp4, problem) }
            throw EngineFailure.unreadable(.mp4, .damagedHeader)
        }
        let ftyp = try await exactly(boxes.ftyp, &window)
        let moov: [UInt8]
        if let movie { moov = movie } else { moov = try await exactly(boxes.moov, &window) }
        let mdatHead = try await exactly(boxes.mdat.lowerBound..<boxes.mdat.lowerBound + boxes.mdatHead, &window)
        return try layout(mp4: (ftyp, moov, mdatHead), boxes: boxes, fileLength: length)
    }

    /// The bytes of `range`, all of them.
    private static func exactly(_ range: Range<Int64>, _ window: inout EngineWalkWindow, kind: EngineReaderKind = .mp4) async throws -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity(Int(range.upperBound - range.lowerBound))
        var at = range.lowerBound
        while at < range.upperBound {
            let bytes = try await window.bytes(at..<range.upperBound)
            guard !bytes.isEmpty else { throw EngineFailure.unreadable(kind, .truncated) }
            let take = bytes.prefix(Int(range.upperBound - at))
            out += take
            at += Int64(take.count)
        }
        return out
    }

    /// The parser's header of an MP4 file (a MOV's rewritten) and what Apple's parser says of it.
    static func layout(mp4 parts: (ftyp: [UInt8], moov: [UInt8], mdatHead: [UInt8]), boxes: EngineMP4Walk.Boxes, fileLength: Int64) throws -> EngineAudioFileLayout {
        var ftyp = parts.ftyp
        var moov = parts.moov
        var note = "mp4 moov \(parts.moov.count) bytes \(boxes.moovAtEnd ? "after" : "before") mdat"
        if EngineMP4Movie.isQuickTime(ftyp) {
            guard case .rewritten(let iso) = EngineMP4Movie.isoMovie(fromQuickTime: moov) else {
                throw EngineFailure.unreadable(.mp4, .unsupportedEncoding)
            }
            moov = iso
            ftyp = EngineMP4Movie.isoFileType
            note += ", mov sound description rewritten"
        }
        guard let track = EngineMP4Movie.soundTrack(moov) else { throw EngineFailure.unreadable(.mp4, .noAudio) }
        // Before Apple's parser gets the tables: it walks every sample they claim.
        guard EngineMP4Movie.sampleTablesFit(moov, fileLength: fileLength) else { throw EngineFailure.unreadable(.mp4, .damagedHeader) }
        // Chunks out of the file's order: Apple's parser stops giving packets at the first one
        // that lies before its predecessor, so the file isn't taken.
        guard EngineMP4Movie.soundChunksAscend(moov) else { throw EngineFailure.unreadable(.mp4, .unsupportedEncoding) }
        let header = Data(ftyp + moov + parts.mdatHead)
        return try inspect(
            header, kind: .mp4, fileType: kAudioFileM4AType, audioEnd: fileLength, fileLength: fileLength,
            track: track, movieAtEnd: boxes.moovAtEnd, note: note
        )
    }

    /// The CAF walk through `source`: `desc`, which chooses the reader (one small read): PCM
    /// (`lpcm`) is the PCM reader's, whose own walk and layout follow; a codec of `PCMCodec`'s
    /// (µ-law, A-law, IMA4, the ADPCMs, GSM) is the PCM walk's too, its packet table read from
    /// after the audio when the file has it there (Phase 36, increment 3); Apple Lossless and AAC
    /// go to Apple's parser with every byte before the audio (the chunk heads to `data` walked
    /// first), and with the packet table from after the audio when the file has it there (the
    /// audio is jumped, not read through: for a stream one request for the table and one back, as
    /// for a `moov` after `mdat`).
    static func readCAFLayout(from source: any EngineByteSource, readAhead: Int = FLACHeaderWalk.defaultReadAhead) async throws -> any EngineTrackHeader {
        var window = EngineWalkWindow(source: source)
        let first = try await window.bytes(0..<max(Int64(max(0, readAhead)), 52), first: true)
        guard let length = await source.snapshot.totalLength else { throw EngineFailure.unknownLength }
        var walk = EngineCAFWalk(fileLength: length)
        var step = walk.feed(first, at: 0)
        if walk.format == kAudioFormatLinearPCM {
            return try await PCMTrackReader.readLayout(from: source, readAhead: readAhead)
        }
        let isCodec = walk.format.map(PCMCodec.isCAFCodec) == true
        var codecLayout: PCMLayout?
        if isCodec {
            do {
                codecLayout = try await PCMTrackReader.readLayout(from: source, readAhead: readAhead)
            } catch EngineFailure.unreadable(_, let problem) {
                // The PCM walk's failures name the CAF reader for a codec CAF.
                throw EngineFailure.unreadable(.caf, problem)
            }
        }
        while case .need(let range) = step {
            step = walk.feed(try await window.bytes(range), at: range.lowerBound)
        }
        if let codecLayout {
            // A `pakt` before the audio is the PCM walk's; one after it is read here (its head).
            guard case .done(let chunks) = step, let table = chunks.tableAfterAudio, table.count >= 12 + 24 else { return codecLayout }
            let head = try await exactly(table.lowerBound + 12..<table.lowerBound + 12 + 24, &window, kind: .caf)
            guard let packetTable = PCMHeaderWalk.PacketTable(head) else { return codecLayout }
            return codecLayout.applying(packetTable: packetTable)
        }
        guard case .done(let chunks) = step else {
            if case .failed(let problem) = step { throw EngineFailure.unreadable(.caf, problem) }
            throw EngineFailure.unreadable(.caf, .damagedHeader)
        }
        guard EngineAudioFileLayout.takes(chunks.format) else { throw EngineFailure.unreadable(.caf, .unsupportedEncoding) }
        let before = try await exactly(0..<chunks.dataChunk, &window, kind: .caf)
        let head = try await exactly(chunks.dataChunk..<chunks.audioStart, &window, kind: .caf)
        var table: [UInt8] = []
        if let range = chunks.tableAfterAudio { table = try await exactly(range, &window, kind: .caf) }
        return try layout(caf: (before, table, head), chunks: chunks, fileLength: length)
    }

    /// The parser's header of a CAF file (its packet table before its audio's head, wherever the
    /// file has it) and what Apple's parser says of it.
    static func layout(caf parts: (before: [UInt8], table: [UInt8], head: [UInt8]), chunks: EngineCAFWalk.Chunks, fileLength: Int64) throws -> EngineAudioFileLayout {
        let after = chunks.tableAfterAudio != nil
        // Before Apple's parser gets the packet table: its count has to fit its chunk.
        if let table = chunks.table {
            let chunk = after ? parts.table : Array(parts.before[min(Int(table.lowerBound), parts.before.count)..<min(Int(table.upperBound), parts.before.count)])
            guard EngineCAFWalk.packetTableFits(chunk) else { throw EngineFailure.unreadable(.caf, .damagedHeader) }
        }
        return try inspect(
            Data(parts.before + parts.table + parts.head), kind: .caf, fileType: kAudioFileCAFType, audioStart: chunks.audioStart,
            audioEnd: chunks.audioEnd, fileLength: fileLength, track: nil, movieAtEnd: after,
            note: "caf header \(chunks.audioStart) bytes" + (after ? ", packet table \(parts.table.count) bytes after the audio" : "")
        )
    }

    /// A new parser given `header`: ready, with a format the reader decodes, its packets counted,
    /// its first audio byte within the file (`audioStart`, or Apple's `DataOffset` when nil: an
    /// MP4's, from its sample table; a CAF's `DataOffset` is where the header given ended, which
    /// isn't the file's when the packet table was moved). The total from its packet table (its
    /// priming alone when its valid frames aren't ones the packets can hold: then to the end of
    /// `stts`'s length or of the packets, whichever is first), or from the sound
    /// track's `stts` (`track`) without one, or every packet's samples. Every number the
    /// file gave is checked before it is counted with (a CAF's rate and its packet table come
    /// straight from its bytes).
    static func inspect(
        _ header: Data, kind: EngineReaderKind, fileType: AudioFileTypeID, audioStart: Int64? = nil, audioEnd: Int64, fileLength: Int64,
        track: EngineMP4Movie.SoundTrack?, movieAtEnd: Bool, note: String
    ) throws -> EngineAudioFileLayout {
        let unreadable = { (problem: EngineFailure.ReadProblem) in EngineFailure.unreadable(kind, problem) }
        guard let parser = EngineAudioStreamParser(hint: fileType) else { throw unreadable(.unsupportedEncoding) }
        guard parser.parse(header), parser.isReady else { throw unreadable(.unsupportedEncoding) }
        let audioEnd = min(audioEnd, fileLength)
        guard let dataFormat = parser.dataFormat, let dataOffset = audioStart ?? parser.dataOffset, dataOffset >= 0, dataOffset < audioEnd,
              let packets = parser.packetCount, packets > 0, packets <= 1 << 31, (parser.maximumPacketSize ?? 0) <= largestPacket
        else { throw unreadable(.damagedHeader) }
        let decoding = parser.formatList.first ?? dataFormat
        guard EngineAudioFileLayout.takes(decoding.mFormatID) else { throw unreadable(.unsupportedEncoding) }
        let channels = Int(decoding.mChannelsPerFrame)
        let samplesPerPacket = Int(decoding.mFramesPerPacket)
        let basePerPacket = Int(dataFormat.mFramesPerPacket)
        // 1 to 8 channels, as the other readers (Phase 36, decision 1): the decoder's own layout
        // reaches the renderer (`EngineAudioPacketDecoder.outputLayout`).
        guard let rate = Int(exactly: decoding.mSampleRate), rate > 0, (1...EngineChannelLayout.largestChannelCount).contains(channels),
              (1...8_192).contains(samplesPerPacket), basePerPacket > 0, samplesPerPacket % basePerPacket == 0
        else { throw unreadable(.unsupportedEncoding) }
        // HE-AAC decodes twice the base layer's samples: its packet table counts the base layer's.
        let scale = Int64(samplesPerPacket / basePerPacket)
        let all = packets * Int64(samplesPerPacket)
        var priming: Int64 = 0
        var total = all
        var origin = "the packets"
        if let table = parser.packetTable, table.mPrimingFrames >= 0, Int64(table.mPrimingFrames) * scale < all {
            // A priming that the packets can hold is kept whatever the valid frames say: a count
            // of valid frames that the packets don't hold (or none) ends the song where the
            // packets end (the user's ruling "End where the audio ends"), the encoder's padding
            // played with it, since its place is then unknown.
            priming = Int64(table.mPrimingFrames) * scale
            let room = all - priming
            if table.mNumberValidFrames > 0, table.mNumberValidFrames <= room / scale {
                total = table.mNumberValidFrames * scale
                origin = "the packet table"
            } else if let track, Double(track.timeScale) == dataFormat.mSampleRate, track.duration <= all / scale,
                      track.duration * scale > priming, track.duration * scale - priming < room {
                // The sound track's own length (`stts`, which counts the priming too) when it is
                // shorter than the packets' room: exact for Apple Lossless, whose last packet is
                // short.
                total = track.duration * scale - priming
                origin = "the packet table's priming and stts"
            } else {
                total = room
                origin = "the packet table's priming and the packets"
            }
        } else if kind == .mp4, decoding.mFormatID != kAudioFormatAppleLossless, EngineAudioCodec.assumedAACPriming * scale < all {
            // AAC in an MP4 file with neither `iTunSMPB` nor an edit list (Apple's parser then has
            // no packet table): as Apple's file reading does, 2112 samples of the base layer are
            // taken as priming and every sample after them plays (the user's answer of 2026-11-24,
            // "Follow Apple: skip 2112"). Not for a file whose packets hold no more than 2112
            // samples (two packets of AAC-LC: 2048): it plays what `stts` or its packets give with
            // no priming, where Apple's file reading says it has no valid frame.
            priming = EngineAudioCodec.assumedAACPriming * scale
            total = all - priming
            origin = "the packets, Apple's priming for AAC without gapless information"
        } else if let track, Double(track.timeScale) == dataFormat.mSampleRate, track.duration > 0, track.duration <= all / scale {
            total = track.duration * scale
            origin = "stts"
        }
        let cookie = parser.magicCookie
        let isLossless = decoding.mFormatID == kAudioFormatAppleLossless
        let sourceBits = isLossless ? EngineAudioCodec.appleLosslessSourceBits(flags: decoding.mFormatFlags, cookie: cookie) : nil
        let bits = isLossless ? EngineAudioCodec.appleLosslessOutputBits(sourceBits: sourceBits) : 16
        // The file's bytes from the first packet to the last one's start: the audio's own, or more
        // when another track's bytes lie between its packets. Asked last: a seek that fails closes
        // the parser.
        let bytes = max(1, parser.audioByteCount ?? (audioEnd - dataOffset), parser.seek(toPacket: packets - 1)?.offset ?? 0)
        let bytesPerSecond = max(1, Double(bytes) * Double(rate) / Double(all))
        return EngineAudioFileLayout(
            kind: kind, formatID: decoding.mFormatID, formatFlags: decoding.mFormatFlags, sampleRate: rate, channels: channels,
            framesPerPacket: samplesPerPacket, cookie: cookie, outputBits: bits, sourceBits: sourceBits ?? 0, parserHeader: header, fileType: fileType,
            audioStart: dataOffset, audioEnd: audioEnd, packetCount: Int(packets), fileLength: fileLength, priming: priming,
            totalSamples: total, bytesPerSecond: bytesPerSecond, movieAtEnd: movieAtEnd,
            note: "\(note); total \(total) priming \(priming) from \(origin)"
        )
    }
}
