import Foundation

/// Finds FLAC frames in bytes its caller hands over and gives them out one after another,
/// each one verified.
///
/// A frame counts only when all of this holds (a header's own CRC-8 isn't enough: on the Mac
/// up to 14 false starts in 40 seeks passed it):
/// - its header is valid and agrees with the stream (`FLACFrameHeader.parse`);
/// - its CRC-16 over the whole frame is right;
/// - the next frame's valid header follows directly and starts at this frame's first sample
///   plus its block size, or the frame ends exactly at the end of the file or where a known
///   trailer fills the rest of it (an ID3v1 or APEv2 tag, zero bytes; see `trailer`), and,
///   when STREAMINFO has a total, it ends the stream there.
/// A false sync code inside a frame's data can't split it: the checksum and the sample
/// numbers decide where the frame ends.
///
/// Two ways to start: at a known frame start (playback from the audio start, or from a seek's
/// frame), where a frame has to be, or searching for the first frame at or after a byte. Once
/// a frame is found the reader reads on from it.
///
/// It keeps no bytes. Each call to `next` gets a buffer that starts at or before
/// `neededStart` and reaches as far as the bytes have arrived (a slice of the caller's cache);
/// the reader resumes where it stopped, so the cost stays linear in the bytes. Every frame is
/// given out only once the next frame's header (or the end of the file) has arrived.
public struct FLACFrameReader: Sendable {
    public enum Step: Equatable, Sendable {
        /// The next verified frame.
        case frame(FLACFrame)
        /// The buffer has to start at or before this range's start and reach its end before
        /// the reader can say more. The end is a bound for the frame being decided (the
        /// largest frame and the next header), or, when a frame may be the last one before a
        /// trailer, the end of the file (at most the largest frame further on).
        case needsBytes(Range<Int64>)
        /// No (more) frames: the last one ended the file, or no frame starts at or after the
        /// byte a search began at.
        case endOfStream
        /// Reading on found no verified frame where one has to start (damaged bytes).
        /// Searching from a later byte is the way to go on.
        case failed(FLACReaderError)
    }

    public let layout: FLACLayout

    private struct Candidate: Sendable {
        let start: Int64
        let header: FLACFrameHeader
        /// The bytes before this offset are in `crc`.
        var scanned: Int64
        var crc: UInt16
        /// The CRC-16 one byte earlier (1 before the first byte): 0 here and in `crc` means
        /// the point is inside a run of zero bytes that started earlier.
        var previousCRC: UInt16 = 1
    }

    private var isSearching: Bool
    /// Searching: the next byte to look at for a sync code. Reading on: the next frame's start.
    private var position: Int64
    private var candidate: Candidate?
    private var isFinished = false
    private var failure: FLACReaderError?

    /// Reads on from a frame that starts at `offset` (kept between the audio start and the end
    /// of the file, so that no offset of a caller can overflow).
    public init(layout: FLACLayout, frameAt offset: Int64) {
        self.layout = layout
        isSearching = false
        position = Self.clamped(offset, layout)
    }

    /// Looks for the first frame at or after `offset` (never before the audio start, never
    /// past the end of the file) and reads on from it.
    public init(layout: FLACLayout, searchingFrom offset: Int64) {
        self.layout = layout
        isSearching = true
        position = Self.clamped(offset, layout)
    }

    private static func clamped(_ offset: Int64, _ layout: FLACLayout) -> Int64 {
        min(max(offset, layout.audioStart), max(layout.audioStart, layout.fileLength))
    }

    /// The first byte the next buffer has to hold. While searching it stays one byte after the
    /// candidate being checked, because the search goes on from there if the candidate fails.
    public var neededStart: Int64 {
        guard let candidate else { return position }
        return isSearching ? candidate.start + 1 : candidate.scanned
    }

    /// Takes the bytes from file offset `bufferOffset` on (any `Data`, a slice too) and gives
    /// out the next frame, or says what is missing.
    public mutating func next(in buffer: Data, at bufferOffset: Int64) -> Step {
        if isFinished { return .endOfStream }
        if let failure { return .failed(failure) }
        let step = buffer.withUnsafeBytes { raw in
            advance(raw.bindMemory(to: UInt8.self), base: bufferOffset)
        }
        return step
    }

