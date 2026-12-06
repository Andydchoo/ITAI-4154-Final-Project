import Foundation

/// The STREAMINFO block of a FLAC file: what the reader and the decoder have to know about
/// the stream before the first frame.
///
/// Part of the playback engine proof (Phase 33); nothing in the app's own playback uses it.
public struct FLACStreamInfo: Equatable, Sendable {
    /// The length of a STREAMINFO block's content in the file.
    public static let blockLength = 34

    /// Samples per frame: the smallest and the largest block in the stream. Equal when the
    /// stream has one block size (except for its last frame, which may be shorter).
    public let minBlockSize: Int
    public let maxBlockSize: Int
    /// Bytes per frame, the smallest and the largest; 0 when the encoder didn't say.
    public let minFrameSize: Int
    public let maxFrameSize: Int
    public let sampleRate: Int
    public let channels: Int
    public let bitsPerSample: Int
    /// Samples per channel in the whole stream; 0 when the encoder didn't say.
    public let totalSamples: Int64
    /// The MD5 of the whole stream's samples as the encoder wrote it (16 bytes; all zero when it didn't).
    public let md5: Data
    /// The 34 bytes as they are in the file.
    public let block: Data

    /// `nil` when `block` isn't 34 bytes or holds values no FLAC stream can have.
    public init?(block: Data) {
        guard block.count == Self.blockLength else { return nil }
        let b = [UInt8](block)
        let minBlock = Int(b[0]) << 8 | Int(b[1])
        let maxBlock = Int(b[2]) << 8 | Int(b[3])
        let rate = Int(b[10]) << 12 | Int(b[11]) << 4 | Int(b[12]) >> 4
        let bits = Int((b[12] & 0x01) << 4 | b[13] >> 4) + 1
        guard minBlock >= 16, maxBlock >= minBlock, rate > 0, bits >= 4 else { return nil }
        minBlockSize = minBlock
        maxBlockSize = maxBlock
        minFrameSize = Int(b[4]) << 16 | Int(b[5]) << 8 | Int(b[6])
        maxFrameSize = Int(b[7]) << 16 | Int(b[8]) << 8 | Int(b[9])
        sampleRate = rate
        channels = Int((b[12] >> 1) & 0x07) + 1
        bitsPerSample = bits
        totalSamples = Int64(b[13] & 0x0F) << 32 | Int64(b[14]) << 24 | Int64(b[15]) << 16 | Int64(b[16]) << 8 | Int64(b[17])
        md5 = Data(b[18...])
        self.block = Data(b)
    }

    /// Whether every frame but the last has the same number of samples. It doesn't say how the
    /// frames are numbered: a stream may number by sample (variable blocking) and still have one
    /// block size, so a reader takes that from each frame header's blocking bit.
    public var hasFixedBlockSize: Bool { minBlockSize == maxBlockSize }
}
