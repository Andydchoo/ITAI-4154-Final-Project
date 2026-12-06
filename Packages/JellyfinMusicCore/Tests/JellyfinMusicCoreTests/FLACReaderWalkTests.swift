import Foundation
@testable import JellyfinMusicCore
import Testing

@Suite("FLAC reader: header walk")
struct FLACReaderWalkTests {
    @Test(arguments: FLACFixture.allNames)
    func walksTheReferenceFiles(name: String) throws {
        let fixture = try FLACFixture.shared(name)
        let walk = FLACReaderDriver.walk(fixture.data)
        let layout = try #require(walk.layout)
        #expect(layout.streamInfo == FLACStreamInfo(block: fixture.streamInfoBlock))
        #expect(layout.audioStart == Int64(fixture.audioStart))
        #expect(layout.fileLength == Int64(fixture.data.count))
        #expect(!layout.isVariableBlockSize)
        // Smallest and largest block are the same: that is the block size, as it always was.
        #expect(layout.fixedBlockSize == layout.streamInfo.maxBlockSize)
        // The first, generous request holds every header block: one round trip.
        #expect(walk.requests == [0..<Int64(min(fixture.data.count, FLACHeaderWalk.defaultReadAhead))])
    }

    @Test(arguments: FLACFixture.allNames, [1, 3, 33])
    func walksInSmallSteps(name: String, chunk: Int) throws {
        let fixture = try FLACFixture.shared(name)
        let generous = FLACReaderDriver.walk(fixture.data, chunk: chunk)
        #expect(generous.layout?.audioStart == Int64(fixture.audioStart))
        #expect(generous.layout?.streamInfo == FLACStreamInfo(block: fixture.streamInfoBlock))
        let exact = FLACReaderDriver.walk(fixture.data, readAhead: 0, chunk: chunk)
        #expect(exact.layout == generous.layout)
    }

    /// The caller may hand over less than it was asked for, even nothing: the walk keeps what
    /// it got and asks only for what follows.
    @Test(arguments: FLACFixture.allNames, [0, 1, 4, 9, 10, 41])
    func takesATinyFirstBuffer(name: String, count: Int) throws {
        let fixture = try FLACFixture.shared(name)
        var walk = FLACHeaderWalk(fileLength: Int64(fixture.data.count))
        let first = walk.feed(fixture.data.prefix(count), at: 0)
        guard case .need(let range) = first else {
            Issue.record("the walk ended after \(count) bytes: \(first)")
            return
        }
        #expect(range.lowerBound == Int64(count))
        let rest = FLACReaderDriver.finish(&walk, fixture.data)
        #expect(rest.layout?.audioStart == Int64(fixture.audioStart))
    }

    /// Fixed blocks with a STREAMINFO of only bounds (16 to 65535): the block size that numbers
    /// the frames is read from the first frame's header, in any split of the bytes.
    @Test(arguments: [1, 3, 17, 1 << 20])
    func readsTheFixedBlockSizeFromTheFirstHeaderWhenStreamInfoGivesBounds(chunk: Int) throws {
        let fixture = try FLACFixture.shared(FLACFixture.placeholderName)
        let generous = FLACReaderDriver.walk(fixture.data, chunk: chunk)
        let layout = try #require(generous.layout)
        #expect(layout.streamInfo.minBlockSize == 16)
        #expect(layout.streamInfo.maxBlockSize == 65535)
        #expect(!layout.isVariableBlockSize)
        #expect(layout.fixedBlockSize == 4096)
        #expect(layout.audioStart == Int64(fixture.audioStart))
        #expect(FLACReaderDriver.walk(fixture.data, readAhead: 0, chunk: chunk).layout == layout)

        let file = FLACTestFiles.fixedFileWithBounds()
        #expect(FLACReaderDriver.walk(file.data, chunk: chunk).layout?.fixedBlockSize == 1152)
        // The first block size in the 8-bit field after the coded number (block code 6).
        let small = FLACTestFiles.fixedFileWithBounds(blockSize: 200, last: 77)
        #expect(small.data[small.audioStart + 2] >> 4 == 6)
        #expect(FLACReaderDriver.walk(small.data, chunk: chunk).layout?.fixedBlockSize == 200)
        #expect(FLACReaderDriver.walk(small.data, readAhead: 0, chunk: chunk).layout?.fixedBlockSize == 200)
        // Variable blocks keep the largest block there (unused).
        let variable = FLACReaderDriver.walk(FLACTestFiles.make(.init(blockSizes: [4096, 100, 4096, 1000])).data, chunk: chunk).layout
        #expect(variable?.isVariableBlockSize == true)
        #expect(variable?.fixedBlockSize == 4096)
    }

