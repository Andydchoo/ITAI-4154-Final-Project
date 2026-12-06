import CryptoKit
import Foundation
@testable import JellyfinMusicCore
import Testing

@Suite("FLAC stream info")
struct FLACStreamInfoTests {
    @Test(arguments: FLACFixture.allNames)
    func readsTheGeneratedFiles(name: String) throws {
        let fixture = try FLACFixture.load(name)
        let info = try #require(FLACStreamInfo(block: fixture.streamInfoBlock))
        #expect(info.sampleRate == fixture.sampleRate)
        #expect(info.channels == fixture.channels)
        #expect(info.bitsPerSample == fixture.bitsPerSample)
        #expect(info.totalSamples == fixture.totalSamples)
        // The encoder's block size: every frame but the shorter last one has it.
        let block = name == FLACFixture.smallBlocksName ? 256 : 4096
        #expect(fixture.frames.dropLast().allSatisfy { $0.blockSize == block })
        #expect(info.minBlockSize == block)
        #expect(info.maxBlockSize == block)
        #expect(info.hasFixedBlockSize)
        #expect(info.maxFrameSize == fixture.frames.map(\.length).max())
        #expect(info.minFrameSize == fixture.frames.map(\.length).min())
        #expect(info.block == fixture.streamInfoBlock)
        #expect(info.md5 == fixture.streamInfoBlock.suffix(16))
        // The block is where the listing says: after "fLaC" and the 4 bytes of the block's header.
        #expect(fixture.data.subdata(in: 8..<42) == fixture.streamInfoBlock)
    }

    /// The encoder wrote the MD5 of the audio it was given into the file. If the formulas here
    /// give the same MD5, they are the script's for every sample, not only for a few.
    @Test(arguments: FLACFixture.allNames)
    func theFixtureSamplesAreTheOnesInTheFile(name: String) throws {
        let fixture = try FLACFixture.load(name)
        let info = try #require(FLACStreamInfo(block: fixture.streamInfoBlock))
        #expect(fixture.samples.count == Int(fixture.totalSamples) * fixture.channels)
        let width = fixture.bitsPerSample / 8
        var pcm = Data(capacity: fixture.samples.count * width)
        for sample in fixture.samples {
            withUnsafeBytes(of: sample.littleEndian) { pcm.append(contentsOf: $0.prefix(width)) }
        }
        #expect(Data(Insecure.MD5.hash(data: pcm)) == info.md5)
    }

    @Test func readsABlockThatIsASliceOfAFile() throws {
        let fixture = try FLACFixture.load(FLACFixture.cdName)
        let slice = fixture.data[8..<42]
        #expect(FLACStreamInfo(block: slice) == FLACStreamInfo(block: fixture.streamInfoBlock))
    }

    @Test func refusesWhatIsNoStreamInfo() throws {
        let fixture = try FLACFixture.load(FLACFixture.cdName)
        #expect(FLACStreamInfo(block: Data()) == nil)
        #expect(FLACStreamInfo(block: fixture.streamInfoBlock.dropLast()) == nil)
        #expect(FLACStreamInfo(block: Data(count: 34)) == nil)
        var noRate = [UInt8](fixture.streamInfoBlock)
        noRate[10] = 0; noRate[11] = 0; noRate[12] &= 0x0F
        #expect(FLACStreamInfo(block: Data(noRate)) == nil)
        var threeBits = [UInt8](fixture.streamInfoBlock)
        threeBits[12] &= 0xFE; threeBits[13] = (threeBits[13] & 0x0F) | 0x20
        #expect(FLACStreamInfo(block: Data(threeBits)) == nil)
        var smallerMaximum = [UInt8](fixture.streamInfoBlock)
        smallerMaximum[2] = 0x08
        #expect(FLACStreamInfo(block: Data(smallerMaximum)) == nil)
    }

    @Test func theFixtureFormulaIsTheOneOfTheScript() throws {
        // Values computed by scripts/make_flac_fixtures.py's `sample` (python3).
        #expect(FLACFixture.sample(0, bitsPerSample: 16, seed: 0) == (-10008, -32768))
        #expect(FLACFixture.sample(12345, bitsPerSample: 16, seed: 0) == (992, -20423))
        #expect(FLACFixture.sample(88199, bitsPerSample: 16, seed: 0) == (-9795, -10105))
        #expect(FLACFixture.sample(95999, bitsPerSample: 24, seed: 1_000_003) == (-2_449_976, -8_292_609))
    }
}
