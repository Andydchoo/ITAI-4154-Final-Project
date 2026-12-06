import AudioToolbox
import Foundation

/// What the open of an MP3 or ADTS AAC file found (`EngineAudioStreamReader.readLayout`): plain
/// values, from which the output makes the song's reader on its own actor.
struct EngineAudioStreamLayout: Equatable, Sendable {
    /// `.mp3` or `.adts`.
    let kind: EngineReaderKind
    /// The decoder's input format, from Apple's parser (`kAudioFileStreamProperty_FormatList`'s
    /// first: for HE-AAC the full rate's `aach`, not the base layer's `aac `).
    let formatID: AudioFormatID
    let formatFlags: AudioFormatFlags
    /// The decoded PCM's rate and channels.
    let sampleRate: Int
    let channels: Int
    /// Decoded samples per channel of one packet (MP3: 1152 or 576; AAC-LC 1024; HE-AAC 2048).
    let framesPerPacket: Int
    let cookie: [UInt8]
    /// The first audio frame (after any ID3v2 tag and MP3's Xing/Info frame).
    let audioStart: Int64
    /// The source's length; nil when it wasn't known at the open (a converted song still arriving:
    /// the reader learns it through `learn(fileLength:)`).
    let fileLength: Int64?
    /// Decoded samples before the first playable one (MP3: the LAME delay or `iTunSMPB`'s
    /// priming; ADTS: 0).
    let priming: Int64
    /// Playable samples; 0 while unknown (no gapless information and not every frame counted).
    let totalSamples: Int64
    /// No gapless information: the total is every frame's samples, known once all are counted.
    let totalFromFrames: Bool
    /// A CBR MP3's (an `Info` tag's) average frame length, from which a frame's byte is computed.
    let averageFrameBytes: Double?
    /// The first audio frame's bit rate (MP3), which every frame of a CBR file has.
    let firstKilobits: Int
    /// The frames counted at the open: those of a download's first `openCount` bytes (all of a
    /// song's), none for a stream.
    let frames: EngineFrameRun
    /// The ends the tags at the file's end gave (`EngineAudioTail`), found at a download's open;
    /// nil for a stream (found by its reader when its frames get there).
    let tagEnds: [Int64]?
    /// The walk found a tag it didn't trust (`EngineAudioTail.rejected`).
    let tagsRejected: Bool
    /// Where the audio ends as the frames counted at the open agree (nil for a stream).
    var audioEnd: Int64? { tagEnds == nil ? nil : frames.audioEnd }
    /// Bytes of audio per second, for `secondsArrived`.
    let bytesPerSecond: Double
    /// A line for the output's log when Apple's own count differs from the file's tag (decision C:
    /// a cross-check only). Numbers and words.
    let note: String?

    var decoderDelay: Int { EngineAudioCodec.decoderDelay(formatID) }
    var preroll: Int { EngineAudioCodec.preroll(formatID) }

    var frameFormat: EngineFrameHeader.Format { kind == .mp3 ? .mp3 : .adts }

    var decoderFormat: AudioStreamBasicDescription {
        AudioStreamBasicDescription(
            mSampleRate: Double(sampleRate), mFormatID: formatID, mFormatFlags: formatFlags, mBytesPerPacket: 0,
            mFramesPerPacket: UInt32(framesPerPacket), mBytesPerFrame: 0, mChannelsPerFrame: UInt32(channels), mBitsPerChannel: 0, mReserved: 0
        )
    }

    static func fileType(_ kind: EngineReaderKind) -> AudioFileTypeID { kind == .mp3 ? kAudioFileMP3Type : kAudioFileAAC_ADTSType }

    /// Whether Apple's parser's format is one this reader decodes as `kind`.
    static func takes(_ formatID: AudioFormatID, as kind: EngineReaderKind) -> Bool {
        switch kind {
        case .mp3: formatID == kAudioFormatMPEGLayer3
        case .adts: formatID == kAudioFormatMPEG4AAC || formatID == kAudioFormatMPEG4AAC_HE || formatID == kAudioFormatMPEG4AAC_HE_V2
        default: false
        }
    }
}

extension EngineAudioStreamLayout: EngineTrackHeader {
    func makeReader() throws(EngineFailure) -> any EngineTrackReader {
        try EngineAudioStreamReader(layout: self)
    }

    var openNote: String? { note }
}

