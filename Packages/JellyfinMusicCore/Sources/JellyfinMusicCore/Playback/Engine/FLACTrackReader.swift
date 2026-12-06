import AudioToolbox
import Foundation

/// The FLAC reader behind the track-reader seam (`EngineTrackReader`): Phase 33's header walk to
/// a `FLACLayout`, then decoded chunks in order from a given sample (the reader's seek, the
/// landing's leading samples dropped, then frame after frame).
///
/// It holds the song's `FLACDecoder` and so is not `Sendable`: the output actor owns it. A
/// damaged frame mid-song is an error the caller sees; nothing is skipped.
final class FLACTrackReader: EngineTrackReader {
    let layout: FLACLayout
    let decoder: FLACDecoder
    let format: EngineTrackFormat
    var outputFormat: AudioStreamBasicDescription { decoder.outputFormat }
    /// The channels in the file's order (Apple's converter gives them so): a
    /// `WAVEFORMATEXTENSIBLE_CHANNEL_MASK` comment's speakers by the WAV rules
    /// (`EngineChannelLayout.wave(mask:channels:)`, as Apple's file reading honours it), else
    /// FLAC's fixed order by channel count (`flac(channels:)`) when the comment block was read
    /// without one, or there is none. A comment block the walk didn't read (over
    /// `FLACHeaderWalk.commentLimit`) may hold a mask: unknown, so no layout for 3 to 8 channels
    /// (the user's rule for a layout that can't be known; mono and stereo keep theirs).
    var codec: EngineCodec { .flac }

    var channelLayout: EngineChannelLayout {
        let channels = layout.streamInfo.channels
        if let mask = layout.channelMask { return .wave(mask: mask, channels: channels) }
        return layout.isChannelMaskUnread ? .unknown : .flac(channels: channels)
    }

    private(set) var cursor: EngineTrackCursor
    /// The bytes handed over last, from `chunkOffset` on: frames are decoded from slices of it.
    private var chunk = Data()
    private var chunkOffset: Int64 = 0

    /// Positioned at sample 0. A sample rate the timeline can't hold fails before the decoder is
    /// made (as before the seam).
    init(layout: FLACLayout) throws(EngineFailure) {
        let info = layout.streamInfo
        guard EngineTime.ticksPerSample(info.sampleRate) != nil else {
            throw EngineFailure.unsupportedSampleRate(info.sampleRate)
        }
        do {
            decoder = try FLACDecoder(info: info)
        } catch {
            throw EngineFailure(error)
        }
        self.layout = layout
        format = EngineTrackFormat(
            sampleRate: info.sampleRate, channels: info.channels, bitsPerSample: info.bitsPerSample,
            totalSamples: info.totalSamples, largestPacketSamples: info.maxBlockSize,
            audioStart: layout.audioStart, fileLength: layout.fileLength
        )
        cursor = EngineTrackCursor(layout: layout, from: 0)
    }

    func start(at sample: Int64) {
        cursor = EngineTrackCursor(layout: layout, from: sample)
        decoder.reset()
    }

    func supply(_ bytes: Data, at offset: Int64) {
        chunk = bytes
        chunkOffset = offset
    }

    /// The next decoded frame from the bytes handed over, or what is missing.
    func next() -> EngineTrackStep {
        switch cursor.next(in: chunk, at: chunkOffset) {
        case .needs(let range):
            // Bytes that cover the range and still aren't enough would be asked for again and
            // again; the reader can't mean that, so it counts as damage.
            let end = min(range.upperBound, layout.fileLength)
            if chunkOffset <= range.lowerBound, chunkOffset + Int64(chunk.count) >= end, !cursor.isSeeking {
                return .failed(.reader(.badFrame(offset: range.lowerBound)))
            }
            // The reader keeps no bytes and asks from where its checksum stopped, which is inside
            // a frame that crosses the end of the chunk; the frame is decoded from the chunk, so
            // the next one has to hold it from its start (those bytes are cached already).
            if let frameStart = cursor.frameStart, frameStart < range.lowerBound {
                return .needs(frameStart..<range.upperBound)
            }
            return .needs(range)
        case .frame(let frame, let dropping):
            let start = frame.offset - chunkOffset
            guard start >= 0, start + Int64(frame.length) <= Int64(chunk.count) else {
                return .failed(.reader(.badFrame(offset: frame.offset)))
            }
            let first = chunk.startIndex + Int(start)
            do {
                let pcm = try decoder.decode(chunk[first..<first + frame.length], blockSize: frame.blockSize)
                let frameCount = frame.blockSize - dropping
                let bytes = dropping == 0 ? pcm : pcm.subdata(in: dropping * decoder.bytesPerFrame..<pcm.count)
                return .pcm(EnginePCM(
                    firstSample: frame.firstSample + Int64(dropping), frameCount: frameCount, bytes: bytes, frame: frame, dropped: dropping
                ))
            } catch {
                return .failed(EngineFailure(error))
            }
        case .end:
            return .end
        case .failed(let failure):
            return .failed(failure)
        }
    }

