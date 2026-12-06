import CryptoKit
import Foundation
@testable import JellyfinMusicCore

/// A small FLAC writer for the reader's tests: what the reference encoder can't be asked for
/// (frames of varying block size numbered by sample, the "from end of header" codes of every
/// kind, a picture of several megabytes, an ID3v2 tag before `fLaC`, a false frame header
/// inside a frame's samples).
///
/// 16 bit stereo, both channels verbatim subframes (constant ones for silent frames), the
/// samples a function of their position (`sample(_:)`), so a test can tell where a frame is
/// from its bytes without a decoder. The checksums are the writer's own, CRC-8 bit by bit and
/// CRC-16 with a table built bit by bit, not the reader's tables; still, the writer and the
/// reader could share a misreading of the specification, so the files of the reference encoder
/// (`FLACFixture`) stay the independent check for CRC-8 and CRC-16. `File.data` is the whole
/// file, for a `flac --test` of it.
enum FLACTestFiles {
    /// How a frame header gives its block size: by the table's code where the size has one,
    /// or as 8 or 16 bits after the coded number (falling back to 16 bits when 8 can't hold it).
    enum BlockSizeForm: Sendable { case table, byte, twoBytes }
    /// How a frame header gives its sample rate: the table's code, "from STREAMINFO", or after
    /// the coded number in kHz, Hz or tens of Hz (falling back to another form when the rate
    /// can't be given that way).
    enum RateForm: Sendable { case table, streamInfo, kilohertz, hertz, tensOfHertz }

    struct Options: Sendable {
        /// The block size of each frame, in order.
        var blockSizes: [Int]
        var sampleRate = 44_100
        /// Frames numbered by their first sample (true) or by their index (false: then every
        /// block but the last must have the same size).
        var isVariableBlockSize = true
        var writesTotalSamples = true
        var writesFrameSizes = true
        /// A PICTURE block of this many bytes right after STREAMINFO; none when 0.
        var pictureLength = 0
        /// A PADDING block of this many bytes as the last header block; none when 0.
        var paddingLength = 0
        /// An ID3v2.4 tag before `fLaC` with this many bytes of body; none when 0.
        var id3BodyLength = 0
        var id3HasFooter = false
        /// The forms are used frame after frame, in turn.
        var blockSizeForms: [BlockSizeForm] = [.table]
        var rateForms: [RateForm] = [.table]
        /// A complete frame header with a right CRC-8 and a plausible sample number, written
        /// into the left channel's samples of this frame (whose CRC-16 is then computed over it,
        /// so the frame stays valid).
        var falseHeaderInFrame: Int?
        /// The false header claims the next frame's first sample instead, and the two bytes
        /// before it make the frame's CRC-16 0 there: the one lie the reader can't see through
        /// (a frame cut short that checks out), written to document that limit.
        var falseHeaderSplitsFrame = false
        /// These frames are silent: both channels constant subframes of 0, a few bytes each,
        /// so that the file's bytes per sample are far from even.
        var silentFrames: Set<Int> = []
        /// Bytes after the last frame.
        var trailer: Trailer?
        /// STREAMINFO's smallest and largest block when not the frames' own: bounds only, as a
        /// streaming encoder may write them (16 and 65535).
        var streamInfoBlockSizes: ClosedRange<Int>?

        init(blockSizes: [Int]) {
            self.blockSizes = blockSizes
        }
    }

    /// Tags some files carry after their last frame.
    enum Trailer: Hashable, Sendable {
        /// 128 bytes, "TAG" first.
        case id3v1
        /// An APEv2 tag with a header and a footer around `items` bytes.
        case apeWithHeader(items: Int)
        /// An APEv2 tag with only its footer after `items` bytes.
        case apeFooterOnly(items: Int)
    }

