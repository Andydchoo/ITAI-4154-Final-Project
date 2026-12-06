import Foundation
@testable import JellyfinMusicCore
import Testing

/// Frame headers, finding a frame and reading on. Every expected frame comes from the
/// reference encoder's own analysis (`FLACFixture.frames`) or from the writer's list
/// (`FLACTestFiles`), never from the decoder.
@Suite("FLAC reader: frames")
struct FLACReaderFrameTests {
    /// 30 frames of varying block size, numbered by sample.
    static let variableFile = FLACTestFiles.make(.init(blockSizes: FLACTestFiles.varyingBlockSizes(count: 30)))

    static func layout(of data: Data) throws -> FLACLayout {
        try #require(FLACReaderDriver.walk(data).layout)
    }

    static func readOn(_ data: Data, layout: FLACLayout, chunk: Int = 1 << 20) -> FLACReaderDriver.Run {
        FLACReaderDriver.read(FLACFrameReader(layout: layout, frameAt: layout.audioStart), data, chunk: chunk)
    }

    static func search(_ data: Data, layout: FLACLayout, from offset: Int, limit: Int = 2) -> FLACReaderDriver.Run {
        FLACReaderDriver.read(FLACFrameReader(layout: layout, searchingFrom: Int64(offset)), data, chunk: 4096, limit: limit)
    }

    /// Searching from a frame's first byte, the byte after it, its middle, and the end of the
    /// file: the first frame found and the one after it.
    static func checkFinding(_ data: Data, layout: FLACLayout, frames: [FLACFixture.Frame], sourceLocation: SourceLocation = #_sourceLocation) {
        let expected = frames.map(\.readerFrame)
        for index in findingIndices(frames.count) {
            let frame = frames[index]
            let atStart = search(data, layout: layout, from: frame.offset)
            #expect(atStart.frames == Array(expected[index...].prefix(2)), "from frame \(index)", sourceLocation: sourceLocation)
            for start in [frame.offset + 1, frame.offset + frame.length / 2, frame.offset + frame.length - 1] {
                let run = search(data, layout: layout, from: start)
                #expect(run.frames == Array(expected[(index + 1)...].prefix(2)), "from \(start), inside frame \(index)", sourceLocation: sourceLocation)
                if index == frames.count - 1 {
                    #expect(run.end == .endOfStream, sourceLocation: sourceLocation)
                }
            }
        }
        // Before the audio start, the search starts at it.
        #expect(search(data, layout: layout, from: 0).frames == Array(expected.prefix(2)), sourceLocation: sourceLocation)
        for back in [8, 2, 1, 0, -5] {
            let run = search(data, layout: layout, from: data.count - back)
            #expect(run.frames.isEmpty, "\(back) bytes before the end", sourceLocation: sourceLocation)
            #expect(run.end == .endOfStream, sourceLocation: sourceLocation)
        }
    }

    /// Every frame of a short file; of a long one the first and last three and about a dozen
    /// spread between them.
    static func findingIndices(_ count: Int) -> [Int] {
        guard count > 40 else { return Array(0..<count) }
        let spread = stride(from: 3, to: count - 3, by: max(1, count / 12))
        return Array(Set(Array(0..<3) + Array(spread) + Array(count - 3..<count))).sorted()
    }

    // MARK: - The reference encoder's files

    @Test(arguments: FLACFixture.allNames, [97, 4096, 1 << 20])
    func readsEveryFrameOfTheReferenceFiles(name: String, chunk: Int) throws {
        let fixture = try FLACFixture.shared(name)
        let layout = try Self.layout(of: fixture.data)
        let run = Self.readOn(fixture.data, layout: layout, chunk: chunk)
        #expect(run.frames == fixture.frames.map(\.readerFrame))
        #expect(run.end == .endOfStream)
    }

    /// One byte at a time: any split of the bytes works. From the audio start over the first
    /// frames, from a middle frame across the edges after it, and searching from inside a
    /// frame; a reader that scanned its bytes again on every call would be slow even here.
    @Test(arguments: [FLACFixture.cdName, FLACFixture.smallBlocksName])
    func readsOnOneByteAtATime(name: String) throws {
        let fixture = try FLACFixture.shared(name)
        let layout = try Self.layout(of: fixture.data)
        let expected = fixture.frames.map(\.readerFrame)
        let first = FLACReaderDriver.read(FLACFrameReader(layout: layout, frameAt: layout.audioStart), fixture.data, chunk: 1, limit: 3)
        #expect(first.frames == Array(expected.prefix(3)))
        let middle = fixture.frames.count / 2
        let across = FLACReaderDriver.read(
            FLACFrameReader(layout: layout, frameAt: Int64(fixture.frames[middle].offset)), fixture.data, chunk: 1, limit: 2)
        #expect(across.frames == Array(expected[middle..<middle + 2]))
        let found = FLACReaderDriver.read(
            FLACFrameReader(layout: layout, searchingFrom: Int64(fixture.frames[1].offset + 5)), fixture.data, chunk: 1, limit: 1)
        #expect(found.frames == [expected[2]])
        // The last frame and the end of the file, a byte at a time too.
        let last = fixture.frames.count - 1
        let end = FLACReaderDriver.read(FLACFrameReader(layout: layout, frameAt: Int64(fixture.frames[last - 1].offset)), fixture.data, chunk: 1)
        #expect(end.frames == Array(expected[(last - 1)...]))
        #expect(end.end == .endOfStream)
    }

    @Test func readsFramesFromASliceOfLargerData() throws {
        let fixture = try FLACFixture.shared(FLACFixture.highResolutionName)
        let padded = Data(repeating: 0xFF, count: 7) + fixture.data + Data(repeating: 0xFF, count: 5)
        let file = padded[7..<7 + fixture.data.count]
        let layout = try Self.layout(of: file)
        #expect(Self.readOn(file, layout: layout, chunk: 5000).frames == fixture.frames.map(\.readerFrame))
        #expect(Self.search(file, layout: layout, from: fixture.frames[3].offset + 9, limit: 1).frames == [fixture.frames[4].readerFrame])
    }

