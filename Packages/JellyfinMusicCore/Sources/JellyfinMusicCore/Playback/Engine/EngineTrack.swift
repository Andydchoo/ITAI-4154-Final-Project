import CoreMedia
import Foundation

/// Why the engine stopped a song. Every error of the fetcher, the reader and the decoder ends
/// here, never in a trap.
///
/// Part of the playback engine proof (Phase 33).
public enum EngineFailure: Error, Equatable, Sendable {
    /// The fetcher's failure: network, the server's answer (`.server`, `.sessionExpired`), the
    /// cache file (`.other`).
    case playback(PlaybackFailure)
    /// The FLAC reader gave up: not FLAC, a damaged header, a damaged frame where one had to
    /// start (`badFrame`), a sample past the end.
    case reader(FLACReaderError)
    case decoder(FLACDecoderError)
    /// A reader other than FLAC's gave up on the song's header or bytes: which reader, and why
    /// (`ReadProblem`, enum words only). FLAC keeps `.reader` and `.decoder`.
    case unreadable(EngineReaderKind, ReadProblem)
    /// A frame's first sample didn't follow on from the frame before it.
    case frameOutOfOrder(expected: Int64, found: Int64)
    /// A sample rate outside 8 to 384 kHz, or one the timeline's ticks can't hold whole
    /// (`EngineTime.ticksPerSecond`).
    case unsupportedSampleRate(Int)
    /// The server never said how long the file is.
    case unknownLength
    /// A format description or a sample buffer couldn't be made: Core Media's status.
    case output(OSStatus)
    /// The renderer failed: the code of its error. It stays failed; playing again takes a new
    /// `EngineOutput`.
    case renderer(code: Int)
    /// A read or an open ended with `CancellationError` that the engine didn't ask for (the
    /// fetcher was closed by someone else, for example).
    case cancelled
    /// The song's fetcher is already used by another song of the output (the same `EngineSong`
    /// given twice at once).
    case fetcherInUse
    /// The engine's own bookkeeping disagreed with itself: a bug, reported instead of hidden.
    case inconsistent(Inconsistency)

    public enum Inconsistency: Equatable, Sendable {
        /// A buffer's place on the timeline isn't where the enqueued audio ends.
        case bufferOutOfPlace
        /// A song the feed or a refill names isn't on the timeline.
        case songNotPlaced
    }

    /// Why a reader other than FLAC's can't play a song (`unreadable`). Only fixed words: a
    /// failure is logged by interpolating it.
    public enum ReadProblem: String, Equatable, Sendable {
        /// The bytes don't start as the reader's formats do.
        case notThisFormat
        /// A header the format has is missing, too short, or holds values no file can have.
        case damagedHeader
        /// A format the reader knows but doesn't play: a WAV, AIFC or CAF codec Apple's converter
        /// doesn't decode, or with more channels than it takes; Apple Lossless in a CAF for the PCM
        /// reader; RF64; a sample size it has no conversion for; an MP3 or AAC format Apple's
        /// converter refuses; a MOV whose sound description can't be rewritten; a fragmented MP4; a
        /// `moov` over the cap; a codec in an MP4, or in a CAF, that no reader takes; more than 8
        /// channels; chunks that don't lie in the file in their order.
        case unsupportedEncoding
        /// Fewer bytes than the header says where the reader needs them.
        case truncated
        /// The header is whole but there are no samples.
        case noAudio
        /// Compressed audio that doesn't decode as it has to: a frame header missing where one has
        /// to be, a packet of another size than its frame, or a decoder call giving another number
        /// of samples than its packet holds (Apple's decoders never fail on damage, Phase 35).
        case damagedAudio
    }

    /// Any error of the parts below as an engine failure; `CancellationError` becomes
    /// `.cancelled` (callers drop the cancellations they asked for before they get here).
    public init(_ error: any Error) {
        switch error {
        case let failure as EngineFailure: self = failure
        case is CancellationError: self = .cancelled
        case let failure as FLACReaderError: self = .reader(failure)
        case let failure as FLACDecoderError: self = .decoder(failure)
        default: self = .playback(PlaybackFailure.classify(error))
        }
    }
}


