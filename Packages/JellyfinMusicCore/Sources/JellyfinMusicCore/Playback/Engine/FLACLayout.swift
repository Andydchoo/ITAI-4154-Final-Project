import Foundation

/// What the FLAC reader knows about a file once its header blocks are walked: the stream's
/// STREAMINFO, where the audio starts, and how long the file is.
///
/// Part of the playback engine proof (Phase 33). The reader never fetches: its caller owns the
/// bytes and hands them over with the file offset they came from.
public struct FLACLayout: Equatable, Sendable {
    public let streamInfo: FLACStreamInfo
    /// The offset of the first frame.
    public let audioStart: Int64
    public let fileLength: Int64
    /// The blocking strategy, read from the first frame's header (its blocking-strategy bit),
    /// not from STREAMINFO: a stream may number its frames by sample and still have equal
    /// smallest and largest block sizes. Every frame of a stream uses the same strategy.
    public let isVariableBlockSize: Bool
    /// With fixed blocking, the block size of every frame but the last (which may be shorter):
    /// a frame's first sample is its frame number times this (RFC 9639, the frame header's
    /// coded number). STREAMINFO's smallest and largest block are only bounds: when they are
    /// equal, as in nearly every file, this is that size; when they differ (a streaming encoder
    /// may write 16 and 65535), the walk reads it from the first frame's header. With variable
    /// blocking it is the largest block, and nothing uses it.
    public let fixedBlockSize: Int
    /// The channel mask of a `WAVEFORMATEXTENSIBLE_CHANNEL_MASK` comment (`ffmpeg` writes one when
    /// the channels aren't FLAC's default order), when the walk read it (`FLACHeaderWalk.commentLimit`);
    /// nil: FLAC's default order.
    public let channelMask: UInt32?
    /// A VORBIS_COMMENT block was skipped unread (over `FLACHeaderWalk.commentLimit`): a mask in
    /// it can't be known, so the reader carries no layout for 3 to 8 channels.
    public let isChannelMaskUnread: Bool

    /// `fixedBlockSize` nil means STREAMINFO's largest block. It is kept to 1 to 65536, FLAC's
    /// block sizes, so that no frame number times it can overflow.
    public init(
        streamInfo: FLACStreamInfo, audioStart: Int64, fileLength: Int64, isVariableBlockSize: Bool, fixedBlockSize: Int? = nil,
        channelMask: UInt32? = nil, isChannelMaskUnread: Bool = false
    ) {
        self.streamInfo = streamInfo
        self.audioStart = audioStart
        self.fileLength = fileLength
        self.isVariableBlockSize = isVariableBlockSize
        self.fixedBlockSize = min(max(fixedBlockSize ?? streamInfo.maxBlockSize, 1), 65536)
        self.channelMask = channelMask
        self.isChannelMaskUnread = isChannelMaskUnread
    }

    /// The most bytes one frame can take: STREAMINFO's largest frame when the encoder wrote it,
    /// but never more than `verbatimFrameLength` (the field has 24 bits: a damaged or lying one
    /// could claim 16 MB, and every probe of a seek would be three times that). An encoder that
    /// writes frames larger than verbatim isn't covered.
    public var maxFrameLength: Int {
        let verbatim = verbatimFrameLength
        if streamInfo.maxFrameSize > 0 { return min(streamInfo.maxFrameSize, verbatim) }
        return verbatim
    }

    /// The largest block a frame of this stream has: with fixed blocking `fixedBlockSize` (the
    /// last frame is never longer), which is less than STREAMINFO's largest when that is only a
    /// bound; with variable blocking STREAMINFO's largest.
    public var largestBlockSize: Int {
        isVariableBlockSize ? streamInfo.maxBlockSize : min(fixedBlockSize, streamInfo.maxBlockSize)
    }

    /// What a frame of verbatim subframes of the largest block (`largestBlockSize`) takes: a
    /// header, a subframe header with wasted bits for each channel, one bit more for a side
    /// channel, the checksum.
    public var verbatimFrameLength: Int {
        let subframeBits = 8 + 32 + largestBlockSize * (streamInfo.bitsPerSample + 1)
        return FLACFrameHeader.maximumLength + (streamInfo.channels * subframeBits + 7) / 8 + 2
    }
}

/// One frame found by the reader: everything the decoder needs to be handed its bytes.
public struct FLACFrame: Equatable, Sendable {
    /// The file offset of its sync code.
    public let offset: Int64
    /// Its bytes, from the sync code to the end of its checksum.
    public let length: Int
    /// The stream position of its first sample (per channel).
    public let firstSample: Int64
    /// Samples per channel in it.
    public let blockSize: Int

    /// The offset just after it: where the next frame starts.
    public var end: Int64 { offset + Int64(length) }
    /// The stream positions of its samples.
    public var samples: Range<Int64> { firstSample..<firstSample + Int64(blockSize) }
}

/// Why the reader gave up. Damaged or foreign input ends here, never in a trap.
public enum FLACReaderError: Error, Equatable, Sendable {
    /// No `fLaC` marker at the start (after any ID3v2 tags).
    case notFLAC
    /// The first header block isn't STREAMINFO.
    case missingStreamInfo
    /// STREAMINFO has the wrong length or values no stream can have.
    case badStreamInfo
    /// A header block of the reserved type 127, or a second STREAMINFO.
    case badMetadataBlock
    /// The header blocks run past the end of the file.
    case truncated
    /// Nothing follows the header blocks.
    case noAudio
    /// What follows the header blocks doesn't start with a frame's sync code (or, where the walk
    /// reads it, with a valid frame header).
    case noFrameAtAudioStart
    /// No verified frame starts at this offset, where reading on needed one.
    case badFrame(offset: Int64)
    /// A seek's target is negative, or at or past the stream's end.
    case sampleOutOfRange
}