    private mutating func advance(_ raw: UnsafeBufferPointer<UInt8>, base: Int64) -> Step {
        let fileLength = layout.fileLength
        // Bytes past the end of the file (a caller's mistake) are left alone: everything below,
        // header parsing too, sees only the bytes up to it.
        let count = base < 0 || base >= fileLength ? 0 : Int(min(Int64(raw.count), fileLength - base))
        let bytes = UnsafeBufferPointer(rebasing: raw.prefix(count))
        let bufferEnd = base + Int64(count)
        let isFinal = count > 0 && bufferEnd == fileLength
        let headerLength = Int64(FLACFrameHeader.maximumLength)

        while true {
            if var current = candidate {
                guard current.scanned >= base, current.scanned <= bufferEnd, count > 0 else {
                    return needs(upTo: current.start + Int64(layout.maxFrameLength) + headerLength)
                }
                let result = scan(&current, bytes, base: base, count: count, isFinal: isFinal)
                switch result {
                case .confirmed(let frame, let following):
                    if let following {
                        candidate = Candidate(start: frame.end, header: following, scanned: frame.end, crc: 0)
                    } else {
                        candidate = nil
                        isFinished = true
                    }
                    isSearching = false
                    position = frame.end
                    return .frame(frame)
                case .needs(let upTo):
                    candidate = current
                    return needs(upTo: upTo)
                case .rejected:
                    candidate = nil
                    guard isSearching else {
                        failure = .badFrame(offset: current.start)
                        return .failed(.badFrame(offset: current.start))
                    }
                    position = current.start + 1
                }
                continue
            }

            if isSearching {
                guard position + 2 <= fileLength else {
                    isFinished = true
                    return .endOfStream
                }
                guard position >= base, position < bufferEnd else {
                    return needs(upTo: position + Int64(layout.maxFrameLength) + headerLength)
                }
                var index = Int(position - base)
                var found: Candidate?
                search: while index + 1 < count {
                    if bytes[index] == 0xFF, bytes[index + 1] & 0xFE == 0xF8 {
                        switch FLACFrameHeader.parse(bytes, at: index, isFinal: isFinal, layout: layout) {
                        case .header(let header):
                            let start = base + Int64(index)
                            found = Candidate(start: start, header: header, scanned: start, crc: 0)
                            break search
                        case .needsMore:
                            position = base + Int64(index)
                            return needs(upTo: position + headerLength)
                        case .invalid:
                            break
                        }
                    }
                    index += 1
                }
                if let found {
                    candidate = found
                    position = found.start
                    continue
                }
                // The last byte may be the first of a sync code.
                position = base + Int64(index)
                if isFinal, position + 2 > fileLength {
                    isFinished = true
                    return .endOfStream
                }
                return needs(upTo: position + Int64(layout.maxFrameLength) + headerLength)
            }

            guard position < fileLength else {
                isFinished = true
                return .endOfStream
            }
            guard position >= base, position < bufferEnd else { return needs(upTo: position + headerLength) }
            switch FLACFrameHeader.parse(bytes, at: Int(position - base), isFinal: isFinal, layout: layout) {
            case .header(let header):
                candidate = Candidate(start: position, header: header, scanned: position, crc: 0)
            case .needsMore:
                return needs(upTo: position + headerLength)
            case .invalid:
                failure = .badFrame(offset: position)
                return .failed(.badFrame(offset: position))
            }
        }
    }

    private enum Scan {
        case confirmed(FLACFrame, following: FLACFrameHeader?)
        case needs(upTo: Int64)
        case rejected
    }

    /// Runs the candidate's CRC-16 on from where it stopped, and at each point where it is 0
    /// checks whether the frame ends there.
    private func scan(_ current: inout Candidate, _ bytes: UnsafeBufferPointer<UInt8>, base: Int64, count: Int, isFinal: Bool) -> Scan {
        let fileLength = layout.fileLength
        let header = current.header
        let start = current.start
        let limit = min(start + Int64(layout.maxFrameLength), fileLength)
        // A header, one byte for each subframe at the least, the checksum.
        let shortest = start + Int64(header.length + layout.streamInfo.channels + 2)
        let nextSample = header.firstSample + Int64(header.blockSize)
        let bufferEnd = base + Int64(count)
        let table = FLACChecksum.crc16Table
        var end = current.scanned
        var crc = current.crc
        var previous = current.previousCRC
        defer {
            current.scanned = end
            current.crc = crc
            current.previousCRC = previous
        }

        while true {
            if crc == 0, end >= shortest {
                let frame = FLACFrame(offset: start, length: Int(end - start), firstSample: header.firstSample, blockSize: header.blockSize)
                if end == fileLength {
                    let total = layout.streamInfo.totalSamples
                    if total == 0 || nextSample == total { return .confirmed(frame, following: nil) }
                } else {
                    switch FLACFrameHeader.parse(bytes, at: Int(end - base), isFinal: isFinal, layout: layout) {
                    case .header(let following) where following.firstSample == nextSample:
                        return .confirmed(frame, following: following)
                    case .needsMore:
                        return .needs(upTo: min(end + Int64(FLACFrameHeader.maximumLength), fileLength))
                    default:
                        switch trailer(at: end, bytes, base: base, nextSample: nextSample, startsZeros: previous != 0) {
                        case .found: return .confirmed(frame, following: nil)
                        case .needs(let upTo): return .needs(upTo: upTo)
                        case .none: break
                        }
                    }
                }
            }
            if end >= limit { return .rejected }
            if end >= bufferEnd { return .needs(upTo: limit + Int64(FLACFrameHeader.maximumLength)) }
            previous = crc
            crc = (crc << 8) ^ table[Int((crc >> 8) ^ UInt16(bytes[Int(end - base)]))]
            end += 1
        }
    }