    struct File: Sendable {
        /// The whole file.
        let data: Data
        let audioStart: Int
        /// Every frame as written: offset, length, first sample, block size.
        let frames: [FLACFixture.Frame]
        let totalSamples: Int64
        let streamInfoBlock: Data
        /// The bytes of the PICTURE block's body, when there is one.
        let pictureBody: Range<Int>?
        /// The bytes of the ID3v2 tag's body, when there is one.
        let id3Body: Range<Int>?
        /// Where the false header starts, when there is one.
        let falseHeaderOffset: Int?
        /// The length of each frame's header, in the order of `frames`.
        let headerLengths: [Int]
        let silentFrames: Set<Int>
        /// The bytes after the last frame, when there are any.
        let trailer: Range<Int>?

        /// Where the left channel's verbatim samples of a frame start (after the header and
        /// the subframe's one-byte header); nil for a silent frame.
        func leftSamplesOffset(of index: Int) -> Int? {
            silentFrames.contains(index) ? nil : frames[index].offset + headerLengths[index] + 1
        }
    }

    /// Sample `n` of the writer's files: the left channel is the position's low 16 bits, the
    /// right one another function of it.
    static func sample(_ n: Int64) -> (left: Int16, right: Int16) {
        (Int16(truncatingIfNeeded: n), Int16(truncatingIfNeeded: n &* 31 &+ 7))
    }

    /// Block sizes that vary, from a seeded generator: 16 to 4608, a few of them 256 or less.
    static func varyingBlockSizes(count: Int, seed: UInt64 = 7) -> [Int] {
        // The package's own SplitMix64, whose output depends only on the seed.
        var generator = SeededGenerator(seed: seed)
        return (0..<count).map { index -> Int in
            switch index % 5 {
            case 0: return 4608
            case 1: return 16 + generator.index(below: 241)
            case 2: return 1152
            default: return 257 + generator.index(below: 4344)
            }
        }
    }

