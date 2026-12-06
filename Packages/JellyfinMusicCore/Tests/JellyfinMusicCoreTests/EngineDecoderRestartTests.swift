import Foundation
@testable import JellyfinMusicCore
import Testing

/// A start at a song's first sample after other audio of it was decoded (a seek to 0:00 in place,
/// the Previous button): the samples have to be those of the first decode. Found in Phase 35's
/// increment 6: for AAC from `ffmpeg`'s own encoder (what the server's converted song is), Apple's
/// decoder gives other samples after any start that isn't a new decoder at the stream's first
/// packet, a reset decoder and a new one alike, and no number of packets decoded before the
/// target brings them back to the continuous decode (the review's measurement on generated
/// streams: nothing at 256 kbit/s, 500 to 1,100 of 32,768 at 128 kbit/s on pink noise, 100 to 400
/// for a few packets at 48 kbit/s; these fixtures, a tone with noise bursts: up to 15). MP3,
/// Apple's AAC and Apple Lossless don't have it. So a start at packet 0 makes a new decoder
/// (`EngineDecodeCursor.reset(at:)`) and is exact here; a start further in is a seek, whose
/// position is exact and whose values are within a tolerance that depends on the encoder and the
/// bit rate. Every reader that decodes with Apple's converter is checked.
@Suite("A decoder started again at a song's start")
struct EngineDecoderRestartTests {
    /// Decodes the first samples on a new reader, then audio from the song's middle, then the
    /// starts again, and gives the largest difference of each restart to the first decode.
    static func restarts(_ track: EngineTrack, targets: [Int64]) async throws -> [(target: Int64, first: Int64?, difference: Int32?)] {
        let span: Int64 = 8_192
        let reference = try await EngineTrackDriver.decode(track, from: 0, count: span + (targets.max() ?? 0))
        var found: [(Int64, Int64?, Int32?)] = []
        let middle = max(span * 2, track.totalSamples / 2)
        for target in targets {
            _ = try await EngineTrackDriver.decode(track, from: middle, count: 4_096)
            let again = try await EngineTrackDriver.decode(track, from: target, count: span)
            let want = AudioStreamTestFiles.slice(reference.values, target..<target + span)
            found.append((target, again.first, AudioStreamTestFiles.largestDifference(again.values, want)))
        }
        return found
    }

    static let targets: [Int64] = [0, 512, 1_024, 1_500, 2_048, 4_096]

    /// A start at sample 0 begins with the song's first packet on every reader: there the samples
    /// are exactly the first decode's. A start further in is a seek like any other (the readers'
    /// own tolerances: HE-AAC's and `ffmpeg`'s AAC aren't bit-exact after one).
    static func allowed(at target: Int64, seekTolerance: Int32) -> Int32 { target == 0 ? 0 : seekTolerance }

    @Test(arguments: AudioStreamFixture.allNames + [AudioStreamFixture.adtsFF])
    func anMP3OrADTSSongStartedAgainGivesTheFirstDecodesSamples(_ name: String) async throws {
        let fixture = try AudioStreamFixture.load(name)
        try await TemporaryFolder.with { folder in
            let url = try EngineAudioStreamReaderTests.written(fixture, in: folder)
            let source = try LocalFileSource(url: url)
            let header = try await fixture.kind.open(source, filling: true)
            let track = try EngineTrack(song: EngineSong(tag: 1, source: source, reader: fixture.kind), header: header)
            for restart in try await Self.restarts(track, targets: Self.targets) {
                #expect(restart.first == restart.target, "\(name) at \(restart.target)")
                let difference = try #require(restart.difference, "\(name) at \(restart.target): another number of samples")
                // `ffmpeg`'s AAC after a seek: other values than the continuous decode (see the suite's
                // note); up to 1,100 of 32,768 measured on pink noise at 128 kbit/s, the fixture's rate.
                let seekTolerance: Int32 = name == AudioStreamFixture.adtsFF ? 2_000 : EngineAudioStreamReaderTests.tolerance(fixture)
                #expect(difference <= Self.allowed(at: restart.target, seekTolerance: seekTolerance), "\(name) at \(restart.target): \(difference) LSB")
            }
            await source.close()
        }
    }

    @Test(arguments: [
        AudioFileFixture.afAAC, AudioFileFixture.ffAACFast, AudioFileFixture.ffAACEnd, AudioFileFixture.afHE, AudioFileFixture.afHEv2,
        AudioFileFixture.afALAC16, AudioFileFixture.afALAC24, AudioFileFixture.ffALAC, AudioFileFixture.mov,
        AudioFileFixture.cafAAC, AudioFileFixture.cafALAC, AudioFileFixture.ffCAF,
    ])
    func anMP4OrCAFSongStartedAgainGivesTheFirstDecodesSamples(_ name: String) async throws {
        let fixture = try AudioFileFixture.load(name)
        try await TemporaryFolder.with { folder in
            let url = try fixture.write(in: folder)
            let source = try LocalFileSource(url: url)
            let header = try await fixture.kind.open(source, filling: true)
            let track = try EngineTrack(song: EngineSong(tag: 1, source: source, reader: fixture.kind), header: header)
            let tolerance = EngineAudioFileReaderTests.tolerance(fixture)
            for restart in try await Self.restarts(track, targets: Self.targets) {
                #expect(restart.first == restart.target, "\(name) at \(restart.target)")
                let difference = try #require(restart.difference, "\(name) at \(restart.target): another number of samples")
                #expect(difference <= Self.allowed(at: restart.target, seekTolerance: tolerance), "\(name) at \(restart.target): \(difference) LSB")
            }
            await source.close()
        }
    }
}
