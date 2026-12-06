import Foundation

/// The two checksums of a FLAC frame (RFC 9639 § 9.1.8 and § 9.3): CRC-8 over the header,
/// CRC-16 over the whole frame. Both start at 0, run most significant bit first and have no
/// final XOR, so the CRC-16 over a frame including its own two checksum bytes is 0.
enum FLACChecksum {
    static let crc8Table: [UInt8] = (0..<256).map { index in
        var crc = UInt8(index)
        for _ in 0..<8 { crc = crc & 0x80 != 0 ? (crc << 1) ^ 0x07 : crc << 1 }
        return crc
    }

    static let crc16Table: [UInt16] = (0..<256).map { index in
        var crc = UInt16(index) << 8
        for _ in 0..<8 { crc = crc & 0x8000 != 0 ? (crc << 1) ^ 0x8005 : crc << 1 }
        return crc
    }

    static func crc8(_ bytes: UnsafeBufferPointer<UInt8>, _ range: Range<Int>) -> UInt8 {
        let table = crc8Table
        var crc: UInt8 = 0
        for index in range { crc = table[Int(crc ^ bytes[index])] }
        return crc
    }

    static func crc16(_ bytes: UnsafeBufferPointer<UInt8>, _ range: Range<Int>, from start: UInt16 = 0) -> UInt16 {
        let table = crc16Table
        var crc = start
        for index in range { crc = (crc << 8) ^ table[Int((crc >> 8) ^ UInt16(bytes[index]))] }
        return crc
    }
}

/// A frame header (RFC 9639 § 9.1), parsed and checked against the stream it belongs to.
struct FLACFrameHeader: Equatable, Sendable {
    /// The longest a header can be: sync and codes (4), the coded number (7), an uncommon block
    /// size (2), an uncommon sample rate (2), CRC-8 (1).
    static let maximumLength = 16

    /// Its bytes, CRC-8 included.
    let length: Int
    let blockSize: Int
    let firstSample: Int64
    let isVariableBlockSize: Bool

    enum Parse: Equatable, Sendable {
        case header(FLACFrameHeader)
        /// Not a header of this stream.
        case invalid
        /// The bytes end before it can be told.
        case needsMore
    }

    /// A header's own fields, before its first sample is worked out: the walk reads the first
    /// frame's block size this way, before there is a layout.
    struct Fields: Equatable, Sendable {
        let length: Int
        let blockSize: Int
        /// The coded number: the first sample (variable blocking) or the frame number (fixed).
        let number: UInt64
    }

    enum FieldsParse: Equatable, Sendable {
        case fields(Fields)
        case invalid
        case needsMore
    }

    static let sampleRates = [0, 88_200, 176_400, 192_000, 8_000, 16_000, 22_050, 24_000, 32_000, 44_100, 48_000, 96_000]
    static let sampleSizes = [0, 8, 12, 0, 16, 20, 24, 32]
    /// The smallest number each length of the coded number may hold; anything smaller is
    /// coded overlong and refused.
    static let smallestCodedNumbers: [UInt64] = [0, 0x80, 0x800, 0x1_0000, 0x20_0000, 0x400_0000, 0x8000_0000]

    /// Parses the header that starts at `bytes[start]`. `isFinal` says the bytes end where the
    /// file ends, so running out means "not a header" rather than "need more". Every value the
    /// header states has to agree with the stream: sample rate, channel count, bit depth, a
    /// block size no larger than STREAMINFO's largest, the stream's blocking strategy, and an
    /// end no later than STREAMINFO's total when that is known.
    ///
    /// A fixed-blocking frame's first sample is its frame number times the stream's block size
    /// (`layout.fixedBlockSize`), not STREAMINFO's largest block, which is only a bound.
    static func parse(_ bytes: UnsafeBufferPointer<UInt8>, at start: Int, isFinal: Bool, layout: FLACLayout) -> Parse {
        let fields: Fields
        switch parseFields(bytes, at: start, isFinal: isFinal, streamInfo: layout.streamInfo, isVariableBlockSize: layout.isVariableBlockSize) {
        case .fields(let parsed): fields = parsed
        case .invalid: return .invalid
        case .needsMore: return .needsMore
        }
        let isVariable = layout.isVariableBlockSize
        let firstSample = isVariable ? Int64(fields.number) : Int64(fields.number) * Int64(layout.fixedBlockSize)
        let total = layout.streamInfo.totalSamples
        guard total == 0 || firstSample + Int64(fields.blockSize) <= total else { return .invalid }
        return .header(FLACFrameHeader(length: fields.length, blockSize: fields.blockSize, firstSample: firstSample, isVariableBlockSize: isVariable))
    }

