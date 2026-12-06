import Foundation
@testable import JellyfinMusicCore
import Testing

/// The PCM header walk on its own (Phase 35, increment 4, after review): any split of the bytes
/// gives the same layout; sizes no file can have are failures or a correct walk, never a trap; a
/// WAV `data` size of 0 or `0xFFFFFFFF`; AIFC's `in24` and `in32` widths.
@Suite("PCM header walk")
struct PCMHeaderWalkTests {
    /// The walk over `file`, each of its asks answered with at most `piece` bytes from where it
    /// asks (all the rest of the file when nil).
    static func walk(_ file: Data, piece: Int? = nil) -> PCMHeaderWalk.Step {
        var walk = PCMHeaderWalk(fileLength: Int64(file.count))
        var step = walk.step
        var feeds = 0
        while case .need(let range) = step, feeds < 1_000_000 {
            let start = Int(range.lowerBound)
            guard start < file.count else { return step }
            let end = min(file.count, piece.map { start + $0 } ?? file.count)
            step = walk.feed(file[start..<end], at: range.lowerBound)
            feeds += 1
        }
        return step
    }

    static func frames(_ step: PCMHeaderWalk.Step) -> Int64? {
        if case .done(let layout) = step { layout.frameCount } else { nil }
    }

    static let pcm16 = PCMTestFiles.integers(frames: 100, channels: 2, bits: 16, bytes: 2, bigEndian: false).data
    static let fmt16 = PCMTestFiles.fmt(tag: 1, channels: 2, rate: 44_100, bits: 16, bytes: 2)
    static let desc16 = PCMTestFiles.desc(rate: 44_100, littleEndian: true, channels: 2, bits: 16, bytes: 2)
    static let comm16 = PCMTestFiles.comm(channels: 2, frames: 100, bits: 16, rate: 44_100)

    // MARK: - Any split

    /// Apple's WAV, AIFC and CAF files and hand-built ones, their headers handed over 1, 2 or 3
    /// bytes at a time: the same layout as from one read.
    @Test func headersFedInPiecesOfOneToThreeBytesGiveTheSameLayout() async throws {
        try await TemporaryFolder.with { folder in
            var files: [(String, Data)] = []
            for (name, settings) in [
                ("16.wav", PCMTestFiles.settings(bits: 16)), ("24.aiff", PCMTestFiles.settings(bits: 24, bigEndian: true)),
                ("16le.caf", PCMTestFiles.settings(bits: 16, rate: 22_050, channels: 1)), ("float.caf", PCMTestFiles.settings(bits: 32, float: true)),
            ] {
                let url = folder.appending(path: name)
                let channels = name == "16le.caf" ? 1 : 2
                try PCMTestFiles.write(url, settings: settings, frames: 2_000, channels: channels, rate: name == "16le.caf" ? 22_050 : 44_100)
                files.append((name, try Data(contentsOf: url)))
            }
            files.append(("AIFF SSND before COMM", PCMTestFiles.aiff([PCMTestFiles.ssnd(Self.pcm16, offset: 3), Self.comm16], aifc: false)))
            files.append(("WAV odd chunks", PCMTestFiles.wav([.init("JUNK", Data(count: 3)), Self.fmt16, .init("LIST", Data(count: 5)), .init("data", Self.pcm16)])))
            files.append(("WAV open data", PCMTestFiles.wav([Self.fmt16, .init("data", Self.pcm16, claimedSize: 0)])))
            for (name, file) in files {
                let whole = Self.walk(file)
                #expect(Self.frames(whole) != nil, "\(name): \(whole)")
                for piece in 1...3 {
                    #expect(Self.walk(file, piece: piece) == whole, "\(name) in pieces of \(piece)")
                }
            }
        }
    }

    // MARK: - Sizes no file can have

    enum Outcome: Equatable {
        case frames(Int64)
        case failure(EngineFailure)
    }