    static func make(_ options: Options) -> File {
        precondition(!options.blockSizes.isEmpty)
        let sizes = options.blockSizes
        let total = Int64(sizes.reduce(0, +))
        let maxBlock = sizes.max() ?? 0
        let minBlock = sizes.count > 1 ? (sizes.dropLast().min() ?? maxBlock) : maxBlock

        var frameBytes: [[UInt8]] = []
        var headerLengths: [Int] = []
        var falseHeaderWithinFrame: Int?
        var pcm: [UInt8] = []
        pcm.reserveCapacity(Int(total) * 4)
        var first: Int64 = 0
        for (index, size) in sizes.enumerated() {
            let number = options.isVariableBlockSize ? UInt64(first) : UInt64(index)
            let header = frameHeader(
                number: number, blockSize: size, sampleRate: options.sampleRate,
                isVariableBlockSize: options.isVariableBlockSize,
                blockSizeForm: options.blockSizeForms[index % options.blockSizeForms.count],
                rateForm: options.rateForms[index % options.rateForms.count])
            if options.silentFrames.contains(index) {
                // Constant subframes of 0: a header byte and one 16 bit sample each.
                var frame = header
                frame += [0x00, 0, 0, 0x00, 0, 0]
                let crc = crc16(frame)
                frame += [UInt8(crc >> 8), UInt8(crc & 0xFF)]
                frameBytes.append(frame)
                headerLengths.append(header.count)
                pcm += [UInt8](repeating: 0, count: size * 4)
                first += Int64(size)
                continue
            }
            // Filled through buffer pointers: appending byte by byte is slow in Debug.
            var left = [UInt8](repeating: 0, count: size * 2)
            var right = [UInt8](repeating: 0, count: size * 2)
            left.withUnsafeMutableBufferPointer { left in
                right.withUnsafeMutableBufferPointer { right in
                    for i in 0..<size {
                        let value = sample(first + Int64(i))
                        let l = UInt16(bitPattern: value.left)
                        let r = UInt16(bitPattern: value.right)
                        left[2 * i] = UInt8(l >> 8)
                        left[2 * i + 1] = UInt8(l & 0xFF)
                        right[2 * i] = UInt8(r >> 8)
                        right[2 * i + 1] = UInt8(r & 0xFF)
                    }
                }
            }
            if options.falseHeaderInFrame == index {
                // Claims to be a frame that starts a third into this one and ends where the
                // next one starts: the most convincing lie a header can tell here.
                let skipped = size / 3
                var number = options.isVariableBlockSize ? UInt64(first) + UInt64(skipped) : UInt64(index)
                var claimedSize = options.isVariableBlockSize ? size - skipped : size
                if options.falseHeaderSplitsFrame {
                    number = options.isVariableBlockSize ? UInt64(first) + UInt64(size) : UInt64(index + 1)
                    claimedSize = size
                }
                let lie = frameHeader(
                    number: number, blockSize: claimedSize, sampleRate: options.sampleRate,
                    isVariableBlockSize: options.isVariableBlockSize, blockSizeForm: .twoBytes, rateForm: .table)
                let at = 2 * (size / 3)
                precondition(at + lie.count <= left.count, "the frame is too short for a false header")
                left.replaceSubrange(at..<at + lie.count, with: lie)
                if options.falseHeaderSplitsFrame {
                    // A CRC followed by itself gives 0 (no final XOR).
                    let crc = crc16(header + [0x02] + Array(left[0..<at - 2]))
                    left[at - 2] = UInt8(crc >> 8)
                    left[at - 1] = UInt8(crc & 0xFF)
                }
                falseHeaderWithinFrame = header.count + 1 + at
            }
            // The MD5 is over the samples as written (the false header changed some), little
            // endian, left and right in turn.
            var interleaved = [UInt8](repeating: 0, count: size * 4)
            interleaved.withUnsafeMutableBufferPointer { out in
                left.withUnsafeBufferPointer { left in
                    right.withUnsafeBufferPointer { right in
                        for i in 0..<size {
                            out[4 * i] = left[2 * i + 1]
                            out[4 * i + 1] = left[2 * i]
                            out[4 * i + 2] = right[2 * i + 1]
                            out[4 * i + 3] = right[2 * i]
                        }
                    }
                }
            }
            pcm += interleaved
            var frame = header
            frame.append(0x02)  // verbatim subframe, no wasted bits
            frame += left
            frame.append(0x02)
            frame += right
            let crc = crc16(frame)
            frame += [UInt8(crc >> 8), UInt8(crc & 0xFF)]
            frameBytes.append(frame)
            headerLengths.append(header.count)
            first += Int64(size)
        }

        let lengths = frameBytes.map(\.count)
        let info = streamInfoBlock(
            minBlockSize: options.streamInfoBlockSizes?.lowerBound ?? minBlock,
            maxBlockSize: options.streamInfoBlockSizes?.upperBound ?? maxBlock,
            minFrameSize: options.writesFrameSizes ? lengths.min() ?? 0 : 0,
            maxFrameSize: options.writesFrameSizes ? lengths.max() ?? 0 : 0,
            sampleRate: options.sampleRate, channels: 2, bitsPerSample: 16,
            totalSamples: options.writesTotalSamples ? total : 0,
            md5: Data(Insecure.MD5.hash(data: Data(pcm))))

        var data = Data()
        var id3Body: Range<Int>?
        if options.id3BodyLength > 0 {
            let size = options.id3BodyLength
            let flags: UInt8 = options.id3HasFooter ? 0x10 : 0
            data.append(contentsOf: Array("ID3".utf8))
            data.append(contentsOf: [4, 0, flags])
            data.append(contentsOf: synchsafe(size))
            var body = [UInt8](repeating: 0, count: size)
            // A marker inside the tag, which a walk that reads the tag's body could take for the start.
            let marker = Array("fLaC".utf8)
            if size >= 8 { body.replaceSubrange(2..<6, with: marker) }
            id3Body = data.count..<data.count + size
            data.append(contentsOf: body)
            if options.id3HasFooter {
                data.append(contentsOf: Array("3DI".utf8))
                data.append(contentsOf: [4, 0, 0x10])
                data.append(contentsOf: synchsafe(size))
            }
        }
        data.append(contentsOf: Array("fLaC".utf8))
        var blocks: [(type: UInt8, body: Data)] = [(0, info)]
        var pictureIndex: Int?
        if options.pictureLength > 0 {
            // A body of sync codes: a walk that looked at it would find "frames" in it. Built
            // from a 4 kB unit (a byte loop over megabytes is slow in Debug).
            let unit = Data([UInt8](repeating: 0, count: 2048).flatMap { _ in [UInt8(0xFF), 0xF8] })
            var body = Data(capacity: options.pictureLength)
            while body.count + unit.count <= options.pictureLength { body.append(unit) }
            body.append(unit.prefix(options.pictureLength - body.count))
            pictureIndex = blocks.count
            blocks.append((6, body))
        }
        if options.paddingLength > 0 {
            blocks.append((1, Data(count: options.paddingLength)))
        }
        var pictureBody: Range<Int>?
        for (index, block) in blocks.enumerated() {
            let isLast = index == blocks.count - 1
            let length = block.body.count
            let head: UInt8 = (isLast ? 0x80 : 0) | block.type
            data.append(contentsOf: [
                head,
                UInt8(truncatingIfNeeded: length >> 16), UInt8(truncatingIfNeeded: length >> 8), UInt8(truncatingIfNeeded: length),
            ])
            if index == pictureIndex { pictureBody = data.count..<data.count + length }
            data.append(block.body)
        }

        let audioStart = data.count
        var frames: [FLACFixture.Frame] = []
        var falseHeaderOffset: Int?
        first = 0
        for (index, bytes) in frameBytes.enumerated() {
            if let within = falseHeaderWithinFrame, options.falseHeaderInFrame == index {
                falseHeaderOffset = data.count + within
            }
            frames.append(FLACFixture.Frame(offset: data.count, length: bytes.count, firstSample: first, blockSize: sizes[index]))
            data.append(contentsOf: bytes)
            first += Int64(sizes[index])
        }
        var trailer: Range<Int>?
        if let kind = options.trailer {
            let start = data.count
            data.append(contentsOf: trailerBytes(kind))
            trailer = start..<data.count
        }
        return File(
            data: data, audioStart: audioStart, frames: frames, totalSamples: total, streamInfoBlock: info,
            pictureBody: pictureBody, id3Body: id3Body, falseHeaderOffset: falseHeaderOffset, headerLengths: headerLengths,
            silentFrames: options.silentFrames, trailer: trailer)
    }