/// The reader of MP3 and ADTS AAC behind the track-reader seam (`EngineTrackReader`, Phase 35
/// decision 2): Apple's parser (`EngineAudioStreamParser`) cuts the bytes into packets and Apple's
/// converter (`EngineAudioPacketDecoder`) decodes them; the reader counts the frames itself
/// (`EngineFrameRun`), so it knows every packet's index and so its samples exactly.
///
/// - **Positions** are the song's playable samples: decoded sample `T` (counted from the first
///   packet's, as Apple's decoder gives them with its own delay removed) is playable sample
///   `T − priming`. Packet `i`'s call ends at `T = (i + 1) × framesPerPacket − decoderDelay`; the
///   first call after a reset gives `framesPerPacket − decoderDelay` (a decoder without a delay may
///   give nothing for the file's first packet, as Apple's decoder does for `afconvert`'s: zeros
///   stand in, as Apple's file reading puts them), every later one `framesPerPacket`, the
///   end-of-stream call the delay. Any other count is damage (`.unreadable(kind, .damagedAudio)`):
///   Apple's decoders never fail on a damaged packet, they give another number of samples.
/// - **The total** (decision C): MP3 frames × samples per frame − delay − padding from the
///   LAME/Xing tag (`MP3GaplessInfo`), else `iTunSMPB`'s from an ID3 `COMM` frame, else every
///   frame's samples (the full length); ADTS every frame's. A total from the frames is known once
///   every frame is counted (at the open for a download of up to `openCount` bytes of audio; else
///   when the reader gets there: `format.totalSamples` is 0 until then). Frames that end cleanly
///   (the file's end, a trailer) before the tag's count end the song there, its total corrected
///   (the user's ruling "End where the audio ends"; the output logs the change); the samples
///   decoded play, the encoder's padding too, since its place is unknown.
/// - **Seeks** start the decoder `preroll` packets before the target's, its output before the
///   target dropped (`dropped`). The packet's byte comes from the frames counted from the audio's
///   start; a CBR MP3's (`Info` tag) from arithmetic when they haven't been counted that far
///   (checked: the header there and the next one after it);
///   otherwise the reader counts on from the last frame counted, asking for those bytes
///   (decision B: a VBR scrub into a part not yet arrived waits for it, then is exact;
///   `secondsArrived` is 0 meanwhile). What is counted is kept: a later seek within it is
///   immediate.
/// - Each frame goes to the parser whole, and the packet it gives back is checked against the
///   frame's size. A failing parser call, a packet of another size, or a frame without a packet at
///   the end is damage.
/// - **A source whose length isn't known at the open** (a converted song, Phase 35 increment 6):
///   the frames are counted as their bytes are handed over, with no end by bytes and no tags
///   looked for (what isn't a header where one has to be is damage); the length comes with the
///   fetch that learns it (`learn(fileLength:)`), the frames end there and the total is settled.
///   Whether the bytes ended on a frame's edge is the source's to check (it fails a cut transfer);
///   the reader ends before a cut frame, as for a download.
final class EngineAudioStreamReader: EngineTrackReader {
    /// How far a count of frames asks ahead of the last one counted: a few frames' headers, so
    /// that a count waits only for the bytes it needs (`EngineTrack.fetch` hands over what has
    /// arrived beyond them too, up to 512 KiB). More would make a start wait for bytes it doesn't
    /// need yet (the 64 KiB floor of increment 3 again).
    static let countAsk: Int64 = 8 * 1024

    let layout: EngineAudioStreamLayout
    let outputFormat: AudioStreamBasicDescription
    /// Apple's converter's (`EngineAudioPacketDecoder.outputLayout`): ADTS AAC of more than two
    /// channels in the codec's order (C L R Ls Rs LFE for channel configuration 6).
    let channelLayout: EngineChannelLayout
    var codec: EngineCodec { EngineCodec(formatID: layout.formatID) }

    private let cursor: EngineDecodeCursor
    private var parser: EngineAudioStreamParser?
    /// The frames counted from the audio's start, and a CBR file's run from a computed frame.
    private var main: EngineFrameRun
    private var anchor: EngineFrameRun?
    /// The ends the file's tags gave, once found, and the walk that finds them.
    private var tagEnds: [Int64]?
    private var tagsRejected = false
    private var tail: EngineAudioTail?
    /// Whether a run's ignored tags have been said (`takeNote`).
    private var saidIgnoredTags = false

    private var chunk = Data()
    private var chunkOffset: Int64 = 0

    /// The next frame to hand to the parser, and the first one after the last reset.
    private var nextFeed = 0
    private var resetFrame = 0
    /// A CBR frame whose byte is to be computed before the feed begins.
    private var locating: Int?
    private var isFirstFeed = true
    /// Frames given to the parser whose packets haven't come back: index, packet size, bytes.
    private var fed: [(index: Int, size: Int, bytes: Range<Int64>)] = []
    private var decodable: [(index: Int, data: Data, bytes: Range<Int64>)] = []
    private var flushed = false
    private var drained = false
    private var finished = false
    private var failure: EngineFailure?
    private var asked: Range<Int64>?
    private var suppliedSinceAsked = false
    /// The source's length: the open's, or learnt later (`learn(fileLength:)`).
    private var fileLength: Int64?