    /// The header's fields as they are, with every check of `parse` but the one against the
    /// total (which needs the first sample).
    static func parseFields(
        _ bytes: UnsafeBufferPointer<UInt8>, at start: Int, isFinal: Bool, streamInfo info: FLACStreamInfo, isVariableBlockSize: Bool
    ) -> FieldsParse {
        let short: FieldsParse = isFinal ? .invalid : .needsMore
        guard start >= 0 else { return .invalid }
        func byte(_ index: Int) -> UInt8? { index < bytes.count ? bytes[index] : nil }

        guard let b0 = byte(start) else { return short }
        guard b0 == 0xFF else { return .invalid }
        guard let b1 = byte(start + 1) else { return short }
        // 14 sync bits, then a reserved 0 bit, then the blocking strategy.
        guard b1 & 0xFE == 0xF8 else { return .invalid }
        let isVariable = b1 & 0x01 == 1
        guard isVariable == isVariableBlockSize else { return .invalid }
        guard let b2 = byte(start + 2) else { return short }
        let blockCode = Int(b2 >> 4)
        let rateCode = Int(b2 & 0x0F)
        guard blockCode != 0, rateCode != 0x0F else { return .invalid }
        guard let b3 = byte(start + 3) else { return short }
        let channelCode = Int(b3 >> 4)
        let sizeCode = Int(b3 >> 1) & 0x07
        // Channel assignments 11 to 15, sample size 3 and the last bit are reserved.
        guard channelCode <= 10, sizeCode != 3, b3 & 0x01 == 0 else { return .invalid }
        guard (channelCode < 8 ? channelCode + 1 : 2) == info.channels else { return .invalid }
        guard sizeCode == 0 || sampleSizes[sizeCode] == info.bitsPerSample else { return .invalid }

        // The frame or sample number, coded like UTF-8 extended to 7 bytes (36 bits).
        var index = start + 4
        guard let lead = byte(index) else { return short }
        let extra: Int
        var number: UInt64
        switch lead {
        case 0x00...0x7F: extra = 0; number = UInt64(lead)
        case 0xC0...0xDF: extra = 1; number = UInt64(lead & 0x1F)
        case 0xE0...0xEF: extra = 2; number = UInt64(lead & 0x0F)
        case 0xF0...0xF7: extra = 3; number = UInt64(lead & 0x07)
        case 0xF8...0xFB: extra = 4; number = UInt64(lead & 0x03)
        case 0xFC...0xFD: extra = 5; number = UInt64(lead & 0x01)
        case 0xFE: extra = 6; number = 0
        default: return .invalid
        }
        if extra > 0 {
            for offset in 1...extra {
                guard let next = byte(index + offset) else { return short }
                guard next & 0xC0 == 0x80 else { return .invalid }
                number = number << 6 | UInt64(next & 0x3F)
            }
        }
        // Refusing an overlong coding is a filter of this reader's beyond RFC 9639, which
        // doesn't forbid it: no encoder writes one, and it turns away more false sync codes.
        guard number >= smallestCodedNumbers[extra] else { return .invalid }
        // A frame number has at most 31 bits.
        guard isVariable || number < 1 << 31 else { return .invalid }
        index += 1 + extra

        let blockSize: Int
        switch blockCode {
        case 1: blockSize = 192
        case 2...5: blockSize = 576 << (blockCode - 2)
        case 6:
            guard let value = byte(index) else { return short }
            blockSize = Int(value) + 1
            index += 1
        case 7:
            guard let high = byte(index), let low = byte(index + 1) else { return short }
            blockSize = (Int(high) << 8 | Int(low)) + 1
            index += 2
        default: blockSize = 256 << (blockCode - 8)
        }

        let sampleRate: Int
        switch rateCode {
        case 0: sampleRate = info.sampleRate
        case 12:
            guard let value = byte(index) else { return short }
            sampleRate = Int(value) * 1000
            index += 1
        case 13, 14:
            guard let high = byte(index), let low = byte(index + 1) else { return short }
            sampleRate = (Int(high) << 8 | Int(low)) * (rateCode == 14 ? 10 : 1)
            index += 2
        default: sampleRate = sampleRates[rateCode]
        }

        guard let checksum = byte(index) else { return short }
        guard FLACChecksum.crc8(bytes, start..<index) == checksum else { return .invalid }
        guard sampleRate == info.sampleRate, blockSize <= info.maxBlockSize else { return .invalid }
        return .fields(Fields(length: index + 1 - start, blockSize: blockSize, number: number))
    }

    /// The same for a whole `Data` (any slice), the header at its first byte.
    static func parse(_ data: Data, isFinal: Bool = true, layout: FLACLayout) -> Parse {
        data.withUnsafeBytes { raw in
            parse(raw.bindMemory(to: UInt8.self), at: 0, isFinal: isFinal, layout: layout)
        }
    }
}