    /// The checksums against the reference encoder: the reader's tables and the writer's bit
    /// by bit code both give 0 over every frame (CRC-16) and every header (CRC-8), checksum
    /// included. This is what makes the writer's files a fair test of the reader.
    @Test(arguments: FLACFixture.allNames)
    func parsesEveryFrameHeaderAndChecksum(name: String) throws {
        let fixture = try FLACFixture.shared(name)
        let layout = try Self.layout(of: fixture.data)
        for frame in fixture.frames {
            let bytes = fixture.bytes(of: frame)
            guard case .header(let header) = FLACFrameHeader.parse(bytes, layout: layout) else {
                Issue.record("no header at \(frame.offset)")
                continue
            }
            #expect(header.blockSize == frame.blockSize)
            #expect(header.firstSample == frame.firstSample)
            #expect(!header.isVariableBlockSize)
            // The same header, read from a slice that doesn't start at index 0.
            guard case .header(let fromSlice) = FLACFrameHeader.parse(fixture.data[frame.offset...], layout: layout) else {
                Issue.record("no header in the slice at \(frame.offset)")
                continue
            }
            #expect(fromSlice == header)

            let tableCRC16 = bytes.withUnsafeBytes { FLACChecksum.crc16($0.bindMemory(to: UInt8.self), 0..<bytes.count) }
            #expect(tableCRC16 == 0)
            #expect(FLACTestFiles.crc16([UInt8](bytes)) == 0)
            let head = [UInt8](bytes.prefix(header.length))
            let tableCRC8 = head.withUnsafeBufferPointer { FLACChecksum.crc8($0, 0..<head.count) }
            #expect(tableCRC8 == 0)
            #expect(FLACTestFiles.crc8(head) == 0)
        }
    }

    @Test(arguments: FLACFixture.allNames)
    func findsAFrameFromEveryKindOfStart(name: String) throws {
        let fixture = try FLACFixture.shared(name)
        let layout = try Self.layout(of: fixture.data)
        Self.checkFinding(fixture.data, layout: layout, frames: fixture.frames)
    }

    // MARK: - The writer's files

    @Test func readsAFileOfVaryingBlockSizes() throws {
        let file = Self.variableFile
        let walk = FLACReaderDriver.walk(file.data)
        let layout = try #require(walk.layout)
        #expect(layout.isVariableBlockSize)
        #expect(layout.audioStart == Int64(file.audioStart))
        #expect(layout.streamInfo.totalSamples == file.totalSamples)
        #expect(layout.streamInfo.maxBlockSize == file.frames.map(\.blockSize).max())
        #expect(!layout.streamInfo.hasFixedBlockSize)
        #expect(Set(file.frames.map(\.blockSize)).count > 10)

        for chunk in [333, 1 << 20] {
            let run = Self.readOn(file.data, layout: layout, chunk: chunk)
            #expect(run.frames == file.frames.map(\.readerFrame))
            #expect(run.end == .endOfStream)
        }
        // Each frame is where the samples say: its first left sample is its first position's.
        for (index, frame) in file.frames.enumerated() {
            let at = try #require(file.leftSamplesOffset(of: index))
            let value = Int16(bitPattern: UInt16(file.data[at]) << 8 | UInt16(file.data[at + 1]))
            #expect(value == FLACTestFiles.sample(frame.firstSample).left)
        }
        Self.checkFinding(file.data, layout: layout, frames: file.frames)
    }

    /// Fixed blocks with a STREAMINFO of only bounds (16 to 65535): each frame's first sample is
    /// its number times the first frame's block size, the last, shorter frame's too. Before,
    /// the reader took the largest block and refused every frame after the first.
    @Test(arguments: [97, 4096, 1 << 20])
    func readsEveryFrameOfAFixedStreamWhoseStreamInfoGivesBounds(chunk: Int) throws {
        let fixture = try FLACFixture.shared(FLACFixture.placeholderName)
        let layout = try Self.layout(of: fixture.data)
        #expect(layout.fixedBlockSize == 4096)
        let run = Self.readOn(fixture.data, layout: layout, chunk: chunk)
        #expect(run.frames == fixture.frames.map(\.readerFrame))
        #expect(run.end == .endOfStream)
        #expect(run.frames.last?.firstSample == Int64(5 * 4096))
        #expect(run.frames.last?.blockSize == 1000)

        for (total, blockSize) in [(true, 1152), (false, 1152), (true, 200)] {
            let file = FLACTestFiles.fixedFileWithBounds(blockSize: blockSize, last: blockSize == 200 ? 77 : 500, writesTotalSamples: total)
            let fileLayout = try Self.layout(of: file.data)
            #expect(fileLayout.fixedBlockSize == blockSize)
            let fileRun = Self.readOn(file.data, layout: fileLayout, chunk: chunk)
            #expect(fileRun.frames == file.frames.map(\.readerFrame), "total: \(total), blocks of \(blockSize)")
            #expect(fileRun.end == .endOfStream)
            for (index, frame) in file.frames.enumerated() {
                let at = try #require(file.leftSamplesOffset(of: index))
                let value = Int16(bitPattern: UInt16(file.data[at]) << 8 | UInt16(file.data[at + 1]))
                #expect(value == FLACTestFiles.sample(frame.firstSample).left)
            }
        }
    }

    @Test func findsTheFramesOfAFixedStreamWhoseStreamInfoGivesBounds() throws {
        let fixture = try FLACFixture.shared(FLACFixture.placeholderName)
        Self.checkFinding(fixture.data, layout: try Self.layout(of: fixture.data), frames: fixture.frames)
        let file = FLACTestFiles.fixedFileWithBounds()
        Self.checkFinding(file.data, layout: try Self.layout(of: file.data), frames: file.frames)
    }

