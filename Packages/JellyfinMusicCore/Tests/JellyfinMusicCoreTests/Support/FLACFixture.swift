import Foundation
@testable import JellyfinMusicCore

/// A generated FLAC file of `scripts/make_flac_fixtures.py` with what the reference encoder's
/// own analysis says about it (`Fixtures/<name>.json`).
///
/// The samples are whole numbers computed without floating point, so a test can say what every
/// decoded value has to be without a second decoder. The formulas here are the ones of the
/// script; `FLACStreamInfoTests` compares their MD5 with the one the encoder wrote into the file.
struct FLACFixture: Sendable {
    struct Frame: Equatable, Sendable {
        /// The frame's first byte in the file.
        let offset: Int
        /// Its length in bytes, from the sync code to the end of its checksum.
        let length: Int
        /// The position of its first sample in the stream.
        let firstSample: Int64
        /// How many samples per channel it holds.
        let blockSize: Int
    }

    /// 2 s, 44.1 kHz, 16 bit, stereo, block size 4096 (the last frame is shorter).
    static let cdName = "engine-16-44"
    /// 1 s, 96 kHz, 24 bit, stereo, block size 4096 (the last frame is shorter).
    static let highResolutionName = "engine-24-96"
    /// 2 s, 44.1 kHz, 16 bit, stereo: the one whose frames use what real music makes an encoder
    /// use (LPC subframes, the stereo pair coded as a difference). The other two are coded with
    /// fixed predictors and independent channels only.
    static let lpcName = "engine-16-44-lpc"
    /// 2 s, 44.1 kHz, 16 bit, stereo, block size 256: 345 frames, so the frame numbers from 128
    /// on are coded in two bytes, from the reference encoder rather than the tests' own writer.
    static let smallBlocksName = "engine-16-44-small-blocks"
    static let allNames = [cdName, highResolutionName, lpcName, smallBlocksName]

    // The files of blocks Apple's converter isn't told as they are (`FLACDecoder.converterBlockSizes`),
    // too small or too large,
    // written frame by frame by the script (verbatim subframes, 16 bit, 44.1 kHz, stereo). Not in
    // `allNames`: they are the decoder's matter, and verbatim frames don't suit every test there.
    /// Variable block sizes, mostly 16 to 191 samples, some up to 1019; the last frame 1 sample.
    static let tinyBlocksName = "engine-16-44-tiny-blocks"
    /// Variable block sizes from 100 to 192 (STREAMINFO min 100, max 192); the last frame 15.
    static let min100Name = "engine-16-44-min-100"
    /// Fixed blocks of 128 samples (min = max = 128); the last frame 16.
    static let block128Name = "engine-16-44-block-128"
    /// Fixed frames of 4096 samples under a STREAMINFO of min 16, max 65535, frame sizes 0.
    static let placeholderName = "engine-16-44-placeholder"
    /// Variable frames of 65535, 40000, 4096 and 100 samples: blocks over the 32768 the converter
    /// takes (STREAMINFO min 4096, max 65535). The decoder refuses the first two.
    static let largeBlocksName = "engine-16-44-large-blocks"
    static let smallBlockNames = [tinyBlocksName, min100Name, block128Name, placeholderName, largeBlocksName]

    let name: String
    /// The whole file.
    let data: Data
    let sampleRate: Int
    let channels: Int
    let bitsPerSample: Int
    let totalSamples: Int64
    let seed: Int
    /// The 34 bytes of STREAMINFO.
    let streamInfoBlock: Data
    /// The first frame's offset: where the header blocks end.
    let audioStart: Int
    let frames: [Frame]
    /// Every sample of the file, left and right in turn, as the file's own whole numbers
    /// (16 bit: -32768…32767, 24 bit: -8388608…8388607).
    let samples: [Int32]

    private struct Listing: Decodable {
        let sampleRate: Int
        let channels: Int
        let bitsPerSample: Int
        let totalSamples: Int64
        let seed: Int
        let signal: String
        let fileLength: Int
        let streamInfoHex: String
        let audioStart: Int
        let frames: [[Int]]
    }

    struct Missing: Error { let name: String }
    struct Invalid: Error { let name: String }