/// One song for the engine: the caller's tag for it, its bytes (`EngineByteSource`) and the
/// reader that decodes them (`EngineReaderKind`, FLAC by default).
///
/// The tag is a number the caller picks; the engine's events, state and log lines name songs by
/// it (never by text). It is for reporting only: the engine tells songs apart by an id of its own,
/// so two songs with the same tag still work. A source serves one song at a time: the same one
/// given twice at once (as the song and its next, say) fails as `EngineFailure.fetcherInUse`.
/// Once the song is given to the output, the output owns the source: it switches its fill on
/// when the song is loaded (as its open begins, so the request that reaches the audio keeps
/// reading) or, for the next song, when it joins, and closes it when it lets the song go. Make a
/// fetcher with `fillsInBackground: false`, so that a next song opened ahead fetches nothing
/// beyond its header before it plays.
///
/// `volume` is the song's own level (Volume Normalization), `0...1` (NaN or infinite: 1): its
/// samples are scaled by it before they are enqueued, from its first one (`EngineVolume`).
/// `EngineOutput.setVolume(_:forSong:)` changes it while the output holds the song.
public struct EngineSong: Sendable {
    public let tag: Int
    public let source: any EngineByteSource
    public let reader: EngineReaderKind
    public let volume: Float

    public init(tag: Int, source: any EngineByteSource, reader: EngineReaderKind = .flac, volume: Float = 1) {
        self.tag = tag
        self.source = source
        self.reader = reader
        self.volume = EngineVolume.sanitized(volume)
    }

    /// A streamed original FLAC fetched by `fetcher` (Phase 33 and 34's songs).
    public init(tag: Int, fetcher: RangeFetcher, volume: Float = 1) {
        self.init(tag: tag, source: fetcher, reader: .flac, volume: volume)
    }
}

/// Decoded audio of one song: interleaved PCM in the reader's `outputFormat`.
struct EnginePCM: Sendable {
    /// The song's sample (per channel) of the first frame of PCM.
    let firstSample: Int64
    /// Samples per channel.
    let frameCount: Int
    let bytes: Data
    /// The packet it was decoded from, as the reader found it (`EnginePacket`; a FLAC frame: its
    /// own first sample from its header, its offset and length in the file).
    let frame: EnginePacket
    /// The packet's samples left out before `firstSample` (only the first packet after a start
    /// has any, and a reader's encoder delay): `firstSample == frame.firstSample + dropped`.
    let dropped: Int
}

/// What a fetch for the feed brought: the bytes from `offset`, and what had arrived just after.
struct EngineFetched: Sendable {
    let offset: Int64
    let bytes: Data
    let snapshot: EngineByteSnapshot
}

/// One song as the output plays it: its id, its song, its reader (`EngineTrackReader`) and what
/// the timeline needs from its format.
///
/// It holds the reader (and its decoder) and so is not `Sendable`: the output actor owns it. It
/// doesn't fetch; `next()` says which bytes it needs and the owner hands them over with
/// `supply` (fetched with `fetch`, which is `Sendable` all through).
final class EngineTrack {
    /// How much of what has arrived one fetch for the feed hands over at most.
    static let chunkLimit: Int64 = 512 * 1024
    /// The FLAC header walk's (`FLACTrackReader.walkReachAhead`).
    static let walkReachAhead = FLACTrackReader.walkReachAhead

    typealias Step = EngineTrackStep

    /// The output's own id of the song; `song.tag` is the caller's, for reporting.
    let id: Int
    let song: EngineSong
    let reader: any EngineTrackReader
    let format: CMAudioFormatDescription
    /// The layout the format carries (`EngineChannelLayout.resolved(channels:)` of the reader's),
    /// read back from it: checked once, by the format's making.
    let channelLayout: EngineChannelLayout
    let ticksPerSample: Int64
    /// The ticks of the stream's largest block: the most one buffer adds to the enqueued audio.
    let largestBlockTicks: Int64
    /// The decoded PCM's bits per channel (the volume scaling's) and bytes per frame.
    let bitsPerChannel: Int
    let bytesPerFrame: Int

    var tag: Int { song.tag }
    var trackFormat: EngineTrackFormat { reader.format }
    var sampleRate: Int { reader.format.sampleRate }
    var totalSamples: Int64 { reader.format.totalSamples }