    /// Seconds of audio that have arrived past the next byte to read, counted in bytes (see
    /// `FLACLayout.secondsArrived`); 0 while seeking.
    func secondsArrived(in snapshot: EngineByteSnapshot) -> Double {
        guard let byte = cursor.nextByte else { return 0 }
        return layout.secondsArrived(after: byte, cached: snapshot.cachedRanges)
    }

    /// The file's audio bytes per second on average, as `secondsArrived` counts them.
    var bytesPerSecond: Double { layout.averageBytesPerSecond }

    // MARK: - The header walk (Sendable all through, so the actor calls it without handing anything over)

    /// How far ahead of the running request a header walk's read may be and still be served by
    /// it (64 KiB, by choice): beyond it, a new request is cheaper than reading the skipped bytes
    /// for the 1 to 2 MB covers seen on the iPhone.
    static let walkReachAhead: Int64 = 64 * 1024

    /// The walk's first read when it asks only for what it needs: `fLaC`, STREAMINFO's head and
    /// body, and the next block's head (an ID3v2 tag's 10-byte head fits in it too).
    static let neededFirstRead: Int64 = 4 + 4 + Int64(FLACStreamInfo.blockLength) + 4

    /// Walks the header blocks through `source`. The first read teaches the source the file's
    /// length (a FLAC needs it: a source that doesn't know it fails as `.unknownLength`).
    ///
    /// `readAhead` is how much each of the walk's reads asks for at least (`FLACHeaderWalk`):
    /// - 0 for the song the output loads, whose fill is on: the walk waits only for the bytes it
    ///   needs (the first read is `neededFirstRead` bytes), while the running request reads on
    ///   into the audio. Since Phase 35: before, the first read waited for 64 KiB in full, a
    ///   floor of 64 KiB over the link's rate on the first sound (2.7 s at 24 KB/s).
    /// - `FLACHeaderWalk.defaultReadAhead` (64 KiB) for a song whose fill is held (the next song
    ///   opened ahead): its request ends once no read waits, so one generous read serves the
    ///   whole header with one request.
    ///
    /// Each read also hands the walk what has arrived after it (up to `walkReachAhead`), so a
    /// header that has arrived is walked without waiting again. A jump over a block the walk
    /// doesn't need (a picture) keeps Phase 33's numbers: the read's reach-ahead is
    /// `walkReachAhead` past where the bytes from 0 have got to, counted from at least 64 KiB (the
    /// old first read's end), so a block ending within 128 KiB of the start is read through by
    /// the running request as before, and one farther on is jumped with a new request.
    static func readLayout(from source: any EngineByteSource, readAhead: Int = FLACHeaderWalk.defaultReadAhead) async throws -> FLACLayout {
        let readAhead = max(0, readAhead)
        let first = try await walkRead(0..<max(Int64(readAhead), neededFirstRead), from: source, jumping: false)
        guard let length = await source.snapshot.totalLength else { throw EngineFailure.unknownLength }
        var walk = FLACHeaderWalk(fileLength: length, readAhead: readAhead)
        var step = walk.feed(first, at: 0)
        while true {
            switch step {
            case .need(let range):
                let bytes = try await walkRead(range, from: source, jumping: true)
                // Nothing where the walk needs bytes: the file is shorter than it said.
                guard !bytes.isEmpty else { throw EngineFailure.reader(.truncated) }
                step = walk.feed(bytes, at: range.lowerBound)
            case .done(let layout):
                return layout
            case .failed(let error):
                throw EngineFailure.reader(error)
            }
        }
    }

    /// The bytes of `need`, and as much after it as has arrived already in one piece (up to
    /// `walkReachAhead` from its start). Waits only for `need`. `jumping`: the walk's reads after
    /// the first, whose reach-ahead is the picture rule of `readLayout`; the first read has the
    /// source's own (it starts the song). The PCM reader's header walk reads through it too
    /// (`PCMTrackReader.readLayout`).
    static func walkRead(_ need: Range<Int64>, from source: any EngineByteSource, jumping: Bool) async throws -> Data {
        let before = await source.snapshot
        var end = need.upperBound
        if let cached = before.cachedRanges.first(where: { $0.contains(need.lowerBound) }) {
            end = max(end, min(cached.upperBound, need.lowerBound + walkReachAhead))
        }
        var reach: Int64?
        if jumping {
            let fromStart = before.cachedRanges.first(where: { $0.lowerBound == 0 })?.upperBound ?? 0
            reach = walkReachAhead + max(0, Int64(FLACHeaderWalk.defaultReadAhead) - fromStart)
        }
        return try await source.read(need.lowerBound..<end, reachAhead: reach)
    }
}

extension FLACLayout: EngineTrackHeader {
    func makeReader() throws(EngineFailure) -> any EngineTrackReader {
        try FLACTrackReader(layout: self)
    }
}