    /// The false start inside a frame is still caught when the block size comes from the
    /// first header: the numbers have to follow on.
    @Test func aFalseHeaderSplitsNothingInAFixedStreamWhoseStreamInfoGivesBounds() throws {
        var options = FLACTestFiles.Options(blockSizes: Array(repeating: 1152, count: 12) + [500])
        options.isVariableBlockSize = false
        options.streamInfoBlockSizes = 16...65535
        options.falseHeaderInFrame = 3
        let file = FLACTestFiles.make(options)
        let layout = try Self.layout(of: file.data)
        #expect(layout.fixedBlockSize == 1152)
        let at = try #require(file.falseHeaderOffset)
        guard case .header = FLACFrameHeader.parse(file.data[at...], layout: layout) else {
            Issue.record("the false header isn't one the stream accepts")
            return
        }
        let expected = file.frames.map(\.readerFrame)
        for chunk in [50, 4096, 1 << 20] {
            #expect(Self.readOn(file.data, layout: layout, chunk: chunk).frames == expected)
        }
        for start in [file.frames[3].offset + 1, at - 1, at, at + 1] {
            #expect(Self.search(file.data, layout: layout, from: start).frames == Array(expected[4...].prefix(2)), "from \(start)")
        }
    }

    @Test func readsAFileWithoutFrameSizesOrTotal() throws {
        var options = FLACTestFiles.Options(blockSizes: FLACTestFiles.varyingBlockSizes(count: 12, seed: 3))
        options.writesFrameSizes = false
        options.writesTotalSamples = false
        let file = FLACTestFiles.make(options)
        let layout = try Self.layout(of: file.data)
        #expect(layout.streamInfo.maxFrameSize == 0)
        #expect(layout.streamInfo.totalSamples == 0)
        #expect(layout.maxFrameLength >= file.frames.map(\.length).max() ?? 0)
        #expect(Self.readOn(file.data, layout: layout, chunk: 1000).frames == file.frames.map(\.readerFrame))
        Self.checkFinding(file.data, layout: layout, frames: file.frames)
    }

    /// Block sizes as 8 and 16 bits after the coded number, sample rates in kHz, Hz and tens
    /// of Hz and "from STREAMINFO", the table's codes in between.
    @Test(arguments: [true, false])
    func readsHeadersThatGiveSizeAndRateAtTheirEnd(variable: Bool) throws {
        var options = FLACTestFiles.Options(
            blockSizes: variable
                ? [256, 100, 4000, 192, 1152, 37, 256, 2000, 255, 4608, 16, 300, 64, 1]
                : Array(repeating: 256, count: 20) + [100])
        options.sampleRate = 48_000
        options.isVariableBlockSize = variable
        options.blockSizeForms = [.byte, .twoBytes, .table]
        options.rateForms = [.kilohertz, .hertz, .tensOfHertz, .streamInfo, .table]
        let file = FLACTestFiles.make(options)
        let layout = try Self.layout(of: file.data)
        #expect(layout.isVariableBlockSize == variable)

        let blockCodes = Set(file.frames.map { file.data[$0.offset + 2] >> 4 })
        let rateCodes = Set(file.frames.map { file.data[$0.offset + 2] & 0x0F })
        #expect(blockCodes.isSuperset(of: [6, 7]))
        #expect(rateCodes == [0, 10, 12, 13, 14])

        for frame in file.frames {
            guard case .header(let header) = FLACFrameHeader.parse(file.data[frame.offset...], layout: layout) else {
                Issue.record("no header at \(frame.offset)")
                continue
            }
            #expect(header.blockSize == frame.blockSize)
            #expect(header.firstSample == frame.firstSample)
        }
        #expect(Self.readOn(file.data, layout: layout, chunk: 777).frames == file.frames.map(\.readerFrame))
        Self.checkFinding(file.data, layout: layout, frames: file.frames)
    }

    /// A complete header with a right CRC-8 and a plausible number inside a frame's samples:
    /// the trap the Mac spike fell into. Neither reading on nor searching may take it.
    @Test(arguments: [true, false])
    func aFalseHeaderInsideAFrameSplitsNothing(variable: Bool) throws {
        var options = FLACTestFiles.Options(
            blockSizes: variable ? FLACTestFiles.varyingBlockSizes(count: 12, seed: 11) : Array(repeating: 4096, count: 10) + [1000])
        options.isVariableBlockSize = variable
        options.falseHeaderInFrame = 3
        let file = FLACTestFiles.make(options)
        let layout = try Self.layout(of: file.data)
        let at = try #require(file.falseHeaderOffset)
        let inside = file.frames[3]
        #expect(at > inside.offset && at < inside.offset + inside.length)

        // The trap is real: on its own, the header there is one the stream accepts.
        guard case .header(let lie) = FLACFrameHeader.parse(file.data[at...], layout: layout) else {
            Issue.record("the false header isn't one the stream accepts")
            return
        }
        #expect(lie.firstSample + Int64(lie.blockSize) == inside.firstSample + Int64(inside.blockSize))

        let expected = file.frames.map(\.readerFrame)
        for chunk in [50, 4096, 1 << 20] {
            #expect(Self.readOn(file.data, layout: layout, chunk: chunk).frames == expected)
        }
        for start in [inside.offset + 1, at - 1, at, at + 1] {
            #expect(Self.search(file.data, layout: layout, from: start).frames == Array(expected[4...].prefix(2)), "from \(start)")
        }
        Self.checkFinding(file.data, layout: layout, frames: file.frames)
    }

    // MARK: - Header fields

    /// A stream like the writer's: 16 bit stereo, 44.1 kHz, blocks of up to 4608.
    static func streamLayout(variable: Bool = true, totalSamples: Int64 = 1_000_000, sampleRate: Int = 44_100) throws -> FLACLayout {
        let block = FLACTestFiles.streamInfoBlock(
            minBlockSize: 16, maxBlockSize: 4608, minFrameSize: 0, maxFrameSize: 0,
            sampleRate: sampleRate, channels: 2, bitsPerSample: 16, totalSamples: totalSamples)
        let info = try #require(FLACStreamInfo(block: block))
        return FLACLayout(streamInfo: info, audioStart: 0, fileLength: 1 << 40, isVariableBlockSize: variable)
    }