    /// Positioned at sample 0.
    init(id: Int = 0, song: EngineSong, reader: any EngineTrackReader) throws(EngineFailure) {
        let info = reader.format
        guard let ticksPerSample = EngineTime.ticksPerSample(info.sampleRate) else {
            throw EngineFailure.unsupportedSampleRate(info.sampleRate)
        }
        let output = reader.outputFormat
        self.id = id
        self.song = song
        self.reader = reader
        let format = try EngineSampleBuffers.format(output, layout: reader.channelLayout)
        self.format = format
        channelLayout = EngineSampleBuffers.channelLayout(of: format)
        self.ticksPerSample = ticksPerSample
        largestBlockTicks = Int64(info.largestPacketSamples) * ticksPerSample
        bitsPerChannel = Int(output.mBitsPerChannel)
        bytesPerFrame = Int(output.mBytesPerFrame)
        reportedTotal = info.totalSamples
    }

    /// What the open has to say for the log beyond the format (`EngineTrackHeader.openNote`).
    private(set) var openNote: String?
    /// The total last said (`opened`, then `totalChanged`), to tell when the reader learns another.
    var reportedTotal: Int64

    /// From what a song's open found (the output's open).
    convenience init(id: Int = 0, song: EngineSong, header: any EngineTrackHeader) throws(EngineFailure) {
        try self.init(id: id, song: song, reader: header.makeReader())
        openNote = header.openNote
    }

    /// A FLAC song from its walked header.
    convenience init(id: Int = 0, song: EngineSong, layout: FLACLayout) throws(EngineFailure) {
        try self.init(id: id, song: song, reader: FLACTrackReader(layout: layout))
    }

    /// Reads from `sample` on (a seek, or the start). The bytes handed over last are kept: a
    /// seek into them needs no fetch.
    func start(at sample: Int64) {
        reader.start(at: sample)
    }

    /// What a fetch for the last `.needs` brought: the source's length is told to the reader when
    /// the source knows it (`EngineTrackReader.learn(fileLength:)`: a converted song's is learnt
    /// when its transfer ends), then the bytes are handed over. A fetch may bring nothing (a read
    /// at or past the source's end): for FLAC, whose reader has no check of its own for bytes that
    /// never come, that is `.reader(.truncated)` here, as before Phase 35's increment 6; every
    /// other reader says its own word when it asks for the same range again.
    func supply(_ fetched: EngineFetched) throws(EngineFailure) {
        if fetched.bytes.isEmpty, song.reader == .flac { throw EngineFailure.reader(.truncated) }
        if let length = fetched.snapshot.totalLength { reader.learn(fileLength: length) }
        reader.supply(fetched.bytes, at: fetched.offset)
    }

    /// The next decoded PCM from the bytes handed over, or what is missing.
    func next() -> Step {
        reader.next()
    }

    /// Seconds of audio that have arrived past the next byte to read (the reader's count).
    func secondsArrived(in snapshot: EngineByteSnapshot) -> Double {
        reader.secondsArrived(in: snapshot)
    }

    /// The reader's bytes per second of audio (for the log).
    var bytesPerSecond: Double { reader.bytesPerSecond }

    // MARK: - Fetching (Sendable all through, so the actor calls it without handing anything over)

    /// The FLAC header walk (`FLACTrackReader.readLayout`).
    static func readLayout(from source: any EngineByteSource, readAhead: Int = FLACHeaderWalk.defaultReadAhead) async throws -> FLACLayout {
        try await FLACTrackReader.readLayout(from: source, readAhead: readAhead)
    }

    /// The bytes of `need`, and as much after it as has arrived already (up to `limit` from its
    /// start), so one fetch serves many frames. Waits only for `need`. At the source's end the
    /// bytes are fewer, or none (`supply(_:)` deals with that); the snapshot says the length.
    static func fetch(_ need: Range<Int64>, from source: any EngineByteSource, limit: Int64 = chunkLimit) async throws -> EngineFetched {
        let before = await source.snapshot
        var end = need.upperBound
        if let cached = before.cachedRanges.first(where: { $0.contains(need.lowerBound) }) {
            end = max(end, min(cached.upperBound, need.lowerBound + limit))
        }
        let bytes = try await source.read(need, aheadTo: end)
        return EngineFetched(offset: need.lowerBound, bytes: bytes, snapshot: await source.snapshot)
    }
}
