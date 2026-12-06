import CryptoKit
import Foundation
import JellyfinMusicCore
import Testing

/// Phase 33's first question: does this device decode FLAC with `AudioConverter`? The Mac
/// does; the SDK doesn't say for iOS. So this runs inside the app, on the iPhone and on the
/// Simulator, as an ordinary test: a fraction of a second, no sound, no request.
///
/// It decodes every frame of the generated files (`scripts/make_flac_fixtures.py`; one of them
/// is coded the way music is, with LPC and the stereo pair as a difference) and compares the
/// MD5 of all decoded samples with the MD5 the reference encoder wrote into the file. The
/// answer is one line per file with the prefix `ENGINE-DECODER:`, printed and attached
/// (`engine-decoder.txt`). A failure names the call that failed (creating the converter,
/// setting the magic cookie, decoding which frame) with Apple's status, and says what the same
/// file does without the magic cookie.
///
/// The last five files have block sizes Apple's converter doesn't take as they are (on macOS
/// 27: a smallest or largest block outside 192 to 32768), which the decoder tells it clamped
/// (`FLACDecoder.converterBlockSizes`). Their line says what it was told; a second line for each
/// says what the converter does when told the stream's own sizes (made only, not decoded):
/// "refused as expected", with the call and status, or that it was made and took the cookie.
/// That line is a report, never a failure.
///
/// Frames of more than 32768 samples (two of the large-blocks file's) decode to no samples on
/// iOS 18.5, so the decoder refuses them (`frameTooLarge`). For a file with such frames the
/// line says "refused as expected" for each, and its other frames are compared sample by
/// sample with the generator's signal instead of by the MD5, which covers the whole file. Any
/// other answer for a large frame, an error or samples, is a failure.
@Suite("Engine decoder on device")
struct EngineDecoderDeviceTests {
    static let names = [
        "engine-16-44", "engine-24-96", "engine-16-44-lpc", "engine-16-44-small-blocks",
        "engine-16-44-tiny-blocks", "engine-16-44-min-100", "engine-16-44-block-128", "engine-16-44-placeholder",
        "engine-16-44-large-blocks",
    ]

    private final class BundleToken {}

    /// A generated file with the encoder's own list of its frames (`<name>.json`).
    private struct Fixture {
        struct Listing: Decodable {
            let totalSamples: Int
            let fileLength: Int
            let streamInfoHex: String
            /// Each: the frame's offset in the file, its length, its first sample, its block size.
            let frames: [[Int]]
            /// The generator's signal and its seed, for comparing single frames.
            let signal: String
            let seed: Int
        }

        struct Unusable: Error, CustomStringConvertible {
            let description: String
        }

        let data: Data
        let listing: Listing
        let info: FLACStreamInfo

        init(name: String) throws {
            let bundle = Bundle(for: BundleToken.self)
            func url(_ type: String) -> URL? {
                bundle.url(forResource: name, withExtension: type)
                    ?? bundle.url(forResource: name, withExtension: type, subdirectory: "Fixtures")
            }
            guard let file = url("flac"), let listingFile = url("json") else {
                throw Unusable(description: "the file or its listing is missing from the test bundle")
            }
            let data = try Data(contentsOf: file)
            let listing = try JSONDecoder().decode(Listing.self, from: Data(contentsOf: listingFile))
            var block = Data()
            var hex = Substring(listing.streamInfoHex)
            while hex.count >= 2, let byte = UInt8(hex.prefix(2), radix: 16) {
                block.append(byte)
                hex = hex.dropFirst(2)
            }
            guard let info = FLACStreamInfo(block: block), listing.fileLength == data.count,
                  listing.frames.allSatisfy({ $0.count == 4 && $0[0] >= 0 && $0[1] > 0 && $0[0] + $0[1] <= data.count })
            else {
                throw Unusable(description: "the listing doesn't fit the file")
            }
            self.data = data
            self.listing = listing
            self.info = info
        }
    }

    private enum Outcome {
        case identical(frames: Int, samples: Int)
        /// Some frames refused as they have to be, the others identical sample by sample.
        case identicalBesidesRefusals(frames: Int, samples: Int, refused: [String])
        case failed(String)

        var passed: Bool {
            if case .failed = self { return false }
            return true
        }

        var text: String {
            switch self {
            case .identical(let frames, let samples):
                "\(frames) frames decoded, \(samples) samples per channel compared, identical (MD5)"
            case .identicalBesidesRefusals(let frames, let samples, let refused):
                "\(frames) frames decoded, \(samples) samples per channel compared, identical (sample by sample); "
                    + refused.map { "refused as expected: \($0)" }.joined(separator: "; ")
            case .failed(let reason):
                "FAILED: \(reason)"
            }
        }
    }