    static func parse(_ bytes: [UInt8], isFinal: Bool = true, layout: FLACLayout) -> FLACFrameHeader.Parse {
        FLACFrameHeader.parse(Data(bytes), isFinal: isFinal, layout: layout)
    }

    /// The header with its CRC-8 made right again after a change.
    static func resealed(_ bytes: [UInt8]) -> [UInt8] {
        var bytes = bytes
        bytes[bytes.count - 1] = FLACTestFiles.crc8(Array(bytes.dropLast()))
        return bytes
    }

    @Test func readsEveryBlockSizeAndRateForm() throws {
        let layout = try Self.streamLayout()
        let forms: [(FLACTestFiles.BlockSizeForm, [Int])] = [
            (.table, [192, 576, 1152, 2304, 4608, 256, 512, 1024, 2048, 4096]),
            (.byte, [1, 17, 255, 256]),
            (.twoBytes, [1, 300, 4607, 4608]),
        ]
        for (form, sizes) in forms {
            for size in sizes {
                let bytes = FLACTestFiles.frameHeader(number: 1234, blockSize: size, sampleRate: 44_100, isVariableBlockSize: true, blockSizeForm: form)
                guard case .header(let header) = Self.parse(bytes, layout: layout) else {
                    Issue.record("\(form) \(size) refused")
                    continue
                }
                #expect(header.blockSize == size)
                #expect(header.firstSample == 1234)
                #expect(header.length == bytes.count)
            }
        }
        for rate in [44_100, 48_000, 8_000, 96_000] {
            let rateLayout = try Self.streamLayout(sampleRate: rate)
            for form in [FLACTestFiles.RateForm.table, .streamInfo, .kilohertz, .hertz, .tensOfHertz] {
                let bytes = FLACTestFiles.frameHeader(number: 9, blockSize: 4096, sampleRate: rate, isVariableBlockSize: true, rateForm: form)
                guard case .header(let header) = Self.parse(bytes, layout: rateLayout) else {
                    Issue.record("\(rate) as \(form) refused")
                    continue
                }
                #expect(header.length == bytes.count)
            }
        }
    }

    @Test func readsEveryLengthOfTheCodedNumber() throws {
        let layout = try Self.streamLayout(totalSamples: 0)
        let numbers: [UInt64] = [
            0, 0x7F, 0x80, 0x7FF, 0x800, 0xFFFF, 0x1_0000, 0x1F_FFFF, 0x20_0000,
            0x3FF_FFFF, 0x400_0000, 0x7FFF_FFFF, 0x8000_0000, 0xF_FFFF_FFFF,
        ]
        for number in numbers {
            let bytes = FLACTestFiles.frameHeader(number: number, blockSize: 4096, sampleRate: 44_100, isVariableBlockSize: true)
            #expect(bytes.count == 4 + FLACTestFiles.codedNumber(number).count + 1)
            guard case .header(let header) = Self.parse(bytes, layout: layout) else {
                Issue.record("\(number) refused")
                continue
            }
            #expect(header.firstSample == Int64(number))
        }
        #expect(FLACTestFiles.codedNumber(0xF_FFFF_FFFF).count == 7)

        // A frame number (fixed blocking) has at most 31 bits; the first sample is it times the block size.
        let fixed = try Self.streamLayout(variable: false, totalSamples: 0)
        let largest = FLACTestFiles.frameHeader(number: 0x7FFF_FFFF, blockSize: 4608, sampleRate: 44_100, isVariableBlockSize: false)
        guard case .header(let header) = Self.parse(largest, layout: fixed) else {
            Issue.record("the largest frame number refused")
            return
        }
        #expect(header.firstSample == Int64(0x7FFF_FFFF) * 4608)
        let tooLarge = FLACTestFiles.frameHeader(number: 0x8000_0000, blockSize: 4608, sampleRate: 44_100, isVariableBlockSize: false)
        #expect(Self.parse(tooLarge, layout: fixed) == .invalid)
    }

    @Test func refusesHeadersThatDontFitTheStream() throws {
        let layout = try Self.streamLayout()
        let good = FLACTestFiles.frameHeader(number: 5000, blockSize: 4096, sampleRate: 44_100, isVariableBlockSize: true)
        guard case .header = Self.parse(good, layout: layout) else {
            Issue.record("the good header refused")
            return
        }
        #expect(good.count == 4 + 3 + 1)
        func changed(_ index: Int, _ change: (UInt8) -> UInt8) -> [UInt8] {
            var bytes = good
            bytes[index] = change(bytes[index])
            return Self.resealed(bytes)
        }
        var badChecksum = good
        badChecksum[badChecksum.count - 1] ^= 0x01
        let refused: [(String, [UInt8])] = [
            ("sync", changed(0) { _ in 0xFE }),
            ("sync low bits", changed(1) { _ in 0xFD }),
            ("reserved bit", changed(1) { $0 | 0x02 }),
            ("other blocking strategy", changed(1) { $0 & 0xFE }),
            ("block size code 0", changed(2) { $0 & 0x0F }),
            ("sample rate code 15", changed(2) { $0 | 0x0F }),
            ("another sample rate", changed(2) { $0 & 0xF0 | 0x0A }),
            ("block size above the largest", changed(2) { $0 & 0x0F | 0xD0 }),
            ("mono", changed(3) { $0 & 0x0F }),
            ("channel code 11", changed(3) { $0 & 0x0F | 0xB0 }),
            ("channel code 15", changed(3) { $0 & 0x0F | 0xF0 }),
            ("sample size code 3", changed(3) { $0 & 0xF1 | 0x06 }),
            ("24 bit", changed(3) { $0 & 0xF1 | 0x0C }),
            ("reserved last bit", changed(3) { $0 | 0x01 }),
            ("CRC-8", badChecksum),
            ("past the total", FLACTestFiles.frameHeader(number: 999_000, blockSize: 4096, sampleRate: 44_100, isVariableBlockSize: true)),
            ("another rate in kHz", FLACTestFiles.frameHeader(number: 5, blockSize: 4096, sampleRate: 44_000, isVariableBlockSize: true, rateForm: .kilohertz)),
        ]
        for (reason, bytes) in refused {
            #expect(Self.parse(bytes, layout: layout) == .invalid, "\(reason)")
        }

        // The coded number: overlong, a bad continuation byte, a byte that can't lead.
        let codes: [(String, [UInt8])] = [
            ("0 in two bytes", [0xC0, 0x80]),
            ("0x40 in three bytes", [0xE0, 0x81, 0x80]),
            ("0x7FF in three bytes", [0xE0, 0x9F, 0xBF]),
            ("a continuation byte without its high bit", [0xC2, 0x00]),
            ("a continuation byte that leads", [0xC2, 0xC0]),
            ("a continuation byte first", [0x80]),
            ("0xFF first", [0xFF, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80]),
        ]
        for (reason, code) in codes {
            let bytes = Self.resealed(Array(good.prefix(4)) + code + [0])
            #expect(Self.parse(bytes, layout: layout) == .invalid, "\(reason)")
        }
    }