    static func load(_ name: String) throws -> FLACFixture {
        guard let file = Bundle.module.url(forResource: name, withExtension: "flac", subdirectory: "Fixtures"),
              let listingFile = Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures")
        else { throw Missing(name: name) }
        let data = try Data(contentsOf: file)
        let listing = try JSONDecoder().decode(Listing.self, from: Data(contentsOf: listingFile))
        guard listing.fileLength == data.count, listing.frames.allSatisfy({ $0.count == 4 }) else { throw Invalid(name: name) }
        var block = Data()
        var hex = Substring(listing.streamInfoHex)
        while hex.count >= 2, let byte = UInt8(hex.prefix(2), radix: 16) {
            block.append(byte)
            hex = hex.dropFirst(2)
        }
        guard hex.isEmpty, block.count == FLACStreamInfo.blockLength else { throw Invalid(name: name) }
        let samples: [Int32]
        switch listing.signal {
        case "position":
            samples = (0..<listing.totalSamples).flatMap { n -> [Int32] in
                let value = sample(n, bitsPerSample: listing.bitsPerSample, seed: listing.seed)
                return [value.left, value.right]
            }
        case "oscillators" where listing.bitsPerSample == 16:
            samples = oscillators(count: listing.totalSamples, seed: listing.seed)
        default:
            throw Invalid(name: name)
        }
        return FLACFixture(
            name: name, data: data, sampleRate: listing.sampleRate, channels: listing.channels,
            bitsPerSample: listing.bitsPerSample, totalSamples: listing.totalSamples, seed: listing.seed,
            streamInfoBlock: block, audioStart: listing.audioStart,
            frames: listing.frames.map { Frame(offset: $0[0], length: $0[1], firstSample: Int64($0[2]), blockSize: $0[3]) },
            samples: samples)
    }

    /// The bytes of one frame.
    func bytes(of frame: Frame) -> Data {
        data.subdata(in: frame.offset..<frame.offset + frame.length)
    }

    /// The frame that holds sample `n`.
    func frame(holding n: Int64) -> Frame? {
        frames.last { $0.firstSample <= n && n < $0.firstSample + Int64($0.blockSize) }
    }

    /// What sample `n` has to be, as the file's own whole numbers.
    func sample(_ n: Int64) -> (left: Int32, right: Int32) {
        (samples[Int(n) * 2], samples[Int(n) * 2 + 1])
    }

    private static func hash16(_ n: Int64, seed: Int) -> Int32 {
        Int32(truncatingIfNeeded: (((UInt64(n) + UInt64(seed)) &* 2_654_435_761) & 0xFFFF_FFFF) >> 13 & 0xFFFF)
    }

    /// The signal "position" of the script: a function of the position alone. Read both channels:
    /// the 16 bit right channel repeats after 65536 samples, the pair never does.
    static func sample(_ n: Int64, bitsPerSample: Int, seed: Int) -> (left: Int32, right: Int32) {
        let hash = hash16(n, seed: seed)
        let t = Int32(n % 200)
        let triangle = t < 100 ? t : 200 - t
        if bitsPerSample == 16 {
            return (triangle * 200 - 10000 + (hash >> 12) - 8, Int32(n & 0xFFFF) - 32768)
        }
        return (triangle * 50000 - 2_500_000 + (hash >> 10) - 32, Int32(n) - (1 << 23))
    }

    /// The signal "oscillators" of the script (16 bit): two whole-number oscillators and a
    /// little noise, the right channel close to the left one.
    static func oscillators(count: Int64, seed: Int) -> [Int32] {
        var result: [Int32] = []
        result.reserveCapacity(Int(count) * 2)
        var x1: Int32 = 9000, y1: Int32 = 0, x2: Int32 = 4000, y2: Int32 = 0
        for n in 0..<count {
            let left = x1 + x2 + (hash16(n, seed: seed) >> 13) - 4
            result.append(left)
            result.append(left + Int32(n & 0x3F) - 32)
            x1 += y1 >> 5
            y1 -= x1 >> 5
            x2 += y2 >> 3
            y2 -= x2 >> 3
        }
        return result
    }

    /// The samples of `range`, left and right in turn, as the file's own whole numbers.
    func interleaved(_ range: Range<Int64>) -> [Int32] {
        Array(samples[Int(range.lowerBound) * 2..<Int(range.upperBound) * 2])
    }
}