    init(layout: EngineAudioStreamLayout) throws(EngineFailure) {
        guard EngineTime.ticksPerSample(layout.sampleRate) != nil else { throw EngineFailure.unsupportedSampleRate(layout.sampleRate) }
        guard let decoder = EngineAudioPacketDecoder(format: layout.decoderFormat, cookie: layout.cookie) else {
            throw EngineFailure.unreadable(layout.kind, .unsupportedEncoding)
        }
        self.layout = layout
        fileLength = layout.fileLength
        cursor = EngineDecodeCursor(
            decoder: decoder, samplesPerPacket: layout.framesPerPacket, delay: layout.decoderDelay, priming: layout.priming, total: layout.totalSamples
        )
        outputFormat = decoder.outputFormat
        channelLayout = decoder.outputLayout
        main = layout.frames
        tagEnds = layout.tagEnds
        tagsRejected = layout.tagsRejected
        saidIgnoredTags = layout.frames.ignoredTags
        start(at: 0)
    }

    var format: EngineTrackFormat {
        EngineTrackFormat(
            sampleRate: layout.sampleRate, channels: layout.channels, bitsPerSample: 0, totalSamples: cursor.total,
            largestPacketSamples: layout.framesPerPacket, audioStart: layout.audioStart, fileLength: fileLength
        )
    }

    /// The source's bytes end at `length` (a converted song's transfer has ended): the frame runs
    /// end there, and a run that has counted every frame settles the total.
    func learn(fileLength length: Int64) {
        guard fileLength == nil else { return }
        fileLength = length
        main.setFileLength(length)
        anchor?.setFileLength(length)
        settleKnownEnd()
    }

    private var samplesPerPacket: Int64 { cursor.samplesPerPacket }

    // MARK: - EngineTrackReader

    func start(at sample: Int64) {
        fed = []
        decodable = []
        flushed = false
        drained = false
        finished = false
        failure = nil
        locating = nil
        asked = nil
        isFirstFeed = true
        let playable = min(max(0, sample), EngineOutput.farthestSample)
        var holding = cursor.aim(at: playable)
        if cursor.total > 0, playable >= cursor.total {
            finished = true
            return
        }
        // A sample before the known end whose call would be past the last frame lies in the
        // decoder's held-back samples: the end-of-stream call after the last frame gives them.
        if let last = knownEndIndex, holding >= last { holding = max(0, last - 1) }
        let first = max(0, holding - layout.preroll)
        restartDecoding(from: first)
        if let anchor, anchor.bounds(of: first) == nil { self.anchor = nil }
        if main.bounds(of: first) == nil, anchor == nil, first > main.endIndex, layout.averageFrameBytes != nil {
            locating = first
        }
    }

    /// The decoder and a new parser from frame `first` on.
    private func restartDecoding(from first: Int) {
        fed = []
        decodable = []
        isFirstFeed = true
        nextFeed = first
        resetFrame = first
        cursor.reset(at: first)
        parser = EngineAudioStreamParser(hint: EngineAudioStreamLayout.fileType(layout.kind))
        if parser == nil { failure = .unreadable(layout.kind, .unsupportedEncoding) }
    }

    func supply(_ bytes: Data, at offset: Int64) {
        chunk = bytes
        chunkOffset = offset
        suppliedSinceAsked = true
        main.extend(bytes, at: offset)
        anchor?.extend(bytes, at: offset)
        settleKnownEnd()
    }

    /// A run that has found its end settles the total at once (the output's near-end look and the
    /// player's duration read it), not only when the song's last sample is given.
    private func settleKnownEnd() {
        if main.isEnded { settleTotal(reachingFrame: main.endIndex) }
        if let anchor, anchor.isEnded { settleTotal(reachingFrame: anchor.endIndex) }
    }

    /// The tags at the file's end, for a run that found no header where one had to be: a few small
    /// reads at the end (`EngineAudioTail`). Nil when the end is known (the runs go on).
    private func findTags() -> EngineTrackStep? {
        // (Only a run that knew its length at the open waits for the tags.)
        var walk = tail ?? EngineAudioTail(fileLength: fileLength ?? layout.audioStart, floor: layout.audioStart)
        defer { tail = walk }
        while true {
            switch walk.step {
            case .need(let range):
                let chunkEnd = chunkOffset + Int64(chunk.count)
                guard range.lowerBound >= chunkOffset, range.upperBound <= chunkEnd else { return needs(range) }
                _ = walk.feed(chunk, at: chunkOffset)
            case .done(let ends):
                tagEnds = ends
                tagsRejected = walk.rejected
                main.setAudioEnds(ends, rejected: walk.rejected)
                anchor?.setAudioEnds(ends, rejected: walk.rejected)
                settleKnownEnd()
                return nil
            }
        }
    }

    /// A line for the output's log, once: an end the file's tags gave that its frames disagreed with.
    func takeNote() -> String? {
        guard !saidIgnoredTags, main.ignoredTags || anchor?.ignoredTags == true else { return nil }
        saidIgnoredTags = true
        return "tags at the end disagree with the frames: ignored"
    }