    @Test func saysWhenAHeaderIsCutShort() throws {
        let layout = try Self.streamLayout()
        let bytes = FLACTestFiles.frameHeader(
            number: 60_000, blockSize: 300, sampleRate: 44_100, isVariableBlockSize: true, blockSizeForm: .twoBytes, rateForm: .hertz)
        #expect(bytes.count == 4 + 3 + 2 + 2 + 1)
        for count in 0..<bytes.count {
            let part = Array(bytes.prefix(count))
            #expect(Self.parse(part, isFinal: false, layout: layout) == .needsMore, "\(count) bytes")
            #expect(Self.parse(part, isFinal: true, layout: layout) == .invalid, "\(count) bytes at the end of the file")
        }
        guard case .header(let header) = Self.parse(bytes, isFinal: false, layout: layout) else {
            Issue.record("the whole header refused")
            return
        }
        #expect(header.blockSize == 300)
        #expect(header.firstSample == 60_000)
    }

    // MARK: - Damage

    @Test(arguments: FLACFixture.allNames)
    func aFlippedBitInAFrameIsCaught(name: String) throws {
        let fixture = try FLACFixture.shared(name)
        let layout = try Self.layout(of: fixture.data)
        let frames = fixture.frames
        let expected = frames.map(\.readerFrame)
        for index in [0, frames.count / 2, frames.count - 1] {
            let frame = frames[index]
            // In the body: the frame's CRC-16 catches it.
            var body = fixture.data
            body[frame.offset + frame.length / 2] ^= 0x10
            let run = Self.readOn(body, layout: layout, chunk: 3000)
            #expect(run.frames == Array(expected.prefix(index)), "body of frame \(index)")
            #expect(run.end == .failed(.badFrame(offset: Int64(frame.offset))), "body of frame \(index)")
            // Searching from a later byte gets past it.
            let after = Self.search(body, layout: layout, from: frame.offset + 1, limit: 1)
            #expect(after.frames == Array(expected[(index + 1)...].prefix(1)), "after frame \(index)")

            // In the header: the frame before it can't show that it ends there.
            var header = fixture.data
            header[frame.offset + 2] ^= 0x01
            let broken = Self.readOn(header, layout: layout, chunk: 3000)
            let failing = frames[max(0, index - 1)]
            #expect(broken.frames == Array(expected.prefix(max(0, index - 1))), "header of frame \(index)")
            #expect(broken.end == .failed(.badFrame(offset: Int64(failing.offset))), "header of frame \(index)")
        }
    }

    @Test(arguments: FLACFixture.allNames)
    func aTruncatedFileEndsInAnError(name: String) throws {
        let fixture = try FLACFixture.shared(name)
        let frames = fixture.frames
        let expected = frames.map(\.readerFrame)
        for index in [1, frames.count / 2, frames.count - 1] {
            let frame = frames[index]
            let cuts = index == 1
                ? [frame.offset, frame.offset + 1, frame.offset + 7, frame.offset + frame.length / 2, frame.offset + frame.length - 1]
                : [frame.offset + 1, frame.offset + frame.length / 2, frame.offset + frame.length - 1]
            for cut in cuts {
                let data = fixture.data.prefix(cut)
                let layout = try Self.layout(of: data)
                let run = Self.readOn(data, layout: layout, chunk: 5000)
                #expect(run.frames == Array(expected.prefix(run.frames.count)), "cut at \(cut)")
                #expect(run.frames.count == index || run.frames.count == index - 1, "cut at \(cut): \(run.frames.count) frames")
                guard case .failed = run.end else {
                    Issue.record("cut at \(cut) ended with \(String(describing: run.end))")
                    continue
                }
            }
        }
    }

    /// Bits flipped at random: whatever the reader gives out is a true frame, and it always ends.
    @Test(arguments: FLACFixture.allNames)
    func randomDamageGivesOnlyTrueFrames(name: String) throws {
        let fixture = try FLACFixture.shared(name)
        let layout = try Self.layout(of: fixture.data)
        let truth = Set(fixture.frames.map(\.readerFrame.offset))
        let trueFrames = fixture.frames.map(\.readerFrame)
        var generator = SeededGenerator(seed: 5)
        for trial in 0..<6 {
            var data = fixture.data
            for _ in 0..<3 {
                let at = fixture.audioStart + generator.index(below: data.count - fixture.audioStart)
                data[at] ^= UInt8(1) << UInt8(generator.index(below: 8))
            }
            let start = generator.index(below: data.count)
            for run in [Self.readOn(data, layout: layout, chunk: 4096), Self.search(data, layout: layout, from: start, limit: .max)] {
                #expect(run.frames.allSatisfy { truth.contains($0.offset) && trueFrames.contains($0) }, "trial \(trial)")
                guard case .needsBytes = run.end else { continue }
                Issue.record("trial \(trial) got stuck")
            }
        }
    }