    /// The generator's signal "position" (`scripts/make_flac_fixtures.py`, the same as the
    /// package's `FLACFixture.sample`): sample `n` as the file's own numbers.
    private static func position(_ n: Int, bitsPerSample: Int, seed: Int) -> (left: Int32, right: Int32) {
        let hash = Int32(truncatingIfNeeded: (((UInt64(n) + UInt64(seed)) &* 2_654_435_761) & 0xFFFF_FFFF) >> 13 & 0xFFFF)
        let t = Int32(n % 200)
        let triangle = t < 100 ? t : 200 - t
        if bitsPerSample == 16 {
            return (triangle * 200 - 10000 + (hash >> 12) - 8, Int32(n & 0xFFFF) - 32768)
        }
        return (triangle * 50000 - 2_500_000 + (hash >> 10) - 32, Int32(n) - (1 << 23))
    }

    /// Where one decoded frame differs from the signal "position"; nil when every sample is right.
    /// The decoder gives 16 bit samples in 16 bits and 24 bit ones in the high bits of 32.
    private static func positionDifference(_ pcm: Data, firstSample: Int, info: FLACStreamInfo, seed: Int) -> String? {
        let bytesPerValue = info.bitsPerSample > 16 ? 4 : 2
        let shift = Int32(bytesPerValue * 8 - info.bitsPerSample)
        return pcm.withUnsafeBytes { raw -> String? in
            for index in 0..<raw.count / bytesPerValue {
                let value = bytesPerValue == 2
                    ? Int32(raw.loadUnaligned(fromByteOffset: index * 2, as: Int16.self))
                    : raw.loadUnaligned(fromByteOffset: index * 4, as: Int32.self)
                let pair = position(firstSample + index / 2, bitsPerSample: info.bitsPerSample, seed: seed)
                let expected = (index % 2 == 0 ? pair.left : pair.right) << shift
                if value != expected { return "value \(index) is \(value), expected \(expected)" }
            }
            return nil
        }
    }

    /// Decodes every frame in order and compares the MD5 of what came out with the encoder's;
    /// for a file with frames over the converter's limit, expects their refusal and compares
    /// each other frame with the signal.
    ///
    /// The encoder's MD5 is over the samples as the file's own numbers: left and right in turn,
    /// little-endian, 2 bytes each for 16 bit and 3 for 24 bit. The decoder gives 24 bit
    /// samples in the high bits of 32, so the lowest byte of each is left out (and has to be 0).
    private static func decodeAll(_ fixture: Fixture, usesMagicCookie: Bool) -> Outcome {
        let info = fixture.info
        let decoder: FLACDecoder
        do {
            decoder = try FLACDecoder(info: info, usesMagicCookie: usesMagicCookie)
        } catch {
            // The error's text names the call and its status.
            return .failed("\(error)")
        }
        let bytesPerValue = decoder.bytesPerFrame / info.channels
        let lowBytes = bytesPerValue - info.bitsPerSample / 8
        guard info.bitsPerSample % 8 == 0, lowBytes >= 0 else {
            return .failed("the comparison doesn't know \(info.bitsPerSample) bit samples")
        }
        // Frames over the converter's limit are refused; the MD5 then can't be checked, so each
        // decoded frame is compared with the signal instead.
        let limit = decoder.converterBlocks.upperBound
        let hasLargeFrames = fixture.listing.frames.contains { $0[3] > limit }
        guard !hasLargeFrames || fixture.listing.signal == "position" else {
            return .failed("frames over \(limit) samples, and the signal \(fixture.listing.signal) can't be compared frame by frame")
        }
        var refused: [String] = []
        var md5 = Insecure.MD5()
        var packed: [UInt8] = []
        var samples = 0
        var refusedSamples = 0
        for (index, frame) in fixture.listing.frames.enumerated() {
            let blockSize = frame[3]
            let which = "frame \(index + 1) of \(fixture.listing.frames.count)\(index == 0 ? " (the first fill)" : "")"
            let bytes = fixture.data.subdata(in: frame[0]..<frame[0] + frame[1])
            if blockSize > limit {
                let refusal = FLACDecoderError.frameTooLarge(samples: blockSize, limit: limit)
                do {
                    _ = try decoder.decode(bytes, blockSize: blockSize)
                    return .failed("\(which), \(blockSize) samples: decoded, though the decoder has to refuse it")
                } catch let error as FLACDecoderError where error == refusal {
                    refused.append("\(which): \(error)")
                    refusedSamples += blockSize
                    continue
                } catch {
                    return .failed("\(which), \(blockSize) samples: \(error), not the refusal expected (\(refusal))")
                }
            }
            let pcm: Data
            do {
                pcm = try decoder.decode(bytes, blockSize: blockSize)
            } catch {
                return .failed("\(which): \(error)")
            }
            guard pcm.count == blockSize * decoder.bytesPerFrame else {
                return .failed("\(which): \(pcm.count) bytes for \(blockSize) samples")
            }
            if hasLargeFrames {
                if let difference = Self.positionDifference(pcm, firstSample: frame[2], info: info, seed: fixture.listing.seed) {
                    return .failed("\(which): \(difference)")
                }
                samples += blockSize
                continue
            }
            if lowBytes == 0 {
                md5.update(data: pcm)
            } else {
                packed.removeAll(keepingCapacity: true)
                var lowBitsAreClear = true
                pcm.withUnsafeBytes { raw in
                    var position = 0
                    while position < raw.count {
                        for low in 0..<lowBytes where raw[position + low] != 0 { lowBitsAreClear = false }
                        packed.append(contentsOf: raw[(position + lowBytes)..<(position + bytesPerValue)])
                        position += bytesPerValue
                    }
                }
                guard lowBitsAreClear else {
                    return .failed("\(which): a sample isn't in the high \(info.bitsPerSample) bits of its \(bytesPerValue * 8)")
                }
                md5.update(data: packed)
            }
            samples += blockSize
        }
        guard samples + refusedSamples == fixture.listing.totalSamples, Int64(samples + refusedSamples) == info.totalSamples else {
            return .failed("\(samples) samples decoded, \(refusedSamples) refused, the file holds \(fixture.listing.totalSamples)")
        }
        if hasLargeFrames {
            return .identicalBesidesRefusals(frames: fixture.listing.frames.count - refused.count, samples: samples, refused: refused)
        }
        let digest = Data(md5.finalize())
        guard digest == info.md5 else {
            let hex = { (data: Data) in data.map { String(format: "%02x", $0) }.joined() }
            return .failed("all \(samples) samples decoded without an error, but they are not the file's: MD5 \(hex(digest)), the encoder's \(hex(info.md5))")
        }
        return .identical(frames: fixture.listing.frames.count, samples: samples)
    }