    func next() -> EngineTrackStep {
        // Each turn decodes a packet, feeds a frame or finds a place; a bound keeps a bug from
        // turning into a hang.
        for _ in 0..<10_000 {
            if !cursor.pending.isEmpty { return .pcm(cursor.pending.removeFirst()) }
            if let failure { return .failed(failure) }
            if finished { return .end }
            if let step = advance() { return step }
        }
        return fail(.damagedAudio)
    }

    func secondsArrived(in snapshot: EngineByteSnapshot) -> Double {
        if finished { return .infinity }
        guard failure == nil, locating == nil else { return 0 }
        if audioEnds(at: nextFeed) { return .infinity }
        // The next frame's byte: counted, or the next one to count (the frames right after the
        // counted ones); a frame further on is a seek that counts its way there.
        let byte: Int64
        if let bounds = frameBounds(nextFeed) {
            byte = bounds.lowerBound
        } else if nextFeed == run(for: nextFeed).endIndex {
            byte = run(for: nextFeed).next
        } else {
            return 0
        }
        guard let range = snapshot.cachedRanges.first(where: { $0.contains(byte) }) else { return 0 }
        if let fileLength, range.upperBound >= fileLength { return .infinity }
        return Double(range.upperBound - byte) / bytesPerSecond
    }

    /// How many frames have to be counted before their average is taken for `bytesPerSecond`.
    static let averageAfterFrames = 8

    /// Bytes of audio per second, for `secondsArrived`. With a total at the open it is the open's
    /// (the audio's bytes over the total). Without one (a stream whose total is every frame's
    /// samples: a converted song, a streamed `aac` original, an MP3 without a tag) the open's
    /// figure is the first frame's alone, which for a song that starts with silence is a
    /// twentieth of the stream's (measured: a first frame of 28 bytes in a stream of 25,154 bytes
    /// a second), so that far more seconds would seem to have arrived than have. The average of
    /// the frames counted so far is taken as soon as there are a few, and the larger of the two
    /// (the fewer seconds) holds. While only a silent start has been counted the average is still
    /// the silence's, and the seconds are overstated until the count has moved into the music
    /// (the frames are counted as the feed reads them, at most two seconds ahead of the clock).
    var bytesPerSecond: Double {
        guard layout.totalSamples == 0, main.firstIndex == 0, main.endIndex >= Self.averageAfterFrames else { return layout.bytesPerSecond }
        let samples = Double(main.endIndex) * Double(layout.framesPerPacket)
        let average = Double(main.next - layout.audioStart) * Double(layout.sampleRate) / samples
        return max(layout.bytesPerSecond, average)
    }

    // MARK: - The steps

    private func advance() -> EngineTrackStep? {
        if let end = cursor.end, cursor.target >= end {
            finished = true
            return nil
        }
        if let frame = locating { return locate(frame) }
        if !decodable.isEmpty {
            decodeNext()
            return nil
        }
        if audioEnds(at: nextFeed) {
            // Apple's ADTS parser gives a packet only once it has seen the next frame's header, and
            // its flush doesn't give it either: a start whose only frame is the last one (a stream
            // whose end was found by the seek's count) starts again two frames earlier.
            if !flushed, nextFeed - resetFrame == 1, resetFrame > 0 {
                restartDecoding(from: max(0, resetFrame - 2))
                return nil
            }
            return finish()
        }
        guard let bounds = frameBounds(nextFeed) else {
            let run = run(for: nextFeed)
            if run.isDamaged { return fail(.damagedAudio) }
            if run.awaitsTail { return findTags() }
            if run.isEnded {
                // A target past the last frame (`audioEnds` says so for the frame right after it).
                settleTotal(reachingFrame: run.endIndex)
                finished = true
                return nil
            }
            return needs(run.neededBytes(ask: Self.countAsk))
        }
        let chunkEnd = chunkOffset + Int64(chunk.count)
        guard bounds.lowerBound >= chunkOffset, bounds.upperBound <= chunkEnd else { return needs(bounds) }
        let first = chunk.startIndex + Int(bounds.lowerBound - chunkOffset)
        let bytes = chunk[first..<first + Int(bounds.upperBound - bounds.lowerBound)]
        let header = bytes.withUnsafeBytes { EngineFrameHeader.parse(layout.frameFormat, $0, at: 0) }
        guard let header, let parser else { return fail(.damagedAudio) }
        guard parser.parse(Data(bytes), discontinuity: isFirstFeed) else { return fail(.damagedAudio) }
        isFirstFeed = false
        fed.append((nextFeed, bytes.count - header.packetSkip, bounds))
        nextFeed += 1
        collect()
        return nil
    }

