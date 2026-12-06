import Foundation

/// Walks a FLAC file's header blocks to STREAMINFO and the first frame, asking its caller for
/// bytes as it goes.
///
/// The caller fetches the range of `step` (or more, or less) and hands it over with `feed`;
/// the walk takes everything it can from what it was given before it asks again. Only the
/// heads of header blocks, STREAMINFO itself and a small VORBIS_COMMENT block (for its channel
/// mask, `commentLimit`) are read: an ID3v2 tag before `fLaC` and every other block (a picture
/// of several megabytes, too) are skipped by their lengths without their bodies being asked for. The first request can be generous (`readAhead`, 64 kB by
/// default), which usually holds every header block and the first frames; with `readAhead` 0
/// each request is exactly what the walk needs (the engine's open of a song whose request reads
/// on by itself, `FLACTrackReader.readLayout`).
///
/// The walk ends with the first two bytes of the first frame: its sync code says the audio
/// really starts there, and its blocking-strategy bit is the stream's. A stream of fixed
/// blocks whose STREAMINFO gives a smallest and a largest block that differ (only bounds
/// then) has its whole first header read too: its block size is the stream's, which numbers
/// the frames (`FLACLayout.fixedBlockSize`). A stream of one frame has no other to number.
public struct FLACHeaderWalk: Sendable {
    public enum Step: Equatable, Sendable {
        /// Hand over bytes that start at or before this range's start; the whole range saves
        /// round trips, but any part of it is used.
        case need(Range<Int64>)
        case done(FLACLayout)
        case failed(FLACReaderError)
    }

    public static let defaultReadAhead = 64 * 1024

    public let fileLength: Int64
    /// How many bytes each request asks for at least (fewer only at the end of the file).
    public let readAhead: Int
    public private(set) var step: Step

    private enum Stage: Sendable {
        /// An ID3v2 tag or `fLaC`.
        case tagOrMarker
        /// A header block's head, and STREAMINFO with it when it isn't read yet.
        case block(FLACStreamInfo?)
        /// The first two bytes of the first frame.
        case firstFrame(FLACStreamInfo)
        /// The first frame's whole header (fixed blocks of a size STREAMINFO doesn't give).
        case firstHeader(FLACStreamInfo)
        /// A VORBIS_COMMENT block's body, and whether it is the last header block.
        case comment(FLACStreamInfo, isLast: Bool)
    }

    /// The largest VORBIS_COMMENT block whose body the walk reads (16 KiB, by choice): tags of
    /// text are far smaller; a larger one usually carries a picture, and is skipped as before (its
    /// mask then unknown: `FLACLayout.isChannelMaskUnread`). Its
    /// body lies between two heads the walk reads anyway, so reading it asks for no bytes the walk
    /// wouldn't otherwise wait for, and makes no request of its own.
    public static let commentLimit: Int64 = 16 * 1024

    /// The channel mask of a `WAVEFORMATEXTENSIBLE_CHANNEL_MASK` comment, once read, and whether
    /// a comment block was read (a stream has one; only the first is looked at).
    private var channelMask: UInt32?
    private var commentRead = false
    /// A comment block was skipped unread (over `commentLimit`): whether it holds a mask isn't known.
    private var commentSkipped = false

    private var stage = Stage.tagOrMarker
    /// The length of the comment block being read (`Stage.comment`).
    private var commentLength = 0
    /// Where the item being read starts.
    private var position: Int64 = 0
    /// The item's bytes that arrived so far (at most `commentLimit`), so any split of the bytes works.
    private var pending: [UInt8] = []

    /// The largest file length and read-ahead taken as they are: larger values are cut to
    /// them, so that no offset the walk adds up can overflow.
    public static let largestFileLength: Int64 = 1 << 62
    public static let largestReadAhead = 1 << 30