    static var place: String {
        #if targetEnvironment(simulator)
        "simulator"
        #else
        "device"
        #endif
    }

    @Test func decodesTheGeneratedFilesToTheEncodersOwnSamples() {
        let system = "\(Self.place), iOS \(ProcessInfo.processInfo.operatingSystemVersionString)"
        var lines: [String] = []
        var asWritten: [String] = []
        for name in Self.names {
            var line = "ENGINE-DECODER: \(system), \(name).flac"
            var failed = true
            do {
                let fixture = try Fixture(name: name)
                let info = fixture.info
                let own = info.minBlockSize...info.maxBlockSize
                let told = FLACDecoder.clampedForConverter(minimum: info.minBlockSize, maximum: info.maxBlockSize)
                let blocks = told == own ? "" : ", blocks \(Self.text(own)), the converter told \(Self.text(told))"
                line += " (FLAC \(info.sampleRate) Hz, \(info.bitsPerSample) bit, \(info.channels) channels\(blocks)): "
                if told != own { asWritten.append(Self.toldAsWritten(info, name: name, system: system)) }
                let outcome = Self.decodeAll(fixture, usesMagicCookie: true)
                if outcome.passed {
                    failed = false
                    line += outcome.text
                } else {
                    // Not a pass either way, but the owner needs to know whether the cookie is what it refuses.
                    let withoutCookie = Self.decodeAll(fixture, usesMagicCookie: false)
                    line += "with the magic cookie: \(outcome.text); without the magic cookie: \(withoutCookie.text)"
                }
            } catch {
                line += ": FAILED before decoding: \(error)"
            }
            lines.append(line)
            print(line)
            if failed { Issue.record("\(line)") }
        }
        for line in asWritten { print(line) }
        lines += asWritten
        Attachment.record(lines.joined(separator: "\n"), named: "engine-decoder.txt")
    }

    static func text(_ blocks: ClosedRange<Int>) -> String {
        blocks.count == 1 ? "\(blocks.lowerBound)" : "\(blocks.lowerBound) to \(blocks.upperBound)"
    }

    /// What the converter does when told the stream's own block sizes: only made, not decoded.
    private static func toldAsWritten(_ info: FLACStreamInfo, name: String, system: String) -> String {
        let line = "ENGINE-DECODER: \(system), \(name).flac told its own blocks (\(text(info.minBlockSize...info.maxBlockSize))): "
        do {
            _ = try FLACDecoder(info: info, adjustsBlockSizes: false)
            return line + "the converter is made and takes the cookie with them (not decoded): the adjustment may not be needed here"
        } catch {
            return line + "refused as expected: \(error)"
        }
    }
}