    /// Every frame has gone to the parser: what it holds, then what the decoder holds, then the end.
    private func finish() -> EngineTrackStep? {
        if !flushed {
            flushed = true
            guard parser?.flush() == true else { return fail(.damagedAudio) }
            collect()
            return nil
        }
        guard fed.isEmpty else { return fail(.damagedAudio) }
        let lastFrame = knownEndIndex ?? nextFeed
        if !drained {
            drained = true
            // Nothing to drain when the start was past the last frame (nothing was fed).
            if nextFeed == lastFrame, nextFeed > 0 {
                let end = fileLength ?? main.next
                let bytes = frameBounds(nextFeed - 1) ?? end..<end
                // The end isn't cut before the total is settled: what the frames really give.
                settleTotal(reachingFrame: lastFrame)
                guard cursor.drain(afterPackets: nextFeed, packet: bytes) else { return fail(.damagedAudio) }
                return nil
            }
        }
        settleTotal(reachingFrame: lastFrame)
        // A bug guard: the output ends before the settled end.
        if let end = cursor.end, cursor.target < end, nextFeed == lastFrame { return fail(.truncated) }
        finished = true
        return nil
    }

    /// The audio ends with frame `count − 1`: decoded samples up to `count × framesPerPacket`. A
    /// total the file's tag gave that is more than that (the frames end before the tag's count,
    /// the user's ruling "End where the audio ends") is cut to it, and an unknown one becomes it.
    private func settleTotal(reachingFrame count: Int) {
        cursor.settleTotal(reaching: Int64(count) * samplesPerPacket)
    }

    /// One past the last frame, when it is known: where the counted frames ended, else the tag's count.
    private var knownEndIndex: Int? {
        if main.isEnded { return main.endIndex }
        if let anchor, anchor.isEnded { return anchor.endIndex }
        return main.limit
    }

    private func collect() {
        guard let parser else { return }
        for packet in parser.takePackets() {
            guard let front = fed.first, packet.count == front.size else {
                failure = .unreadable(layout.kind, .damagedAudio)
                return
            }
            fed.removeFirst()
            decodable.append((front.index, packet, front.bytes))
        }
    }

    private func decodeNext() {
        let packet = decodable.removeFirst()
        if !cursor.decode(packet.data, index: packet.index, packet: packet.bytes, last: nil) {
            failure = .unreadable(layout.kind, .damagedAudio)
        }
    }

    /// A CBR MP3's frame `index` by arithmetic: its byte within 4 of `index × average` (the frames
    /// of 417 or 418 bytes stay within one byte of it, measured), its header one of the stream's at
    /// the file's bit rate, and the next header right after it (or the file's end). Not found, or
    /// the estimate past the file's end: the frames are counted instead.
    private func locate(_ index: Int) -> EngineTrackStep? {
        // (The arithmetic needs the file's end: without it the frames are counted.)
        guard let average = layout.averageFrameBytes, let fileLength else {
            locating = nil
            return nil
        }
        let estimate = layout.audioStart + Int64((Double(index) * average).rounded(.down))
        let window = max(layout.audioStart, estimate - 4)..<min(fileLength, estimate + 4 + Int64(average.rounded(.up)) + 8)
        let chunkEnd = chunkOffset + Int64(chunk.count)
        guard window.lowerBound < window.upperBound else {
            locating = nil
            return nil
        }
        guard chunkOffset <= window.lowerBound, chunkEnd >= window.upperBound else { return needs(window) }
        locating = nil
        let low = max(window.lowerBound, estimate - 4)
        let high = min(estimate + 4, window.upperBound - 4)
        guard low <= high else { return nil }
        let found: Int64? = chunk.withUnsafeBytes { raw -> Int64? in
            let candidates = (low...high).sorted { abs($0 - estimate) < abs($1 - estimate) }
            for byte in candidates {
                let at = Int(byte - chunkOffset)
                guard let fields = EngineFrameHeader.parse(.mp3, raw, at: at), fields.stream == main.stream, fields.kilobits == layout.firstKilobits
                else { continue }
                let following = at + fields.length
                if byte + Int64(fields.length) < fileLength {
                    guard let next = EngineFrameHeader.parse(.mp3, raw, at: following), next.stream == main.stream else { continue }
                }
                return byte
            }
            return nil
        }
        if let found {
            var run = EngineFrameRun(format: .mp3, stream: main.stream, firstIndex: index, offset: found, fileLength: fileLength,
                                     tagEnds: tagEnds, tagsRejected: tagsRejected, limit: main.limit)
            run.extend(chunk, at: chunkOffset)
            anchor = run
        }
        return nil
    }

    // MARK: - Frames

    private func frameBounds(_ index: Int) -> Range<Int64>? {
        main.bounds(of: index) ?? anchor?.bounds(of: index)
    }

    /// The run that counts on towards frame `index`.
    private func run(for index: Int) -> EngineFrameRun {
        if let anchor, index >= anchor.firstIndex { return anchor }
        return main
    }