    private enum Trailer {
        case found
        case none
        case needs(upTo: Int64)
    }

    /// Whether a tag follows the frame that ends at `end` and nothing else does, so that the
    /// frame is the last: an ID3v1 tag (the file's last 128 bytes, "TAG"), an APEv2 tag that
    /// reaches the end of the file exactly (its header at `end`, or its footer in the file's
    /// last 32 bytes when the tag is no longer than a frame), or 3 to `maxFrameLength` zero
    /// bytes that start at `end` (`startsZeros`: the CRC-16 one byte earlier wasn't 0). When
    /// STREAMINFO has the total the frame also has to end the stream. Narrow on purpose: a
    /// CRC-16 of 0 occurs inside 5 to 11 % of frames, and only the right bytes at the right
    /// place make one the end.
    ///
    /// Not covered: an APEv2 tag followed by an ID3v1 tag, other trailing bytes, more zeros
    /// than a frame (the last frame then fails), and 1 or 2 zeros: those the last frame takes
    /// in (its CRC-16 stays 0 through them), because accepting them would cut short the last
    /// frame of a file without trailing bytes whose own checksum is 0x0000 (one in 65,536).
    /// For the same reason such a frame comes out 2 bytes short when 1 or more zeros follow it.
    private func trailer(at end: Int64, _ bytes: UnsafeBufferPointer<UInt8>, base: Int64, nextSample: Int64, startsZeros: Bool) -> Trailer {
        let fileLength = layout.fileLength
        let total = layout.streamInfo.totalSamples
        guard total == 0 || nextSample == total else { return .none }
        let remaining = fileLength - end
        let bufferEnd = base + Int64(bytes.count)
        guard remaining >= 3, end >= base, end < bufferEnd else { return .none }
        func matches(_ text: String, at offset: Int64) -> Bool {
            let expected = Array(text.utf8)
            let start = Int(offset - base)
            return start >= 0 && start + expected.count <= bytes.count
                && (0..<expected.count).allSatisfy { bytes[start + $0] == expected[$0] }
        }
        func littleEndian32(at offset: Int64) -> Int64 {
            let start = Int(offset - base)
            return (0..<4).reduce(Int64(0)) { $0 | Int64(bytes[start + $1]) << (8 * Int64($1)) }
        }
        let first = bytes[Int(end - base)]
        if remaining == 128, first == 0x54 {  // "T"
            guard end + 3 <= bufferEnd else { return .needs(upTo: end + 3) }
            if matches("TAG", at: end) { return .found }
        }
        let isHeader: Int64 = 1 << 29
        if remaining >= 64, first == 0x41 {  // "A": an APEv2 header
            guard end + 32 <= bufferEnd else { return .needs(upTo: end + 32) }
            if matches("APETAGEX", at: end), littleEndian32(at: end + 20) & isHeader != 0,
               32 + littleEndian32(at: end + 12) == remaining {
                return .found
            }
        }
        // Zero bytes to the end of the file (padding some tools leave): the CRC-16 stays 0
        // through them, so without this the frame would take them in. Only where the zeros
        // start: at a later point of the run the frame would take some of them in.
        let mayBeZeros = first == 0 && startsZeros
        if remaining <= Int64(layout.maxFrameLength), mayBeZeros || remaining >= 32 {
            guard fileLength <= bufferEnd else { return .needs(upTo: fileLength) }
            if mayBeZeros, (Int(end - base)..<Int(fileLength - base)).allSatisfy({ bytes[$0] == 0 }) {
                return .found
            }
            // An APEv2 footer: its size counts the items and itself, its flags say whether a
            // header comes before them.
            let footer = fileLength - 32
            if remaining >= 32, matches("APETAGEX", at: footer), littleEndian32(at: footer + 20) & isHeader == 0 {
                let hasHeader = littleEndian32(at: footer + 20) & (1 << 31) != 0
                if littleEndian32(at: footer + 12) + (hasHeader ? 32 : 0) == remaining { return .found }
            }
        }
        return .none
    }

    private func needs(upTo end: Int64) -> Step {
        let start = neededStart
        let clipped = min(end, layout.fileLength)
        return .needsBytes(start..<max(clipped, start + 1))
    }
}