    /// About 2,000 frames of 192 samples, the first third of them silent: a file whose bytes
    /// per sample are far from even, the way a song with a quiet start is.
    /// Fixed frames of `blockSize` (the last `last`) whose STREAMINFO says only 16 to 65535, the
    /// block size given in every header form in turn: the first frame's in 8 bits when it is
    /// 256 or less, else in 16.
    static func fixedFileWithBounds(blockSize: Int = 1152, last: Int = 500, writesTotalSamples: Bool = true) -> File {
        var options = Options(blockSizes: Array(repeating: blockSize, count: 60) + [last])
        options.isVariableBlockSize = false
        options.streamInfoBlockSizes = 16...65535
        options.blockSizeForms = [.byte, .table, .twoBytes]
        options.writesTotalSamples = writesTotalSamples
        return make(options)
    }

    static func unevenFile(isVariableBlockSize: Bool = false, writesTotalSamples: Bool = true) -> File {
        var options = Options(blockSizes: Array(repeating: 192, count: 2000))
        options.isVariableBlockSize = isVariableBlockSize
        options.writesTotalSamples = writesTotalSamples
        options.silentFrames = Set(0..<667)
        return make(options)
    }

    /// 2,000 frames of 192 samples in silent and loud sections of 1 to 50 frames each, of
    /// seeded lengths: bytes per sample that change all the time, the hardest case for a seek.
    static func sectionsFile(seed: UInt64 = 12, writesTotalSamples: Bool = true) -> File {
        var options = Options(blockSizes: Array(repeating: 192, count: 2000))
        options.isVariableBlockSize = false
        options.writesTotalSamples = writesTotalSamples
        options.silentFrames = sections(count: 2000, longest: 50, seed: seed)
        return make(options)
    }