    /// The first header has to be a valid one when the walk reads it: damaged, or cut off by
    /// the end of the file, it is no frame at the audio start.
    @Test func refusesABadFirstHeaderWhenItNeedsTheBlockSize() throws {
        let file = FLACTestFiles.fixedFileWithBounds()
        var damaged = file.data
        damaged[file.audioStart + 4] ^= 0x01  // the frame number: the CRC-8 no longer fits
        #expect(FLACReaderDriver.walk(damaged).step == .failed(.noFrameAtAudioStart))
        let cut = file.data.prefix(file.audioStart + 5)
        #expect(FLACReaderDriver.walk(cut).step == .failed(.noFrameAtAudioStart))
    }

    @Test func walksAFileThatIsASliceOfLargerData() throws {
        let fixture = try FLACFixture.shared(FLACFixture.cdName)
        let padded = Data(repeating: 0xFF, count: 13) + fixture.data
        let file = padded[13...]
        #expect(file.startIndex == 13)
        let walk = FLACReaderDriver.walk(file, chunk: 5)
        #expect(walk.layout?.audioStart == Int64(fixture.audioStart))
        #expect(walk.layout?.streamInfo == FLACStreamInfo(block: fixture.streamInfoBlock))
    }

    @Test func skipsAPictureOfSeveralMegabytesWithoutAskingForIt() throws {
        var options = FLACTestFiles.Options(blockSizes: [4096, 4096, 1000])
        options.pictureLength = 5_000_000
        options.paddingLength = 100
        let file = FLACTestFiles.make(options)
        let body = try #require(file.pictureBody)
        let picture = Int64(body.lowerBound)..<Int64(body.upperBound)

        // Asking for no more than it needs: block heads and STREAMINFO, not one byte of the picture.
        let exact = FLACReaderDriver.walk(file.data, readAhead: 0)
        #expect(exact.layout?.audioStart == Int64(file.audioStart))
        #expect(exact.layout?.streamInfo == FLACStreamInfo(block: file.streamInfoBlock))
        #expect(exact.requests.allSatisfy { !$0.overlaps(picture) })
        #expect(exact.requests.reduce(0) { $0 + $1.count } < 100)

        // With the usual first request: that one reaches into the picture's start, the only
        // other one starts after its end.
        let generous = FLACReaderDriver.walk(file.data)
        #expect(generous.layout?.audioStart == Int64(file.audioStart))
        #expect(generous.requests.count == 2)
        #expect(generous.requests.dropFirst().allSatisfy { $0.lowerBound >= picture.upperBound })
    }

    @Test(arguments: [false, true])
    func skipsAnID3v2TagBeforeTheMarker(footer: Bool) throws {
        var options = FLACTestFiles.Options(blockSizes: [4096, 2000])
        options.id3BodyLength = 3000
        options.id3HasFooter = footer
        let file = FLACTestFiles.make(options)
        let body = try #require(file.id3Body)
        let tag = Int64(body.lowerBound)..<Int64(body.upperBound)
        #expect(file.audioStart == 10 + 3000 + (footer ? 10 : 0) + 4 + 4 + FLACStreamInfo.blockLength)

        let exact = FLACReaderDriver.walk(file.data, readAhead: 0)
        #expect(exact.layout?.audioStart == Int64(file.audioStart))
        #expect(exact.layout?.streamInfo == FLACStreamInfo(block: file.streamInfoBlock))
        #expect(exact.requests.allSatisfy { !$0.overlaps(tag) })

        // A tag larger than the first request costs one more, after the tag.
        options.id3BodyLength = 200_000
        let large = FLACTestFiles.make(options)
        let generous = FLACReaderDriver.walk(large.data)
        #expect(generous.layout?.audioStart == Int64(large.audioStart))
        #expect(generous.requests.count == 2)
        #expect(generous.requests.last?.lowerBound == Int64(10 + 200_000 + (footer ? 10 : 0)))
    }

    @Test func refusesWhatIsNotFLAC() {
        #expect(FLACReaderDriver.walk(Data()).step == .failed(.notFLAC))
        #expect(FLACReaderDriver.walk(Data("fLa".utf8)).step == .failed(.notFLAC))
        #expect(FLACReaderDriver.walk(Data("RIFF\u{0}\u{0}\u{0}\u{0}WAVEfmt ".utf8)).step == .failed(.notFLAC))
        // An ID3v2 tag whose size isn't synchsafe.
        var tag: [UInt8] = Array("ID3".utf8)
        tag += [4, 0, 0, 0, 0, 0x80, 0]
        tag += Array("fLaC".utf8)
        #expect(FLACReaderDriver.walk(Data(tag)).step == .failed(.notFLAC))
    }