    public init(fileLength: Int64, readAhead: Int = FLACHeaderWalk.defaultReadAhead) {
        self.fileLength = min(max(0, fileLength), Self.largestFileLength)
        self.readAhead = min(max(0, readAhead), Self.largestReadAhead)
        step = .failed(.notFLAC)
        let first = advance(UnsafeBufferPointer(start: nil, count: 0), base: 0)
        step = first
    }

    /// Takes bytes that start at file offset `offset` (any `Data`, a slice too) and says what
    /// is needed next, or the result.
    public mutating func feed(_ bytes: Data, at offset: Int64) -> Step {
        guard case .need = step else { return step }
        let next = bytes.withUnsafeBytes { raw in
            advance(raw.bindMemory(to: UInt8.self), base: offset)
        }
        step = next
        return next
    }

    private mutating func advance(_ bytes: UnsafeBufferPointer<UInt8>, base: Int64) -> Step {
        while true {
            let want: Int
            switch stage {
            case .tagOrMarker:
                let available = fileLength - position
                guard available >= 4 else { return .failed(position == 0 ? .notFLAC : .truncated) }
                want = Int(min(10, available))
            case .block(let info):
                want = info == nil ? 4 + FLACStreamInfo.blockLength : 4
                guard position + Int64(want) <= fileLength else { return .failed(.truncated) }
            case .firstFrame:
                want = 2
                guard position + 2 <= fileLength else { return .failed(.noFrameAtAudioStart) }
            case .firstHeader:
                // The longest header, or what the file has left.
                want = Int(min(Int64(FLACFrameHeader.maximumLength), fileLength - position))
            case .comment:
                want = commentLength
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

    /// Reads one complete item and moves on; a result when the walk ends.
    private mutating func take(_ item: [UInt8]) -> Step? {
        switch stage {
        case .tagOrMarker:
            if item.count == 10, item[0] == 0x49, item[1] == 0x44, item[2] == 0x33 {  // "ID3"
                // The size is synchsafe: 7 bits in each of 4 bytes. A footer adds 10 bytes.
                guard item[6...9].allSatisfy({ $0 < 0x80 }) else { return .failed(.notFLAC) }
                let size = item[6...9].reduce(Int64(0)) { $0 << 7 | Int64($1) }
                position += 10 + size + (item[5] & 0x10 != 0 ? 10 : 0)
                return nil
            }
            guard item[0] == 0x66, item[1] == 0x4C, item[2] == 0x61, item[3] == 0x43 else { return .failed(.notFLAC) }  // "fLaC"
            position += 4
            stage = .block(nil)
            return nil

        case .block(let known):
            let isLast = item[0] & 0x80 != 0
            let type = item[0] & 0x7F
            let length = Int64(item[1]) << 16 | Int64(item[2]) << 8 | Int64(item[3])
            let info: FLACStreamInfo
            if let known {
                guard type != 0, type != 127 else { return .failed(.badMetadataBlock) }
                info = known
            } else {
                guard type == 0 else { return .failed(.missingStreamInfo) }
                guard length == Int64(FLACStreamInfo.blockLength),
                      let parsed = FLACStreamInfo(block: Data(item[4...]))
                else { return .failed(.badStreamInfo) }
                info = parsed
            }
            let next = position + 4 + length
            guard next <= fileLength else { return .failed(.truncated) }
            // VORBIS_COMMENT (type 4), the first one only, when it is small: read for its mask.
            if known != nil, type == 4, !commentRead, length >= 8, length <= Self.commentLimit {
                position += 4
                commentLength = Int(length)
                stage = .comment(info, isLast: isLast)
                return nil
            }
            // The first comment block is the one (FLAC allows one): a later small one is never
            // read after a skipped first, so its mask can't override the skip.
            if known != nil, type == 4, !commentRead, length > Self.commentLimit {
                commentSkipped = true
                commentRead = true
            }
            position = next
            return afterBlock(info, isLast: isLast)

        case .comment(let info, let isLast):
            commentRead = true
            channelMask = Self.channelMask(inComment: item)
            position += Int64(item.count)
            return afterBlock(info, isLast: isLast)

        case .firstFrame(let info):
            guard item[0] == 0xFF, item[1] & 0xFE == 0xF8 else { return .failed(.noFrameAtAudioStart) }
            let isVariable = item[1] & 0x01 == 1
            if !isVariable, !info.hasFixedBlockSize {
                stage = .firstHeader(info)
                return nil
            }
            return .done(FLACLayout(
                streamInfo: info, audioStart: position, fileLength: fileLength, isVariableBlockSize: isVariable, channelMask: channelMask,
                isChannelMaskUnread: commentSkipped
            ))

        case .firstHeader(let info):
            let isFinal = position + Int64(item.count) == fileLength
            let parsed = item.withUnsafeBufferPointer {
                FLACFrameHeader.parseFields($0, at: 0, isFinal: isFinal, streamInfo: info, isVariableBlockSize: false)
            }
            // `maximumLength` bytes always tell; fewer only at the end of the file, where
            // running out is "not a header".
            guard case .fields(let fields) = parsed else { return .failed(.noFrameAtAudioStart) }
            return .done(FLACLayout(
                streamInfo: info, audioStart: position, fileLength: fileLength, isVariableBlockSize: false, fixedBlockSize: fields.blockSize,
                channelMask: channelMask, isChannelMaskUnread: commentSkipped
            ))
        }
    }

    /// On from a header block whose end is `position`: the first frame after the last block,
    /// else the next block's head.
    private mutating func afterBlock(_ info: FLACStreamInfo, isLast: Bool) -> Step? {
        if isLast {
            guard position < fileLength else { return .failed(.noAudio) }
            stage = .firstFrame(info)
        } else {
            stage = .block(info)
        }
        return nil
    }

    /// The field `ffmpeg` writes when a stream's channels aren't FLAC's default order, which
    /// Apple's file reading honours (measured, `phases/36-engine-only.md`).
    static let channelMaskField = "WAVEFORMATEXTENSIBLE_CHANNEL_MASK"

    /// The mask of the first `WAVEFORMATEXTENSIBLE_CHANNEL_MASK=<hex>` comment of a VORBIS_COMMENT
    /// body (the field's name in any case, the value hex with or without `0x`); nil when there is
    /// none, its value isn't hex of at most 32 bits, or the body's lengths don't fit it (each is
    /// checked against the bytes left before it is used: a hostile body never traps).
    /// The body (Vorbis comment, from memory of the spec; FLAC's is little endian): the vendor
    /// string's length and bytes, the number of comments, then each comment's length and bytes.
    static func channelMask(inComment body: [UInt8]) -> UInt32? {
        var at = 0
        func length() -> Int? {
            guard body.count - at >= 4 else { return nil }
            let value = Int(body[at]) | Int(body[at + 1]) << 8 | Int(body[at + 2]) << 16 | Int(body[at + 3]) << 24
            at += 4
            return value
        }
        guard let vendor = length(), vendor <= body.count - at else { return nil }
        at += vendor
        guard let count = length() else { return nil }
        let name = Array(channelMaskField.utf8)
        for _ in 0..<count {
            guard let size = length(), size <= body.count - at else { return nil }
            let comment = body[at..<at + size]
            at += size
            guard comment.count > name.count, comment[comment.startIndex + name.count] == UInt8(ascii: "=") else { continue }
            let field = comment.prefix(name.count).map { (0x61...0x7A).contains($0) ? $0 - 0x20 : $0 }
            guard field == name else { continue }
            var value = String(decoding: comment.dropFirst(name.count + 1), as: UTF8.self)
            if value.lowercased().hasPrefix("0x") { value.removeFirst(2) }
            // Hex digits only (`UInt32(_:radix:)` alone would take a sign too).
            guard (1...8).contains(value.count), value.allSatisfy(\.isHexDigit) else { return nil }
            return UInt32(value, radix: 16)
        }
        return nil
    }
}