    /// Random bytes, some full of sync codes, behind a real STREAMINFO: no frame, no trap.
    @Test func randomBytesHoldNoFrames() throws {
        let fixture = try FLACFixture.shared(FLACFixture.cdName)
        let info = try Self.layout(of: fixture.data).streamInfo
        var generator = SeededGenerator(seed: 99)
        for trial in 0..<8 {
            let length = 3_000 + generator.index(below: 6_000)
            var bytes = (0..<length).map { _ in UInt8(truncatingIfNeeded: generator.next()) }
            if trial % 2 == 0 {
                for at in stride(from: generator.index(below: 50), to: length - 1, by: 37) {
                    bytes[at] = 0xFF
                    bytes[at + 1] = trial % 4 == 0 ? 0xF8 : 0xF9
                }
            }
            let data = Data(bytes)
            let layout = FLACLayout(streamInfo: info, audioStart: 0, fileLength: Int64(length), isVariableBlockSize: trial % 4 != 0)
            let readOn = Self.readOn(data, layout: layout, chunk: 2000)
            #expect(readOn.frames.isEmpty, "trial \(trial)")
            #expect(readOn.end == .failed(.badFrame(offset: 0)), "trial \(trial)")
            let search = Self.search(data, layout: layout, from: 0, limit: .max)
            #expect(search.frames.isEmpty, "trial \(trial)")
            #expect(search.end == .endOfStream, "trial \(trial)")
        }
    }

    // MARK: - The end of the file and the caller's offsets

    /// The trailers this reader knows after the last frame: ID3v1, APEv2 with a header and
    /// with a footer only. The last frame is given out, then the end, with and without a total.
    @Test(arguments: FLACTestFiles.trailers, [true, false])
    func readsOnToATrailer(trailer: FLACTestFiles.Trailer, total: Bool) throws {
        let file = FLACTestFiles.trailerFile(trailer, writesTotalSamples: total)
        let tag = try #require(file.trailer)
        #expect(tag.lowerBound == file.frames[file.frames.count - 1].offset + file.frames[file.frames.count - 1].length)
        #expect(tag.upperBound == file.data.count)
        let layout = try Self.layout(of: file.data)
        for chunk in [61, 1 << 20] {
            let run = Self.readOn(file.data, layout: layout, chunk: chunk)
            #expect(run.frames == file.frames.map(\.readerFrame), "chunk \(chunk)")
            #expect(run.end == .endOfStream, "chunk \(chunk)")
        }
        // Searching from inside the last frame or the tag finds nothing.
        let last = file.frames[file.frames.count - 1]
        for start in [last.offset + 1, tag.lowerBound, tag.lowerBound + 1, tag.upperBound - 3] {
            let run = Self.search(file.data, layout: layout, from: start)
            #expect(run.frames.isEmpty, "from \(start)")
            #expect(run.end == .endOfStream, "from \(start)")
        }
        #expect(Self.search(file.data, layout: layout, from: last.offset).frames == [last.readerFrame])
    }

    /// Bytes after the last frame that are no known tag: the last frame isn't given out (it
    /// can't be told apart from a frame cut short), and reading fails there. A tag in the
    /// wrong place, or a last frame that doesn't end the stream, is the same.
    static let shortFile: FLACTestFiles.File = {
        var options = FLACTestFiles.Options(blockSizes: Array(repeating: 4096, count: 6) + [900])
        options.isVariableBlockSize = false
        return FLACTestFiles.make(options)
    }()

    @Test(arguments: [1, 3, 50, 127, 128, 129, 200])
    func unknownTrailingBytesEndInAnError(count: Int) throws {
        let file = Self.shortFile
        let last = file.frames[file.frames.count - 1]
        let expected = file.frames.dropLast().map(\.readerFrame)
        // Spaces: no point in them where the CRC-16 comes back to 0.
        var variants: [(String, Data)] = [("spaces", file.data + Data(repeating: 0x20, count: count))]
        if count >= 3, count != 128 {
            variants.append(("a TAG not 128 bytes from the end", file.data + Data("TAG".utf8) + Data(repeating: 0x20, count: count - 3)))
        }
        for (reason, data) in variants {
            let layout = try Self.layout(of: data)
            let run = Self.readOn(data, layout: layout, chunk: 5000)
            #expect(run.frames == expected, "\(reason), \(count) bytes")
            #expect(run.end == .failed(.badFrame(offset: Int64(last.offset))), "\(reason), \(count) bytes")
        }

        // A right ID3v1 tag after a last frame that doesn't end the stream (STREAMINFO says
        // more samples follow): the frame isn't taken for the last.
        if count == 128 {
            var data = file.data + Data(FLACTestFiles.trailerBytes(.id3v1))
            // The total is the low 4 bits of STREAMINFO's byte 13 and its bytes 14 to 17.
            let total = file.totalSamples + 4096
            data[8 + 13] = data[8 + 13] & 0xF0 | UInt8(truncatingIfNeeded: total >> 32) & 0x0F
            for index in 0..<4 { data[8 + 14 + index] = UInt8(truncatingIfNeeded: total >> (24 - 8 * index)) }
            let layout = try Self.layout(of: data)
            #expect(layout.streamInfo.totalSamples == total)
            let run = Self.readOn(data, layout: layout)
            #expect(run.frames == expected)
            #expect(run.end == .failed(.badFrame(offset: Int64(last.offset))))
        }
    }

    /// `shortFile`, with STREAMINFO's total or without it.
    static func shortFileData(total: Bool) -> Data {
        total ? shortFile.data : FLACTestFiles.settingTotal(shortFile.data, to: 0)
    }