    @Test func refusesBadHeaderBlocks() throws {
        let fixture = try FLACFixture.shared(FLACFixture.cdName)
        func walk(_ change: (inout Data) -> Void) -> FLACHeaderWalk.Step {
            var data = fixture.data
            change(&data)
            return FLACReaderDriver.walk(data).step
        }
        // The fixture's blocks: STREAMINFO at 4, SEEKTABLE at 42, then the others.
        #expect(walk { $0[4] = 0x04 } == .failed(.missingStreamInfo))
        #expect(walk { $0[7] = 33 } == .failed(.badStreamInfo))
        #expect(walk { $0[18] = 0; $0[19] = 0; $0[20] &= 0x0F } == .failed(.badStreamInfo))
        #expect(walk { $0[42] &= 0x80 } == .failed(.badMetadataBlock))
        #expect(walk { $0[42] |= 0x7F } == .failed(.badMetadataBlock))
        #expect(walk { $0[43] = 0xFF; $0[44] = 0xFF; $0[45] = 0xFF } == .failed(.truncated))
        #expect(walk { $0[fixture.audioStart] = 0 } == .failed(.noFrameAtAudioStart))
        #expect(walk { $0[fixture.audioStart + 1] = 0xFA } == .failed(.noFrameAtAudioStart))
    }

    @Test(arguments: FLACFixture.allNames)
    func refusesATruncatedHeader(name: String) throws {
        let fixture = try FLACFixture.shared(name)
        // Every length through STREAMINFO and the next block head, then a stride, then the last few.
        let end = fixture.audioStart + 2
        let lengths = Set(Array(0..<min(end, 64)) + Array(stride(from: 64, to: end, by: 13)) + Array(max(0, end - 16)..<end))
        for length in lengths.sorted() {
            let step = FLACReaderDriver.walk(fixture.data.prefix(length)).step
            guard case .failed = step else {
                Issue.record("\(length) bytes: \(step)")
                continue
            }
        }
        #expect(FLACReaderDriver.walk(fixture.data.prefix(3)).step == .failed(.notFLAC))
        #expect(FLACReaderDriver.walk(fixture.data.prefix(20)).step == .failed(.truncated))
        #expect(FLACReaderDriver.walk(fixture.data.prefix(fixture.audioStart)).step == .failed(.noAudio))
        #expect(FLACReaderDriver.walk(fixture.data.prefix(fixture.audioStart + 1)).step == .failed(.noFrameAtAudioStart))
        #expect(FLACReaderDriver.walk(fixture.data.prefix(fixture.audioStart + 2)).layout?.audioStart == Int64(fixture.audioStart))
    }

    /// Random bytes, some behind a valid start: the walk always ends with a result.
    @Test func endsOnRandomBytes() throws {
        let fixture = try FLACFixture.shared(FLACFixture.cdName)
        var generator = SeededGenerator(seed: 33)
        for trial in 0..<42 {
            var bytes: [UInt8] = []
            switch trial % 3 {
            case 0: break
            case 1: bytes = Array("fLaC".utf8)
            default: bytes = Array("fLaC".utf8) + [0, 0, 0, 34] + [UInt8](fixture.streamInfoBlock)
            }
            let length = generator.index(below: 3000)
            bytes += (0..<length).map { _ in UInt8(truncatingIfNeeded: generator.next()) }
            let walk = FLACReaderDriver.walk(Data(bytes), readAhead: generator.index(below: 100), chunk: 1 + generator.index(below: 64))
            if case .need = walk.step { Issue.record("trial \(trial) didn't end: \(walk.step)") }
        }
    }

    /// A caller's file length or read-ahead too large to add to (or below 0) is kept in range,
    /// so that no sum in the walk can overflow, and the walk still ends with the same layout.
    @Test(arguments: FLACFixture.allNames)
    func clampsTheFileLengthAndTheReadAhead(name: String) throws {
        let huge = FLACHeaderWalk(fileLength: Int64.max, readAhead: Int.max)
        #expect(huge.fileLength == FLACHeaderWalk.largestFileLength)
        #expect(huge.readAhead == FLACHeaderWalk.largestReadAhead)
        let negative = FLACHeaderWalk(fileLength: -1, readAhead: -5)
        #expect(negative.fileLength == 0)
        #expect(negative.readAhead == 0)
        let small = FLACHeaderWalk(fileLength: 1234, readAhead: 77)
        #expect(small.fileLength == 1234)
        #expect(small.readAhead == 77)

        let fixture = try FLACFixture.shared(name)
        let expected = try #require(FLACReaderDriver.walk(fixture.data).layout)
        for readAhead in [Int.max, Int.max - 1, 1 << 40, -1, Int.min] {
            let walk = FLACReaderDriver.walk(fixture.data, readAhead: readAhead)
            #expect(walk.layout == expected, "read-ahead \(readAhead)")
            // The first request never reaches past the file.
            #expect(walk.requests.allSatisfy { $0.upperBound <= Int64(fixture.data.count) }, "read-ahead \(readAhead)")
        }
        // A file length beyond the largest: the walk's sums stay in range and it ends.
        var walk = FLACHeaderWalk(fileLength: Int64.max, readAhead: Int.max)
        let result = FLACReaderDriver.finish(&walk, fixture.data)
        #expect(result.layout?.audioStart == Int64(fixture.audioStart))
        #expect(result.layout?.fileLength == FLACHeaderWalk.largestFileLength)
    }
}