/// Where the reading of one song stands, from a start sample on: the seek to the frame that holds
/// it, then frame after frame, each one's first sample checked to follow on from the last.
///
/// Plain values and no bytes of its own: each `next` gets a buffer (any `Data`, a slice too) that
/// starts at or before the start of the range the last `needs` named and reaches its end, or as
/// far as the bytes have arrived.
struct EngineTrackCursor: Sendable {
    enum Step: Equatable, Sendable {
        /// Bytes from at or before this range's start through its end (fewer at the end of the file).
        case needs(Range<Int64>)
        /// The next frame, and how many of its samples come before the start sample (only the
        /// first frame after a start has any).
        case frame(FLACFrame, dropping: Int)
        /// The song's last frame was given out.
        case end
        case failed(EngineFailure)
    }

    private enum Stage: Sendable {
        case seeking(FLACSeek)
        case reading(FLACFrameReader)
        case finished
        case failed(EngineFailure)
    }

    let layout: FLACLayout
    /// The sample asked for.
    let start: Int64
    private var stage: Stage
    /// The first sample the next frame has to have.
    private var expected: Int64 = 0
    private var drop = 0
    /// Where the frame being read starts (the last one's end); nil unless reading.
    private(set) var frameStart: Int64?

    /// From `sample`: the first frame straight at the audio start for 0, a seek otherwise. A
    /// sample at or past STREAMINFO's total is the end; a negative one is read from 0.
    init(layout: FLACLayout, from sample: Int64) {
        self.layout = layout
        let total = layout.streamInfo.totalSamples
        start = max(0, sample)
        if total > 0, start >= total {
            stage = .finished
        } else if start == 0 {
            stage = .reading(FLACFrameReader(layout: layout, frameAt: layout.audioStart))
            frameStart = layout.audioStart
        } else {
            stage = .seeking(FLACSeek(target: start, layout: layout))
        }
    }

    /// The first byte not read yet, from which the arrived bytes count; nil while seeking.
    var nextByte: Int64? {
        switch stage {
        case .reading(let reader): reader.neededStart
        case .finished: layout.fileLength
        case .seeking, .failed: nil
        }
    }

    var isSeeking: Bool {
        if case .seeking = stage { true } else { false }
    }

    mutating func next(in buffer: Data, at offset: Int64) -> Step {
        while true {
            switch stage {
            case .finished:
                return .end
            case .failed(let failure):
                return .failed(failure)
            case .seeking(var seek):
                switch seek.step {
                case .fetch(let range):
                    // The seek takes bytes that start at or before the range and reach into it.
                    guard offset <= range.lowerBound, offset + Int64(buffer.count) > range.lowerBound else {
                        return .needs(range)
                    }
                    let before = seek.step
                    let after = seek.feed(buffer, at: offset)
                    stage = .seeking(seek)
                    if after == before { return .needs(range) }
                case .done(let landing):
                    stage = .reading(FLACFrameReader(layout: layout, frameAt: landing.frame.offset))
                    frameStart = landing.frame.offset
                    expected = landing.frame.firstSample
                    drop = landing.samplesToDrop
                case .failed(.sampleOutOfRange) where layout.streamInfo.totalSamples == 0:
                    // Without a total the seek finds out only now that the target is past the
                    // last frame: the song ends there, as it would have played to its end.
                    stage = .finished
                    return .end
                case .failed(let error):
                    return fail(.reader(error))
                }
            case .reading(var reader):
                let step = reader.next(in: buffer, at: offset)
                stage = .reading(reader)
                switch step {
                case .frame(let frame):
                    guard frame.firstSample == expected else {
                        return fail(.frameOutOfOrder(expected: expected, found: frame.firstSample))
                    }
                    expected = frame.samples.upperBound
                    frameStart = frame.end
                    let dropping = drop
                    drop = 0
                    return .frame(frame, dropping: dropping)
                case .needsBytes(let range):
                    return .needs(range)
                case .endOfStream:
                    stage = .finished
                    frameStart = nil
                    return .end
                case .failed(let error):
                    return fail(.reader(error))
                }
            }
        }
    }

    private mutating func fail(_ failure: EngineFailure) -> Step {
        stage = .failed(failure)
        frameStart = nil
        return .failed(failure)
    }
}

extension FLACLayout {
    /// The audio's bytes per second on average: the frames' bytes over the song's length. Without
    /// a total in STREAMINFO, the bytes of the samples as they are (more than FLAC takes, so the
    /// seconds that follow from it are too few rather than too many).
    var averageBytesPerSecond: Double {
        let info = streamInfo
        if info.totalSamples > 0, fileLength > audioStart {
            return Double(fileLength - audioStart) * Double(info.sampleRate) / Double(info.totalSamples)
        }
        return Double(info.sampleRate * info.channels * max(info.bitsPerSample, 8)) / 8
    }

    /// Seconds of audio in the bytes that have arrived in one piece from `byte` on. The renderer
    /// holds only about a second, so how much is ready to play is counted in the fetched bytes.
    /// `.infinity` when every byte from there to the end of the file has arrived.
    func secondsArrived(after byte: Int64, cached: [Range<Int64>]) -> Double {
        guard byte < fileLength else { return .infinity }
        guard let range = cached.first(where: { $0.contains(byte) }) else { return 0 }
        if range.upperBound >= fileLength { return .infinity }
        return Double(range.upperBound - byte) / averageBytesPerSecond
    }
}