    /// The silent frames of `sectionsFile`: whether the first section is silent, then each
    /// section's length, from the package's seeded generator.
    static func sections(count: Int, longest: Int, seed: UInt64) -> Set<Int> {
        var generator = SeededGenerator(seed: seed)
        var silent = Set<Int>()
        var isSilent = generator.index(below: 2) == 0
        var index = 0
        while index < count {
            let length = 1 + generator.index(below: longest)
            if isSilent { silent.formUnion(index..<min(count, index + length)) }
            index += length
            isSilent.toggle()
        }
        return silent
    }

    /// `data` with STREAMINFO's total set to `total` (0: unknown). STREAMINFO is at byte 8,
    /// as in every file without an ID3v2 tag; the total is the low 4 bits of its byte 13 and
    /// its bytes 14 to 17. The MD5 is left as it was.
    static func settingTotal(_ data: Data, to total: Int64) -> Data {
        var data = data
        let at = data.startIndex + 8
        data[at + 13] = data[at + 13] & 0xF0 | UInt8(truncatingIfNeeded: total >> 32) & 0x0F
        for index in 0..<4 { data[at + 14 + index] = UInt8(truncatingIfNeeded: total >> (24 - 8 * index)) }
        return data
    }

    /// The trailers the reader knows, for the tests of reading on to them and seeking before them.
    static let trailers: [Trailer] = [.id3v1, .apeWithHeader(items: 40), .apeFooterOnly(items: 40), .apeWithHeader(items: 3000)]

    /// Eight frames of 4096 and one of 1500, fixed blocking, with `trailer` after the last
    /// frame; built once for each trailer of `trailers` and both totals.
    static func trailerFile(_ trailer: Trailer, writesTotalSamples: Bool) -> File {
        if let file = trailerFiles[TrailerKey(trailer: trailer, writesTotalSamples: writesTotalSamples)] { return file }
        return makeTrailerFile(trailer, writesTotalSamples: writesTotalSamples)
    }

    private struct TrailerKey: Hashable, Sendable {
        let trailer: Trailer
        let writesTotalSamples: Bool
    }

    private static let trailerFiles: [TrailerKey: File] = {
        var files: [TrailerKey: File] = [:]
        for trailer in FLACTestFiles.trailers {
            for total in [true, false] {
                files[TrailerKey(trailer: trailer, writesTotalSamples: total)] = FLACTestFiles.makeTrailerFile(trailer, writesTotalSamples: total)
            }
        }
        return files
    }()

    private static func makeTrailerFile(_ trailer: Trailer, writesTotalSamples: Bool) -> File {
        var options = Options(blockSizes: Array(repeating: 4096, count: 8) + [1500])
        options.isVariableBlockSize = false
        options.writesTotalSamples = writesTotalSamples
        options.trailer = trailer
        return make(options)
    }

    // MARK: - Pieces

    static func trailerBytes(_ trailer: Trailer) -> [UInt8] {
        switch trailer {
        case .id3v1:
            return Array("TAG".utf8) + [UInt8](repeating: 0x20, count: 125)
        case .apeWithHeader(let items):
            return apeTagPart(items: items, flags: 0xA000_0000) + apeItems(items) + apeTagPart(items: items, flags: 0x8000_0000)
        case .apeFooterOnly(let items):
            return apeItems(items) + apeTagPart(items: items, flags: 0)
        }
    }

    /// An APEv2 header or footer: "APETAGEX", version 2000, the size of the items and the
    /// footer, one item, the flags (bit 31: there is a header, bit 29: this is the header).
    /// `size` replaces the right size, for the tests of a wrong one.
    static func apeTagPart(items: Int, flags: UInt32, size: Int? = nil) -> [UInt8] {
        var bytes = Array("APETAGEX".utf8)
        for value in [UInt32(2000), UInt32(size ?? items + 32), 1, flags] {
            bytes += (0..<4).map { UInt8(truncatingIfNeeded: value >> (8 * UInt32($0))) }
        }
        return bytes + [UInt8](repeating: 0, count: 8)
    }