    /// Zero bytes after the last frame. From 3 to the largest frame of them the last frame is
    /// given out as it is; 1 or 2 it takes in (the documented limit: accepting them would cut
    /// short a last frame whose own checksum is 0x0000); more than a frame of them, and it
    /// fails. With and without a total.
    @Test(arguments: [true, false])
    func readsOnToZeroBytes(total: Bool) throws {
        let file = Self.shortFile
        let base = Self.shortFileData(total: total)
        let maxFrame = try Self.layout(of: base).maxFrameLength
        let frames = file.frames.map(\.readerFrame)
        let last = frames[frames.count - 1]
        // The writer's last frame doesn't end in a 0 byte (its checksum's low byte), so the
        // zeros start right after it.
        #expect(file.data[file.data.count - 1] != 0)
        for count in [1, 2, 3, 50, maxFrame - 1, maxFrame, maxFrame + 1] {
            let data = base + Data(count: count)
            let layout = try Self.layout(of: data)
            #expect(layout.streamInfo.totalSamples == (total ? file.totalSamples : 0))
            let run = Self.readOn(data, layout: layout)
            switch count {
            case 1, 2:
                let longer = FLACFrame(offset: last.offset, length: last.length + count, firstSample: last.firstSample, blockSize: last.blockSize)
                #expect(run.frames == Array(frames.dropLast()) + [longer], "\(count) zeros")
                #expect(run.end == .endOfStream, "\(count) zeros")
            case maxFrame + 1:
                #expect(run.frames == Array(frames.dropLast()), "\(count) zeros")
                #expect(run.end == .failed(.badFrame(offset: last.offset)), "\(count) zeros")
            default:
                #expect(run.frames == frames, "\(count) zeros")
                #expect(run.end == .endOfStream, "\(count) zeros")
            }
            if count == 50 {
                let search = Self.search(data, layout: layout, from: Int(last.offset) + 1)
                #expect(search.frames.isEmpty)
                #expect(search.end == .endOfStream)
            }
        }
    }