    @Test func sizesNoFileCanHaveAreAFailureOrACorrectWalkNeverATrap() {
        let caf = PCMTestFiles.caf
        let cases: [(String, Data, Outcome)] = [
            ("CAF desc of Int64.max", caf([.init("desc", Self.desc16.body, claimedSize: .max), PCMTestFiles.cafData(Self.pcm16)]), .failure(.unreadable(.pcm, .noAudio))),
            ("CAF desc of Int64.min", caf([.init("desc", Self.desc16.body, claimedSize: .min), PCMTestFiles.cafData(Self.pcm16)]), .failure(.unreadable(.pcm, .damagedHeader))),
            ("CAF skipped chunk of Int64.max", caf([Self.desc16, .init("free", Data(count: 4), claimedSize: .max), PCMTestFiles.cafData(Self.pcm16)]),
             .failure(.unreadable(.pcm, .noAudio))),
            ("CAF skipped chunk of Int64.max - 11", caf([Self.desc16, .init("free", Data(count: 4), claimedSize: .max - 11), PCMTestFiles.cafData(Self.pcm16)]),
             .failure(.unreadable(.pcm, .noAudio))),
            ("CAF data of Int64.max", caf([Self.desc16, PCMTestFiles.cafData(Self.pcm16, claimedSize: .max)]), .frames(100)),
            ("CAF data of Int64.min", caf([Self.desc16, PCMTestFiles.cafData(Self.pcm16, claimedSize: .min)]), .frames(100)),
            ("WAV skipped chunk of 0xFFFFFFFF", PCMTestFiles.wav([Self.fmt16, .init("LIST", Data(count: 4), claimedSize: 0xFFFF_FFFF), .init("data", Self.pcm16)]),
             .failure(.unreadable(.pcm, .noAudio))),
            ("WAV fmt of 0xFFFFFFFF", PCMTestFiles.wav([.init("fmt ", Self.fmt16.body, claimedSize: 0xFFFF_FFFF), .init("data", Self.pcm16)]),
             .failure(.unreadable(.pcm, .noAudio))),
            ("WAV data of 0xFFFFFFFE", PCMTestFiles.wav([Self.fmt16, .init("data", Self.pcm16, claimedSize: 0xFFFF_FFFE)]), .frames(100)),
            ("RIFF size 0xFFFFFFFF", PCMTestFiles.wav([Self.fmt16, .init("data", Self.pcm16)], riffSize: 0xFFFF_FFFF), .frames(100)),
            ("AIFF skipped chunk of 0xFFFFFFFF", PCMTestFiles.aiff([Self.comm16, .init("NAME", Data(count: 4), claimedSize: 0xFFFF_FFFF), PCMTestFiles.ssnd(Self.pcm16)], aifc: false),
             .failure(.unreadable(.pcm, .noAudio))),
            ("AIFF SSND of 0xFFFFFFFF", PCMTestFiles.aiff([Self.comm16, .init("SSND", PCMTestFiles.big(0, 8) + Self.pcm16, claimedSize: 0xFFFF_FFFF)], aifc: false),
             .frames(100)),
            ("AIFF SSND offset of 0xFFFFFFFF", PCMTestFiles.aiff([Self.comm16, .init("SSND", PCMTestFiles.big(0xFFFF_FFFF, 4) + PCMTestFiles.big(0, 4) + Self.pcm16,
                                                                                    claimedSize: 0xFFFF_FFFF)], aifc: false), .failure(.unreadable(.pcm, .damagedHeader))),
            ("AIFF COMM of 0xFFFFFFFF", PCMTestFiles.aiff([.init("COMM", Self.comm16.body, claimedSize: 0xFFFF_FFFF), PCMTestFiles.ssnd(Self.pcm16)], aifc: false),
             .failure(.unreadable(.pcm, .noAudio))),
            ("FORM size 0xFFFFFFFF", PCMTestFiles.aiff([Self.comm16, PCMTestFiles.ssnd(Self.pcm16)], aifc: false, formSize: 0xFFFF_FFFF), .frames(100)),
            ("AIFF COMM frames 0xFFFFFFFF", PCMTestFiles.aiff([PCMTestFiles.comm(channels: 2, frames: 0xFFFF_FFFF, bits: 16, rate: 44_100), PCMTestFiles.ssnd(Self.pcm16)], aifc: false),
             .frames(100)),
        ]
        for (name, file, expected) in cases {
            for piece in [nil, 5] {
                let outcome: Outcome? = switch Self.walk(file, piece: piece) {
                case .done(let layout): .frames(layout.frameCount)
                case .failed(let failure): .failure(failure)
                case .need: nil
                }
                #expect(outcome == expected, "\(name), pieces of \(piece.map(String.init) ?? "all")")
            }
            // The start of a file that claims to be as long as can be: no trap.
            var long = PCMHeaderWalk(fileLength: .max)
            _ = long.feed(file.prefix(40), at: 0)
            _ = Self.walk(file.prefix(40))
        }
    }

    // MARK: - WAV data of size 0 or 0xFFFFFFFF