    /// Item bytes full of sync codes, which a reader that looked into them would take for frames.
    static func apeItems(_ count: Int) -> [UInt8] {
        (0..<count).map { $0 % 2 == 0 ? 0xFF : 0xF8 }
    }

    /// A frame header, CRC-8 included: 16 bit stereo, the channels coded independently.
    static func frameHeader(
        number: UInt64, blockSize: Int, sampleRate: Int, isVariableBlockSize: Bool,
        blockSizeForm: BlockSizeForm = .table, rateForm: RateForm = .table
    ) -> [UInt8] {
        let blockCode: UInt8
        var blockExtra: [UInt8] = []
        let tableCode: UInt8? = switch blockSize {
        case 192: 1
        case 576: 2
        case 1152: 3
        case 2304: 4
        case 4608: 5
        case 256: 8
        case 512: 9
        case 1024: 10
        case 2048: 11
        case 4096: 12
        case 8192: 13
        case 16384: 14
        case 32768: 15
        default: nil
        }
        switch blockSizeForm {
        case .table where tableCode != nil:
            blockCode = tableCode ?? 0
        case .byte where blockSize <= 256, .table where blockSize <= 256:
            blockCode = 6
            blockExtra = [UInt8(blockSize - 1)]
        default:
            blockCode = 7
            blockExtra = [UInt8((blockSize - 1) >> 8), UInt8((blockSize - 1) & 0xFF)]
        }

        let rateTable: [Int: UInt8] = [
            88_200: 1, 176_400: 2, 192_000: 3, 8_000: 4, 16_000: 5, 22_050: 6,
            24_000: 7, 32_000: 8, 44_100: 9, 48_000: 10, 96_000: 11,
        ]
        let rateCode: UInt8
        var rateExtra: [UInt8] = []
        switch rateForm {
        case .table where rateTable[sampleRate] != nil:
            rateCode = rateTable[sampleRate] ?? 0
        case .streamInfo:
            rateCode = 0
        case .kilohertz where sampleRate % 1000 == 0 && sampleRate / 1000 <= 255:
            rateCode = 12
            rateExtra = [UInt8(sampleRate / 1000)]
        case .hertz where sampleRate <= 0xFFFF, .table where sampleRate <= 0xFFFF, .kilohertz where sampleRate <= 0xFFFF:
            rateCode = 13
            rateExtra = [UInt8(sampleRate >> 8), UInt8(sampleRate & 0xFF)]
        default:
            precondition(sampleRate % 10 == 0 && sampleRate / 10 <= 0xFFFF, "no form left for this sample rate")
            rateCode = 14
            rateExtra = [UInt8((sampleRate / 10) >> 8), UInt8((sampleRate / 10) & 0xFF)]
        }

        var header: [UInt8] = [0xFF, isVariableBlockSize ? 0xF9 : 0xF8, blockCode << 4 | rateCode, 0x01 << 4 | 0x04 << 1]
        header += codedNumber(number)
        header += blockExtra
        header += rateExtra
        header.append(crc8(header))
        return header
    }

    /// The 34 bytes of STREAMINFO.
    static func streamInfoBlock(
        minBlockSize: Int, maxBlockSize: Int, minFrameSize: Int, maxFrameSize: Int,
        sampleRate: Int, channels: Int, bitsPerSample: Int, totalSamples: Int64, md5: Data = Data(count: 16)
    ) -> Data {
        var bytes: [UInt8] = [
            UInt8(minBlockSize >> 8), UInt8(minBlockSize & 0xFF), UInt8(maxBlockSize >> 8), UInt8(maxBlockSize & 0xFF),
            UInt8(minFrameSize >> 16), UInt8((minFrameSize >> 8) & 0xFF), UInt8(minFrameSize & 0xFF),
            UInt8(maxFrameSize >> 16), UInt8((maxFrameSize >> 8) & 0xFF), UInt8(maxFrameSize & 0xFF),
        ]
        let packed = UInt64(sampleRate) << 44 | UInt64(channels - 1) << 41 | UInt64(bitsPerSample - 1) << 36 | UInt64(totalSamples)
        for shift in stride(from: 56, through: 0, by: -8) { bytes.append(UInt8(truncatingIfNeeded: packed >> UInt64(shift))) }
        bytes += [UInt8](md5.prefix(16))
        return Data(bytes)
    }