    /// Whether frame `index` is past the last one: where the counted frames ended (before the
    /// tag's count too), else at the tag's count.
    private func audioEnds(at index: Int) -> Bool {
        let run = run(for: index)
        if run.isEnded { return index >= run.endIndex }
        if let limit = main.limit { return index >= limit }
        return false
    }

    private func needs(_ range: Range<Int64>) -> EngineTrackStep {
        // Bytes that were handed over for this very range and still don't do: the file is shorter
        // than it said.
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

// MARK: - The header walk (Sendable all through, so the actor calls it without handing anything over)

/// The bytes a header walk has read last, so that several small reads in them don't go to the
/// source (the Apple-parser readers' walks); its reads are the FLAC walk's (`FLACTrackReader.walkRead`).
struct EngineWalkWindow {
    let source: any EngineByteSource
    var data = Data()
    var offset: Int64 = 0

    init(source: any EngineByteSource) {
        self.source = source
    }

    /// The bytes of `range` (more when they are at hand; fewer only at the file's end).
    mutating func bytes(_ range: Range<Int64>, first: Bool = false) async throws -> Data {
        let end = offset + Int64(data.count)
        if range.lowerBound >= offset, range.upperBound <= end {
            let from = data.startIndex + Int(range.lowerBound - offset)
            return data[from..<data.startIndex + data.count]
        }
        let read = try await FLACTrackReader.walkRead(range, from: source, jumping: !first)
        data = read
        offset = range.lowerBound
        return read
    }
}

extension EngineAudioStreamReader {

    /// How much of a download's audio its open counts the frames of: 32 MiB of local reads (a
    /// song of up to half an hour at 128 kbit/s; milliseconds); an audiobook beyond it is counted as
    /// it plays.
    static let openCount: Int64 = 32 << 20

    /// Whether an `iTunSMPB` comment's numbers can be a song's: a priming and a padding of at
    /// most 65,536 samples, at least one sample and at most 2^40, and, when the Xing frame counts
    /// the frames, no more than they hold. Any other is ignored (the full length plays).
    static func isPlausible(_ smpb: (priming: Int, padding: Int, samples: Int), frames: Int?, samplesPerFrame: Int) -> Bool {
        guard (0...(1 << 16)).contains(smpb.priming), (0...(1 << 16)).contains(smpb.padding), (1...(1 << 40)).contains(smpb.samples) else { return false }
        if let frames { return smpb.priming + smpb.samples <= frames * samplesPerFrame }
        return true
    }

    /// The walk's reads of the audio's first bytes, at least (the first frame and the next ones
    /// Apple's parser needs to be ready: ADTS wants two frames).
    static let neededAudioRead: Int64 = 4_096
    /// How far into the audio Apple's parser may have to look before it is ready.
    static let readyLimit: Int64 = 64 * 1024

    /// Walks the header through `source`: ID3v2 tags skipped by their sizes (only `COMM` frames
    /// read, for `iTunSMPB`), Apple's parser fed the audio's first bytes until it is ready (its
    /// format, cookie and packet table), the first frame checked by its header, MP3's tags read
    /// (`MP3GaplessInfo`). A source that has every byte (a download) has the frames of its first
    /// `openCount` bytes counted too (all of a song's: its total and every seek known at once; a
    /// total the frames don't reach corrected, in the note). `readAhead` as the FLAC walk's
    /// (`FLACTrackReader.readLayout`): 0 for the song the output loads, 64 KiB for one opened ahead.
    ///
    /// A source that doesn't know its length yet (a converted song) is walked too: the length is
    /// asked again after every read (a read that the source's end cut short has just taught it:
    /// a quiet song of a second or two is smaller than one of the walk's reads), and a layout
    /// without one (`fileLength` nil) has no tags and no frames counted.
    static func readLayout(from source: any EngineByteSource, kind: EngineReaderKind, readAhead: Int = FLACHeaderWalk.defaultReadAhead) async throws -> EngineAudioStreamLayout {
        let unreadable = { (problem: EngineFailure.ReadProblem) in EngineFailure.unreadable(kind, problem) }
        var window = EngineWalkWindow(source: source)
        let first = try await window.bytes(0..<max(Int64(max(0, readAhead)), 10), first: true)
        // The length as the source knows it now; `.max` stands in while it doesn't. Only a source
        // that checks its own end is read without one (a converted song): any other may take a
        // body's early end for its length, and the song would end there as if it were whole.
        var known = await source.snapshot.totalLength
        guard known != nil || source.isProgressive else { throw EngineFailure.unknownLength }
        var length: Int64 { known ?? .max }
        guard !first.isEmpty else { throw unreadable(.notThisFormat) }

        // ID3v2 tags: skipped by their sizes, their comments read.
        var position: Int64 = 0
        var iTunes: (priming: Int, padding: Int, samples: Int)?
        for _ in 0..<8 {
            guard position + 10 <= length else { break }
            let head = Data(try await window.bytes(position..<position + 10))
            if known == nil { known = await source.snapshot.totalLength }
            guard let tagLength = EngineID3.tagLength(head) else { break }
            if iTunes == nil, EngineID3.isWalkable(head) {
                iTunes = try await iTunSMPB(in: position..<min(length, position + tagLength), version: head[head.startIndex + 3], window: &window)
            }
            position = min(length, position + tagLength)
        }
        let audioSearch = position
        guard audioSearch < length else { throw unreadable(.noAudio) }

        // Apple's parser until it is ready.
        guard let parser = EngineAudioStreamParser(hint: EngineAudioStreamLayout.fileType(kind)) else { throw unreadable(.unsupportedEncoding) }
        var fed = audioSearch
        var head = Data()
        while !parser.isReady || head.count < Int(neededAudioRead) && fed < length {
            guard fed < length, fed - audioSearch < readyLimit else { throw unreadable(.notThisFormat) }
            let bytes = try await window.bytes(fed..<min(length, fed + max(Int64(readAhead), neededAudioRead)))
            if known == nil { known = await source.snapshot.totalLength }
            guard !bytes.isEmpty else { throw unreadable(.truncated) }
            if head.count < Int(neededAudioRead) { head.append(bytes.prefix(Int(neededAudioRead) - head.count)) }
            guard parser.parse(Data(bytes)) else { throw unreadable(.notThisFormat) }
            fed += Int64(bytes.count)
        }
        guard let dataOffset = parser.dataOffset, let dataFormat = parser.dataFormat, dataOffset >= 0, dataOffset < length - audioSearch
        else { throw unreadable(.damagedHeader) }
        let decoding = parser.formatList.first ?? dataFormat
        guard EngineAudioStreamLayout.takes(decoding.mFormatID, as: kind) else { throw unreadable(.unsupportedEncoding) }
        let rate = Int(decoding.mSampleRate)
        guard Double(rate) == decoding.mSampleRate, rate > 0 else { throw EngineFailure.unsupportedSampleRate(rate) }
        let channels = Int(decoding.mChannelsPerFrame)
        let samplesPerPacket = Int(decoding.mFramesPerPacket)
        guard (1...8).contains(channels), samplesPerPacket > 0 else { throw unreadable(.unsupportedEncoding) }

        // The first audio frame, by its own header.
        let audioStart = audioSearch + dataOffset
        let frameFormat: EngineFrameHeader.Format = kind == .mp3 ? .mp3 : .adts
        let firstHeader = try await window.bytes(audioStart..<min(length, audioStart + 8))
        if known == nil { known = await source.snapshot.totalLength }
        guard let firstFrame = firstHeader.withUnsafeBytes({ EngineFrameHeader.parse(frameFormat, $0, at: 0) }) else { throw unreadable(.damagedHeader) }
        // Decoded samples per frame of the header: HE-AAC decodes twice the header's.
        guard samplesPerPacket % firstFrame.samplesPerFrame == 0 else { throw unreadable(.unsupportedEncoding) }

        var priming: Int64 = 0
        var total: Int64 = 0
        var totalFromFrames = true
        var limit: Int?
        var averageFrameBytes: Double?
        var note: String?
        if kind == .mp3 {
            let info = MP3GaplessInfo.read(head)
            // A frame count of 0 is none.
            let tagFrames = info?.frames.flatMap { $0 > 0 ? $0 : nil }
            if let info, info.tag == .xing || info.tag == .info, let frames = info.frames, let delay = info.delay, let padding = info.padding,
               frames > 0, frames * samplesPerPacket - delay - padding > 0 {
                priming = Int64(delay)
                total = Int64(frames * samplesPerPacket - delay - padding)
                totalFromFrames = false
                limit = frames
            } else if let iTunes, Self.isPlausible(iTunes, frames: tagFrames, samplesPerFrame: samplesPerPacket) {
                priming = Int64(iTunes.priming)
                total = Int64(iTunes.samples)
                totalFromFrames = false
                limit = tagFrames
            } else {
                limit = tagFrames
                total = limit.map { Int64($0 * samplesPerPacket) } ?? 0
            }
            if info?.tag == .info {
                averageFrameBytes = Double(firstFrame.samplesPerFrame == 1_152 ? 144_000 : 72_000) * Double(firstFrame.kilobits) / Double(firstFrame.sampleRate)
            }
            if !totalFromFrames, let table = parser.packetTable, table.mNumberValidFrames != total || Int64(table.mPrimingFrames) != priming {
                note = "mp3 total \(total) priming \(priming) from the file's tag; Apple's packet table \(table.mNumberValidFrames) priming \(table.mPrimingFrames)"
            }
        }

        // (A source that has every byte knows its length: asked again, a transfer may have ended
        // during the walk.)
        let arrived = await source.snapshot
        if known == nil { known = arrived.totalLength }
        let isDownload = arrived.isComplete && known != nil
        var tagEnds: [Int64]?
        var tagsRejected = false
        if isDownload {
            // A download: the tags at its end found now (a few small local reads).
            var tail = EngineAudioTail(fileLength: length, floor: audioStart)
            while case .need(let range) = tail.step {
                let bytes = try await source.read(range, reachAhead: nil)
                guard !bytes.isEmpty else { break }
                _ = tail.feed(bytes, at: range.lowerBound)
            }
            if case .done(let ends) = tail.step {
                tagEnds = ends
                tagsRejected = tail.rejected
            }
        }
        var frames = EngineFrameRun(format: frameFormat, stream: firstFrame.stream, firstIndex: 0, offset: audioStart,
                                    fileLength: known, tagEnds: tagEnds, tagsRejected: tagsRejected, limit: limit)
        if isDownload {
            // The frames of its first `openCount` bytes counted now, by local reads of 512 KiB
            // (a song's all of them, so its total and every seek are known at once). The rest are
            // counted as it plays, or by a seek over local bytes: an audiobook of hundreds of MB
            // isn't read before its first sound.
            var counted: Int64 = 0
            while frames.state == .open, counted < openCount {
                let need = frames.neededBytes(ask: EngineTrack.chunkLimit)
                let range = need.lowerBound..<min(length, max(need.upperBound, need.lowerBound + EngineTrack.chunkLimit))
                guard !range.isEmpty else { break }
                let bytes = try await source.read(range, reachAhead: nil)
                guard !bytes.isEmpty else { break }
                let before = (frames.next, frames.awaitsPadding)
                frames.extend(bytes, at: range.lowerBound)
                guard frames.state != .open || (frames.next, frames.awaitsPadding) != before else { break }
                counted += Int64(bytes.count)
            }
            if frames.isEnded {
                let reached = Int64(frames.endIndex) * Int64(samplesPerPacket) - priming
                if totalFromFrames {
                    total = Int64(frames.endIndex) * Int64(samplesPerPacket)
                } else if reached < total {
                    let count = limit.map { " before the tag's \($0)" } ?? ""
                    let line = "mp3 frames end at frame \(frames.endIndex)\(count): total \(max(0, reached)) instead of \(total)"
                    note = note.map { "\($0); \(line)" } ?? line
                    total = max(0, reached)
                }
            }
            if frames.ignoredTags {
                let line = "tags at the end disagree with the frames: ignored"
                note = note.map { "\($0); \(line)" } ?? line
            }
        }

        let bytesPerSecond: Double = if total > 0, let known, known > audioStart {
            Double(known - audioStart) * Double(rate) / Double(total + priming)
        } else if kind == .mp3 {
            Double(firstFrame.kilobits) * 125
        } else {
            Double(firstFrame.length) * Double(rate) / Double(samplesPerPacket)
        }

        return EngineAudioStreamLayout(
            kind: kind, formatID: decoding.mFormatID, formatFlags: decoding.mFormatFlags, sampleRate: rate, channels: channels,
            framesPerPacket: samplesPerPacket, cookie: parser.magicCookie, audioStart: audioStart, fileLength: known, priming: priming,
            totalSamples: total, totalFromFrames: totalFromFrames, averageFrameBytes: averageFrameBytes, firstKilobits: firstFrame.kilobits,
            frames: frames, tagEnds: tagEnds, tagsRejected: tagsRejected, bytesPerSecond: max(1, bytesPerSecond), note: note
        )
    }

    /// An `iTunSMPB` comment in the ID3v2 tag at `tag` (its whole bytes), read frame head by frame
    /// head: only `COMM` frames' bodies are read (up to 4 KiB each), every other frame (a picture)
    /// skipped by its size.
    private static func iTunSMPB(in tag: Range<Int64>, version: UInt8, window: inout EngineWalkWindow) async throws -> (priming: Int, padding: Int, samples: Int)? {
        let headLength = Int64(EngineID3.frameHeadLength(version: version))
        var position = tag.lowerBound + 10
        for _ in 0..<256 {
            guard position + headLength <= tag.upperBound else { return nil }
            let head = Data(try await window.bytes(position..<position + headLength))
            guard let frame = EngineID3.frameHead(head, version: version) else { return nil }
            let body = position + headLength
            guard frame.size >= 0, body + frame.size <= tag.upperBound else { return nil }
            if frame.id == EngineID3.commentID(version: version), frame.size <= 4_096 {
                let bytes = try await window.bytes(body..<body + frame.size)
                if let found = MP3GaplessInfo.iTunSMPB(in: [UInt8](bytes.prefix(Int(frame.size)))) {
                    return (found.0, found.1, found.2)
                }
            }
            position = body + frame.size
        }
        return nil
    }
}