    /// APEv2 tags whose sizes or flags don't fit where they are: the last frame isn't given
    /// out, and reading fails at it, with and without a total. Before them, the tags that do
    /// fit: a header-only check (a tag longer than a frame, so its footer is out of reach) and
    /// a footer-only tag whose items start with "T" in the file's last 128 bytes (not an
    /// ID3v1 tag, so the footer decides).
    @Test(arguments: [true, false])
    func refusesTagsThatDontFit(total: Bool) throws {
        let file = Self.shortFile
        let base = Self.shortFileData(total: total)
        let frames = file.frames.map(\.readerFrame)
        let last = frames[frames.count - 1]
        let long = 20_000
        func tag(_ items: Int, header: UInt32? = nil, footer: UInt32, headerSize: Int? = nil, footerSize: Int? = nil) -> [UInt8] {
            let head = header.map { FLACTestFiles.apeTagPart(items: items, flags: $0, size: headerSize) } ?? []
            return head + FLACTestFiles.apeItems(items) + FLACTestFiles.apeTagPart(items: items, flags: footer, size: footerSize)
        }
        let fitting: [(String, [UInt8])] = [
            ("a long tag with a header", tag(long, header: 0xA000_0000, footer: 0x8000_0000)),
            ("a footer-only tag of 128 bytes starting with T", [UInt8(ascii: "T")] + [UInt8](repeating: 0x20, count: 95) + FLACTestFiles.apeTagPart(items: 96, flags: 0)),
        ]
        let refused: [(String, [UInt8])] = [
            ("a header size 1 too large", tag(long, header: 0xA000_0000, footer: 0x8000_0000, headerSize: long + 33)),
            ("a header size 1 too small", tag(long, header: 0xA000_0000, footer: 0x8000_0000, headerSize: long + 31)),
            ("a footer that says it is the header", tag(40, footer: 0x2000_0000)),
            ("a footer-only tag that says it has a header", tag(40, footer: 0x8000_0000)),
            ("both sizes 1 too large", tag(40, header: 0xA000_0000, footer: 0x8000_0000, headerSize: 73, footerSize: 73)),
            ("both sizes 1 too small", tag(40, header: 0xA000_0000, footer: 0x8000_0000, headerSize: 71, footerSize: 71)),
        ]
        for (reason, bytes) in fitting + refused {
            let data = base + Data(bytes)
            let layout = try Self.layout(of: data)
            if bytes.count > 1000 { #expect(bytes.count > layout.maxFrameLength, "\(reason)") }
            let run = Self.readOn(data, layout: layout)
            if fitting.contains(where: { $0.0 == reason }) {
                #expect(run.frames == frames, "\(reason)")
                #expect(run.end == .endOfStream, "\(reason)")
            } else {
                #expect(run.frames == Array(frames.dropLast()), "\(reason)")
                #expect(run.end == .failed(.badFrame(offset: last.offset)), "\(reason)")
            }
        }
    }

    /// A layout for a file cut short, with bytes from past its end in the buffer: the reader
    /// looks at none of them, so the result is the cut file's, whatever follows the cut.
    @Test(arguments: FLACFixture.allNames)
    func looksAtNoBytePastTheEndOfTheFile(name: String) throws {
        let fixture = try FLACFixture.shared(name)
        let frames = fixture.frames
        for index in [1, frames.count - 1] {
            let frame = frames[index]
            // Inside the next header, so that the whole data would show it and confirm the frame before.
            for cut in [frame.offset + 1, frame.offset + 3, frame.offset + 6, frame.offset + frame.length / 2] {
                let truncated = fixture.data.prefix(cut)
                let layout = try Self.layout(of: truncated)
                #expect(layout.fileLength == Int64(cut))
                let alone = Self.readOn(truncated, layout: layout)
                for chunk in [1 << 20] {
                    let withMore = Self.readOn(fixture.data, layout: layout, chunk: chunk)
                    #expect(withMore.frames == alone.frames, "cut at \(cut), chunk \(chunk)")
                    #expect(withMore.end == alone.end, "cut at \(cut), chunk \(chunk)")
                }
                #expect(alone.frames.count == index || alone.frames.count == index - 1, "cut at \(cut): \(alone.frames.count) frames")
                guard case .failed = alone.end else {
                    Issue.record("cut at \(cut) ended with \(String(describing: alone.end))")
                    continue
                }
                // A search too.
                let search = FLACReaderDriver.read(FLACFrameReader(layout: layout, searchingFrom: Int64(frames[index - 1].offset)), fixture.data, limit: 5)
                #expect(search.frames.allSatisfy { $0.end <= Int64(cut) }, "cut at \(cut)")
            }
        }
    }

    /// Offsets of a caller far outside the file: kept between the audio start and the end of
    /// the file, so nothing overflows, and the reader ends as at those bounds.
    @Test(arguments: FLACFixture.allNames)
    func keepsTheCallersOffsetsInTheFile(name: String) throws {
        let fixture = try FLACFixture.shared(name)
        let layout = try Self.layout(of: fixture.data)
        let first = fixture.frames[0].readerFrame
        for offset in [Int64.min, -1, 0, Int64(fixture.audioStart) - 1] {
            #expect(FLACReaderDriver.read(FLACFrameReader(layout: layout, frameAt: offset), fixture.data, limit: 1).frames == [first], "at \(offset)")
            #expect(FLACReaderDriver.read(FLACFrameReader(layout: layout, searchingFrom: offset), fixture.data, limit: 1).frames == [first], "from \(offset)")
            #expect(FLACFrameReader(layout: layout, frameAt: offset).neededStart == layout.audioStart)
        }
        let length = Int64(fixture.data.count)
        for offset in [length, length + 1, Int64.max - 1, Int64.max] {
            for reader in [FLACFrameReader(layout: layout, frameAt: offset), FLACFrameReader(layout: layout, searchingFrom: offset)] {
                #expect(reader.neededStart == length, "\(offset)")
                let run = FLACReaderDriver.read(reader, fixture.data, limit: 1)
                #expect(run.frames.isEmpty, "\(offset)")
                #expect(run.end == .endOfStream, "\(offset)")
            }
        }
        // Buffers at offsets no file has: nothing is read from them.
        var reader = FLACFrameReader(layout: layout, frameAt: layout.audioStart)
        for base in [Int64.min, -1, Int64.max - 1, Int64.max] {
            guard case .needsBytes(let range) = reader.next(in: fixture.data, at: base) else {
                Issue.record("a buffer at \(base) gave more than a request")
                continue
            }
            #expect(range.lowerBound == layout.audioStart, "\(base)")
        }
        #expect(reader.next(in: fixture.data[fixture.audioStart...], at: layout.audioStart) == .frame(first))
    }

    /// Sample size code 0: the bits per sample are STREAMINFO's, which every stream accepts.
    @Test func takesTheSampleSizeFromStreamInfo() throws {
        let layout = try Self.streamLayout()
        var bytes = FLACTestFiles.frameHeader(number: 5000, blockSize: 4096, sampleRate: 44_100, isVariableBlockSize: true)
        #expect(bytes[3] & 0x0E == 0x08)  // 16 bit, written out
        bytes[3] &= 0xF1
        guard case .header(let header) = Self.parse(Self.resealed(bytes), layout: layout) else {
            Issue.record("sample size code 0 refused")
            return
        }
        #expect(header.blockSize == 4096)
        #expect(header.firstSample == 5000)
    }

    /// The limit of the frame rule, accepted: a frame whose CRC-16 comes back to 0 just before
    /// a false header in its samples, a header that claims the next frame's first sample.
    /// Nothing in the bytes tells that point from a frame's end (the odds of it in real audio
    /// are about one in 2^16 for the checksum times one in 2^8 for the CRC-8, times the chance
    /// of the samples spelling a header of the stream with the right number), so the frame is
    /// given out cut short there, and reading fails at the false header, the next frame that
    /// can't be confirmed. A search from after the false header goes on.
    @Test(arguments: [true, false])
    func aFalseHeaderAfterAZeroChecksumSplitsTheFrame(variable: Bool) throws {
        var options = FLACTestFiles.Options(
            blockSizes: variable ? FLACTestFiles.varyingBlockSizes(count: 12, seed: 11) : Array(repeating: 4096, count: 10) + [1000])
        options.isVariableBlockSize = variable
        options.falseHeaderInFrame = 3
        options.falseHeaderSplitsFrame = true
        let file = FLACTestFiles.make(options)
        let layout = try Self.layout(of: file.data)
        let lie = try #require(file.falseHeaderOffset)
        let split = file.frames[3]
        #expect(lie > split.offset && lie < split.offset + split.length)
        guard case .header(let header) = FLACFrameHeader.parse(file.data[lie...], layout: layout) else {
            Issue.record("the false header isn't one the stream accepts")
            return
        }
        #expect(header.firstSample == split.firstSample + Int64(split.blockSize))

        let short = FLACFrame(offset: Int64(split.offset), length: lie - split.offset, firstSample: split.firstSample, blockSize: split.blockSize)
        let expected = file.frames.prefix(3).map(\.readerFrame) + [short]
        for chunk in [50, 4096, 1 << 20] {
            let run = Self.readOn(file.data, layout: layout, chunk: chunk)
            #expect(run.frames == expected, "chunk \(chunk)")
            #expect(run.end == .failed(.badFrame(offset: Int64(lie))), "chunk \(chunk)")
        }
        // A search from after the false header finds the next true frame.
        let after = Self.search(file.data, layout: layout, from: lie + 1, limit: 1)
        #expect(after.frames == [file.frames[4].readerFrame])
    }

    /// Silent frames (constant subframes, a few bytes each) between full ones: read on as any.
    @Test func readsAFileWithASilentStart() throws {
        let file = FLACReaderSeekTests.unevenFile
        let layout = try Self.layout(of: file.data)
        #expect(file.frames[0].length < 20)
        #expect(file.frames[file.frames.count - 1].length > 700)
        let run = Self.readOn(file.data, layout: layout, chunk: 10_000)
        #expect(run.frames == file.frames.map(\.readerFrame))
        #expect(run.end == .endOfStream)
        for index in [0, 1, 666, 667, 668, 1999] {
            let frame = file.frames[index]
            let run = Self.search(file.data, layout: layout, from: frame.offset + 1, limit: 1)
            #expect(run.frames == Array(file.frames[(index + 1)...].prefix(1).map(\.readerFrame)), "inside frame \(index)")
        }
    }
}