    /// The frame or sample number coded like UTF-8, extended to 7 bytes (36 bits).
    static func codedNumber(_ value: UInt64) -> [UInt8] {
        if value < 0x80 { return [UInt8(value)] }
        var extra = 1
        while extra < 6, value >= UInt64(1) << UInt64(6 * extra + 6 - extra) { extra += 1 }
        let lead = UInt8(truncatingIfNeeded: 0xFF << (7 - extra)) | UInt8(truncatingIfNeeded: value >> UInt64(6 * extra)) & (0x3F >> UInt8(extra))
        return [lead] + (0..<extra).map { i in 0x80 | UInt8(truncatingIfNeeded: value >> UInt64(6 * (extra - 1 - i))) & 0x3F }
    }

    /// CRC-8, polynomial 0x07, bit by bit.
    static func crc8(_ bytes: [UInt8]) -> UInt8 {
        var crc: UInt8 = 0
        for byte in bytes {
            crc ^= byte
            for _ in 0..<8 { crc = crc & 0x80 != 0 ? (crc << 1) ^ 0x07 : crc << 1 }
        }
        return crc
    }

    /// CRC-16, polynomial 0x8005.
    static func crc16(_ bytes: [UInt8]) -> UInt16 {
        crc16ByByte.withUnsafeBufferPointer { table in
            bytes.withUnsafeBufferPointer { bytes in
                var crc: UInt16 = 0
                for byte in bytes { crc = (crc << 8) ^ table[Int((crc >> 8) ^ UInt16(byte))] }
                return crc
            }
        }
    }

    /// The CRC-16 of each byte value, computed bit by bit (a table only so that the writer's
    /// files of a megabyte stay fast).
    private static let crc16ByByte: [UInt16] = (0..<256).map { value in
        var crc = UInt16(value) << 8
        for _ in 0..<8 { crc = crc & 0x8000 != 0 ? (crc << 1) ^ 0x8005 : crc << 1 }
        return crc
    }

    private static func synchsafe(_ value: Int) -> [UInt8] {
        [21, 14, 7, 0].map { UInt8((value >> $0) & 0x7F) }
    }
}

/// Drives the reader's three parts over a file in memory the way a caller with a fetcher
/// would, counting what was asked for. Every buffer handed over is a slice of the file's
/// `Data`, so the reader never sees one that starts at index 0 unless the file does.
enum FLACReaderDriver {
    struct Walk {
        var step: FLACHeaderWalk.Step
        var requests: [Range<Int64>]
        var layout: FLACLayout? {
            if case .done(let layout) = step { return layout }
            return nil
        }
    }

    /// Walks the header of `data`, giving each request at most `chunk` bytes of what it asked
    /// for (the whole request when nil).
    static func walk(_ data: Data, readAhead: Int = FLACHeaderWalk.defaultReadAhead, chunk: Int? = nil) -> Walk {
        var walk = FLACHeaderWalk(fileLength: Int64(data.count), readAhead: readAhead)
        return finish(&walk, data, chunk: chunk)
    }

    static func finish(_ walk: inout FLACHeaderWalk, _ data: Data, chunk: Int? = nil) -> Walk {
        var requests: [Range<Int64>] = []
        var step = walk.step
        while case .need(let range) = step, requests.count < 100_000 {
            requests.append(range)
            let lower = Int(range.lowerBound)
            var upper = min(Int(range.upperBound), data.count)
            if let chunk { upper = min(upper, lower + chunk) }
            guard lower < upper else { break }
            step = walk.feed(slice(data, lower..<upper), at: range.lowerBound)
        }
        return Walk(step: step, requests: requests)
    }

    struct Run {
        var frames: [FLACFrame] = []
        /// The step that ended the run: `.endOfStream`, `.failed`, or `.needsBytes` when it got stuck.
        var end: FLACFrameReader.Step?
        var calls = 0
    }