    /// "To the end of the file" only when the RIFF size agrees (a streaming writer's 0,
    /// `0xFFFFFFFF`, or a size that ends at the data's head) or no chunk's head follows; a real
    /// empty data chunk followed by other chunks is no audio, never those chunks as noise.
    @Test func aWAVDataOfSizeZeroOrAllOnesRunsToTheEndOnlyWhenNothingElseFollows() {
        let list = PCMTestFiles.Chunk("LIST", PCMTestFiles.ascii("INFOISFT") + PCMTestFiles.little(6, 4) + PCMTestFiles.ascii("Lavf60"))
        let id3 = PCMTestFiles.Chunk("id3 ", Data(repeating: 0x33, count: 64))
        let cases: [(String, Data, PCMHeaderWalk.Step)] = [
            ("empty data, then LIST", PCMTestFiles.wav([Self.fmt16, .init("data", Data()), list]), .failed(.unreadable(.pcm, .noAudio))),
            ("open data, then id3", PCMTestFiles.wav([Self.fmt16, .init("data", Data(), claimedSize: 0xFFFF_FFFF), id3]), .failed(.unreadable(.pcm, .noAudio))),
            ("empty data at the end", PCMTestFiles.wav([Self.fmt16, .init("data", Data())]), .failed(.unreadable(.pcm, .noAudio))),
        ]
        for (name, file, expected) in cases {
            #expect(Self.walk(file) == expected, "\(name)")
        }
        let open: [(String, Data)] = [
            ("data 0, RIFF 0", PCMTestFiles.wav([Self.fmt16, .init("data", Self.pcm16, claimedSize: 0)], riffSize: 0)),
            ("data and RIFF 0xFFFFFFFF", PCMTestFiles.wav([Self.fmt16, .init("data", Self.pcm16, claimedSize: 0xFFFF_FFFF)], riffSize: 0xFFFF_FFFF)),
            ("data 0, RIFF to the data's head", PCMTestFiles.wav([Self.fmt16, .init("data", Self.pcm16, claimedSize: 0)], riffSize: 36)),
            ("data 0, RIFF right, audio after", PCMTestFiles.wav([Self.fmt16, .init("data", Self.pcm16, claimedSize: 0)])),
        ]
        for (name, file) in open {
            #expect(Self.frames(Self.walk(file)) == Int64(100), "\(name)")
        }
        // A streaming writer that never knew either size: what follows the data's head is audio
        // to the end of the file, a chunk after it too (its 26 bytes are 6 frames more).
        let unknown = PCMTestFiles.wav([Self.fmt16, .init("data", Self.pcm16, claimedSize: 0xFFFF_FFFF), list], riffSize: 0xFFFF_FFFF)
        #expect(Self.frames(Self.walk(unknown)) == Int64(106))
    }

    // MARK: - AIFC widths

    /// `in24` and `in32` name the width (3 and 4 bytes): `in32` of 24 bits is 24 bits
    /// left-justified in 4 bytes; more bits than the width are refused.
    @Test func aifcIntegerTypesNameTheirWidth() async throws {
        let audio = PCMTestFiles.integers(frames: 500, channels: 2, bits: 24, bytes: 4, bigEndian: true)
        let in32 = PCMTestFiles.aiff([PCMTestFiles.comm(channels: 2, frames: 500, bits: 24, rate: 44_100, compression: "in32"), PCMTestFiles.ssnd(audio.data)], aifc: true)
        try await TemporaryFolder.with { folder in
            let url = folder.appending(path: "in32.aifc")
            try in32.write(to: url)
            let decoded = try await PCMTestFiles.decode(url)
            #expect(decoded.track.totalSamples == 500)
            #expect(decoded.track.bitsPerChannel == 32)
            #expect(decoded.track.trackFormat.bitsPerSample == 24)
            #expect(EngineValues.difference(decoded.values, audio.expected) == nil)

            let refused: [(String, Data)] = [
                ("in24 of 32 bits", PCMTestFiles.aiff([PCMTestFiles.comm(channels: 2, frames: 100, bits: 32, rate: 44_100, compression: "in24"),
                                                      PCMTestFiles.ssnd(Data(count: 600))], aifc: true)),
                ("fl32 of 64 bits", PCMTestFiles.aiff([PCMTestFiles.comm(channels: 2, frames: 100, bits: 64, rate: 44_100, compression: "fl32"),
                                                      PCMTestFiles.ssnd(Data(count: 800))], aifc: true)),
            ]
            for (name, file) in refused {
                #expect(try await PCMTestFiles.openFailure(file, in: folder) == .unreadable(.pcm, .unsupportedEncoding), "\(name)")
            }
        }
    }
}