    /// Reads frames from a reader until it ends or `limit` frames are out. The bytes arrive
    /// `chunk` at a time, as a cache that keeps what the reader still needs and grows.
    static func read(_ reader: FLACFrameReader, _ data: Data, chunk: Int = 1 << 20, limit: Int = .max) -> Run {
        var reader = reader
        var run = Run()
        let fileLength = data.count
        var cacheStart = 0
        var cacheEnd = 0
        while run.calls < 1_000_000 {
            run.calls += 1
            let step = reader.next(in: slice(data, cacheStart..<cacheEnd), at: Int64(cacheStart))
            switch step {
            case .frame(let frame):
                run.frames.append(frame)
                if run.frames.count >= limit { return run }
            case .needsBytes(let range):
                let lower = Int(range.lowerBound)
                guard lower >= 0, lower < fileLength else {
                    run.end = step
                    return run
                }
                let previous = (cacheStart, cacheEnd)
                if lower < cacheStart || lower > cacheEnd {
                    cacheStart = lower
                    cacheEnd = lower
                } else {
                    cacheStart = lower
                }
                cacheEnd = min(fileLength, max(cacheEnd, lower) + chunk)
                if (cacheStart, cacheEnd) == previous || cacheEnd <= lower {
                    run.end = step
                    return run
                }
            case .endOfStream, .failed:
                run.end = step
                return run
            }
        }
        return run
    }

    struct Seek {
        var step: FLACSeek.Step
        /// Every range the seek asked for, the rest of one handed over in part included.
        var fetches: [Range<Int64>]
        /// The fetches the seek counted (`FLACSeek.fetches`): asking for the rest isn't one.
        var counted = 0
        /// Where the seek's last read began, if it came to one.
        var lastRead: FLACSeek.LastRead?
        var bytes: Int { fetches.reduce(0) { $0 + Int($1.upperBound - $1.lowerBound) } }
        var landing: FLACSeek.Landing? {
            if case .done(let landing) = step { return landing }
            return nil
        }
    }

    /// Seeks, each fetch answered with exactly the bytes it asked for, or with at most `part`
    /// bytes of them at a time.
    static func seek(_ data: Data, layout: FLACLayout, to target: Int64, part: Int? = nil) -> Seek {
        var seek = FLACSeek(target: target, layout: layout)
        var fetches: [Range<Int64>] = []
        var step = seek.step
        while case .fetch(let range) = step, fetches.count < 10_000 {
            fetches.append(range)
            let lower = Int(range.lowerBound)
            var upper = min(Int(range.upperBound), data.count)
            if let part { upper = min(upper, lower + part) }
            guard lower >= 0, lower < upper else { break }
            step = seek.feed(slice(data, lower..<upper), at: range.lowerBound)
        }
        return Seek(step: step, fetches: fetches, counted: seek.fetches, lastRead: seek.lastRead)
    }

    /// The file's bytes `range` (file offsets), as a slice of `data`.
    static func slice(_ data: Data, _ range: Range<Int>) -> Data {
        let lower = max(0, min(range.lowerBound, data.count))
        let upper = max(lower, min(range.upperBound, data.count))
        return data[data.startIndex + lower..<data.startIndex + upper]
    }
}

extension FLACFixture.Frame {
    /// The same frame as the reader gives it out.
    var readerFrame: FLACFrame {
        FLACFrame(offset: Int64(offset), length: length, firstSample: firstSample, blockSize: blockSize)
    }
}

extension FLACFixture {
    /// The reference file `name`, loaded once for all the reader's tests: `load` also computes
    /// every sample, which costs more in Debug than most of these tests.
    static func shared(_ name: String) throws -> FLACFixture {
        guard let result = FLACSharedFixtures.loaded[name] else { return try load(name) }
        return try result.get()
    }
}

private enum FLACSharedFixtures {
    static let loaded: [String: Result<FLACFixture, any Error>] = Dictionary(
        uniqueKeysWithValues: FLACFixture.allNames.map { name in (name, Result { try FLACFixture.load(name) }) })
}
