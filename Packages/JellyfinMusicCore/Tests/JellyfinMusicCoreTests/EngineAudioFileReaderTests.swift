import AudioToolbox
import AVFoundation
import Foundation
@testable import JellyfinMusicCore
import Testing

/// The Apple-parser reader of the MP4 family and CAF with AAC or Apple Lossless (Phase 35,
/// increment 5b) on generated files (`scripts/make_mp4_fixtures.py`): every sample compared with
/// Apple's own read of the same file (`AVAudioFile`; a MOV with its M4A twin's, which Apple's file
/// reading takes and its stream parser doesn't), exact totals and seeks, both `moov` layouts, the
/// MOV rewrite, the box walk's bounds, damage as a failure.
@Suite("Apple-parser MP4 and CAF reader")
struct EngineAudioFileReaderTests {
    /// Not bit-exact after a seek, by a few LSB: HE-AAC's decoder (its SBR part; v2 as well, once
    /// the 80 packets before the target have given its parametric stereo), and the AAC of
    /// ffmpeg's own encoder (measured up to 10 here; the research's ±1–2 at any pre-roll, its noise
    /// substitution's random noise starting afresh at a reset). Apple's AAC and Apple Lossless are
    /// exact.
    static func tolerance(_ fixture: AudioFileFixture) -> Int32 {
        if fixture.isHighEfficiency { return 32 }
        return [AudioFileFixture.ffAACEnd, AudioFileFixture.ffAACFast, AudioFileFixture.twoTracks, AudioFileFixture.chapters,
                AudioFileFixture.mp4, AudioFileFixture.mov, AudioFileFixture.videoMP4, AudioFileFixture.videoMOV].contains(fixture.name) ? 16 : 0
    }

    @Test(arguments: AudioFileFixture.appleReadable)
    func everyFileDecodesToApplesSamplesWithItsExactTotal(_ name: String) async throws {
        let fixture = try AudioFileFixture.load(name)
        try await TemporaryFolder.with { folder in
            let url = try fixture.write(in: folder)
            let apple = try AudioFileTestFiles.appleRead(url, bits: fixture.outputBits)
            let decoded = try await AudioFileTestFiles.decode(url, kind: fixture.kind)
            #expect(decoded.track.totalSamples == fixture.totalSamples, "\(name)")
            #expect(decoded.track.sampleRate == fixture.listing.sampleRate)
            #expect(decoded.track.bitsPerChannel == fixture.outputBits)
            // The source's own bits for Apple Lossless (the log's), none for AAC.
            #expect(decoded.track.trackFormat.bitsPerSample == (name.contains("alac") ? fixture.listing.bits : 0), "\(name)")
            #expect(decoded.first == 0)
            #expect(apple.frames == fixture.totalSamples)
            #expect(EngineValues.difference(decoded.values, apple.values) == nil, "\(name)")
            let layout = try #require(decoded.header as? EngineAudioFileLayout)
            #expect(layout.priming == fixture.priming, "\(name)")
            // `ffmpeg`'s CAF has its packet table after its audio, as the others a `moov`.
            #expect(layout.movieAtEnd == (fixture.listing.moovAtEnd ?? (name == AudioFileFixture.ffCAF)), "\(name)")
        }
    }

    /// What each open says for the log: where `moov` is and how long, and where the total is from
    /// (Apple's packet table, made from `iTunSMPB` or the edit list; `stts` for `ffmpeg`'s Apple
    /// Lossless, which has none). Numbers and words only.
    @Test func theOpenSaysWhereTheHeaderIsAndWhereTheTotalIsFrom() async throws {
        let expected = [
            AudioFileFixture.afAAC: "mp4 moov 1366 bytes before mdat; total 132300 priming 2112 from the packet table",
            AudioFileFixture.ffAACEnd: "mp4 moov 1286 bytes after mdat; total 132300 priming 1024 from the packet table",
            AudioFileFixture.afHE: "mp4 moov 1129 bytes before mdat; total 132300 priming 4224 from the packet table",
            AudioFileFixture.ffALAC: "mp4 moov 734 bytes after mdat; total 44100 priming 0 from stts",
            AudioFileFixture.mov: "mp4 moov 1345 bytes after mdat, mov sound description rewritten; total 132300 priming 1024 from the packet table",
            AudioFileFixture.cafALAC: "caf header 4096 bytes; total 44100 priming 0 from the packet table",
            AudioFileFixture.ffCAF: "caf header 189 bytes, packet table 58 bytes after the audio; total 44100 priming 0 from the packet table",
        ]
        try await TemporaryFolder.with { folder in
            for (name, note) in expected {
                let fixture = try AudioFileFixture.load(name)
                let decoded = try await AudioFileTestFiles.decode(try fixture.write(in: folder), kind: fixture.kind, count: 1)
                #expect(decoded.header.openNote == note, "\(name): \(decoded.header.openNote ?? "none")")
            }
        }
    }

    /// QuickTime's MOV: Apple's stream parser refuses it as it is; its `moov` rewritten (the user's
    /// answer A), it reads the same packets as the M4A made by the same encoder from the same
    /// samples.
    @Test func aMOVDecodesAsItsM4ATwin() async throws {
        let mov = try AudioFileFixture.load(AudioFileFixture.mov)
        let twin = try AudioFileFixture.load(AudioFileFixture.ffAACEnd)
        try await TemporaryFolder.with { folder in
            let expected = try await AudioFileTestFiles.decode(try twin.write(in: folder), kind: .mp4).values
            let decoded = try await AudioFileTestFiles.decode(try mov.write(in: folder), kind: .mp4)
            #expect(decoded.track.totalSamples == 132_300)
            #expect(decoded.values == expected)
        }
    }

    /// Seeks: the first PCM at the asked sample, the samples of a decode from the start.
    @Test(arguments: AudioFileFixture.allNames)
    func aSeekLandsOnTheAskedSampleWithTheSamplesOfADecodeFromTheStart(_ name: String) async throws {
        let fixture = try AudioFileFixture.load(name)
        try await TemporaryFolder.with { folder in
            let url = try fixture.write(in: folder)
            let whole = try await AudioFileTestFiles.decode(url, kind: fixture.kind).values
            let channels = fixture.listing.channels
            let total = fixture.totalSamples
            for target in [Int64(1), 1_023, 1_024, 4_099, total / 2 + 7, total - 1_000, total - 1] {
                let decoded = try await AudioFileTestFiles.decode(url, kind: fixture.kind, from: target, count: 3_000)
                #expect(decoded.first == target, "\(name) at \(target)")
                let expected = AudioStreamTestFiles.slice(whole, target..<min(total, target + 3_000), channels: channels)
                let largest = try #require(AudioStreamTestFiles.largestDifference(decoded.values, expected), "\(name) at \(target)")
                #expect(largest <= Self.tolerance(fixture), "\(name) at \(target): \(largest)")
            }
            let past = try await AudioFileTestFiles.decode(url, kind: fixture.kind, from: total, count: 10)
            #expect(past.first == nil && past.values.isEmpty)
        }
    }

    /// Every packet's bytes in the file, as the reader reports them with its PCM (the log's "landing
    /// frame at byte"): where Apple's file reading finds that packet, also for a packet split
    /// between two pieces given to the parser (Apple Lossless packets of 12 KB in pieces of 64 KiB).
    @Test(arguments: [AudioFileFixture.afAAC, AudioFileFixture.afALAC24])
    func thePacketsBytesAreWhereApplesFileReadingFindsThem(_ name: String) async throws {
        let fixture = try AudioFileFixture.load(name)
        try await TemporaryFolder.with { folder in
            let url = try fixture.write(in: folder)
            let source = try LocalFileSource(url: url)
            let track = try EngineTrack(song: EngineSong(tag: 1, source: source, reader: .mp4), header: try await EngineReaderKind.mp4.open(source, filling: true))
            var places: [Int64: Int64] = [:]
            let perPacket = Int64(track.trackFormat.largestPacketSamples)
            let priming = fixture.priming
            track.start(at: 0)
            loop: while true {
                switch track.next() {
                case .pcm(let pcm):
                    // The packet's first decoded sample, counted from the file's first packet.
                    let packet = (pcm.frame.firstSample + priming) / perPacket
                    places[packet] = pcm.frame.offset
                case .needs(let range):
                    let fetched = try await EngineTrack.fetch(range, from: source)
                    try track.supply(fetched)
                case .end: break loop
                case .failed(let failure): throw failure
                }
            }
            await source.close()
            #expect(places.count >= 9, "\(places.count)")
            // The first AAC packet of `afconvert`'s (6 bytes, which decode to nothing) is found more
            // than once in the file: left out.
            for (packet, place) in places.sorted(by: { $0.key < $1.key }) where !(name == AudioFileFixture.afAAC && packet == 0) {
                let found = try AudioFileTestFiles.packetOffset(url, packet: packet)
                #expect(found == Int64(place), "\(name) packet \(packet)")
            }
        }
    }

    /// `secondsArrived`: the bytes that have arrived past the next one to read, at the file's bytes
    /// per second of audio (the audio's own bytes, or the bytes up to the last packet when a second
    /// track's packets lie between this one's); without end once the bytes reach the file's end,
    /// and once every packet has come out of the parser, whatever follows the audio in the file.
    @Test func theSecondsArrivedCountTheFilesBytesAheadAndEndWithTheLastPacket() async throws {
        func snapshot(_ arrived: Range<Int64>, of length: Int64) -> EngineByteSnapshot {
            EngineByteSnapshot(
                totalLength: length, cachedRanges: [arrived], bytesReceived: Int64(arrived.count), bytesFromNetwork: Int64(arrived.count), requestCount: 1,
                isFetching: true, isComplete: false, lastFailure: nil, retryCount: 0, pendingRetryDelay: nil, lastDataAt: nil
            )
        }
        try await TemporaryFolder.with { folder in
            for name in [AudioFileFixture.afAAC, AudioFileFixture.twoTracks, AudioFileFixture.ffAACEnd] {
                let fixture = try AudioFileFixture.load(name)
                let length = Int64(fixture.data.count)
                let source = try LocalFileSource(url: try fixture.write(in: folder))
                let header = try await EngineReaderKind.mp4.open(source, filling: true)
                let layout = try #require(header as? EngineAudioFileLayout)
                let track = try EngineTrack(song: EngineSong(tag: 1, source: source, reader: .mp4), header: header)

                let parser = try #require(EngineAudioStreamParser(hint: layout.fileType))
                #expect(parser.parse(layout.parserHeader))
                let own = try #require(parser.audioByteCount)
                let last = try #require(parser.seek(toPacket: Int64(layout.packetCount - 1))).offset
                // Only the file of two tracks has more bytes before its last packet than its audio's own.
                #expect((last > own) == (name == AudioFileFixture.twoTracks), "\(name): \(last) \(own)")
                let seconds = Double(layout.packetCount * layout.framesPerPacket) / 44_100
                #expect(abs(layout.bytesPerSecond * seconds - Double(max(own, last))) < 0.001, "\(name)")

                track.start(at: 0)
                let start = layout.audioStart
                #expect(track.secondsArrived(in: snapshot(0..<start, of: length)) == 0, "\(name)")
                let some = track.secondsArrived(in: snapshot(0..<start + 5_000, of: length))
                #expect(abs(some - 5_000 / layout.bytesPerSecond) < 1e-9, "\(name)")
                #expect(track.secondsArrived(in: snapshot(0..<length, of: length)) == .infinity, "\(name)")
                // All but the last sample decoded, the file's last 100 bytes said to be missing:
                // where the `moov` is at the end they are part of it, and nothing is waited for.
                let (_, values) = try await EngineTrackDriver.decode(track, from: 0, count: fixture.totalSamples - 1)
                #expect(values.count == Int(fixture.totalSamples - 1) * 2, "\(name)")
                if layout.movieAtEnd {
                    #expect(track.secondsArrived(in: snapshot(0..<length - 100, of: length)) == .infinity, "\(name)")
                }
                await source.close()
            }
        }
    }

    // MARK: - Layouts Apple's parser reads by the sample table

    /// An empty first `mdat` and the audio in a second one (the `free` box before `mdat` renamed):
    /// the walk takes the first `mdat`'s head, and the audio is found by the sample table.
    @Test func theAudioInASecondMdatIsFoundByTheSampleTable() async throws {
        let fixture = try AudioFileFixture.load(AudioFileFixture.ffAACFast)
        let twice = try AudioFileTestFiles.renamingBox(fixture.data, "free", to: "mdat")
        #expect(AudioFileTestFiles.boxTypes(twice) == ["ftyp", "moov", "mdat", "mdat"])
        try await TemporaryFolder.with { folder in
            let expected = try await AudioFileTestFiles.decode(try fixture.write(in: folder), kind: .mp4).values
            let url = folder.appending(path: "twice.m4a")
            try twice.write(to: url)
            let decoded = try await AudioFileTestFiles.decode(url, kind: .mp4)
            #expect(decoded.track.totalSamples == 132_300)
            #expect(decoded.values == expected)
        }
    }

    /// A packet table whose priming fits but whose valid frames the packets can't hold (the count
    /// in `iTunSMPB` made larger): the priming is kept, and the total is the sound track's own
    /// length by `stts` when that is shorter than the packets' room (exact for Apple Lossless, whose
    /// last packet is short), else the packets' room (AAC, whose `stts` counts every packet whole).
    @Test func aPacketTableWithTooManyValidFramesEndsAtTheTracksLengthOrThePackets() async throws {
        try await TemporaryFolder.with { folder in
            for (name, valid, total, priming, origin) in [
                (AudioFileFixture.afALAC16, "000000000000AC44", Int64(44_100), Int64(0), "the packet table's priming and stts"),
                (AudioFileFixture.afAAC, "00000000000204CC", Int64(132 * 1_024 - 2_112), Int64(2_112), "the packet table's priming and the packets"),
            ] {
                let fixture = try AudioFileFixture.load(name)
                let whole = try await AudioFileTestFiles.decode(try fixture.write(in: folder), kind: .mp4).values
                let url = folder.appending(path: "valid-\(name).m4a")
                try AudioFileTestFiles.replacing(fixture.data, valid, with: "00000000FFFFFFF0").write(to: url)
                let decoded = try await AudioFileTestFiles.decode(url, kind: .mp4)
                let layout = try #require(decoded.header as? EngineAudioFileLayout)
                #expect(layout.priming == priming && layout.totalSamples == total, "\(name): \(layout.totalSamples) \(layout.priming)")
                #expect(layout.note?.hasSuffix("total \(total) priming \(priming) from \(origin)") == true, "\(layout.note ?? "none")")
                #expect(decoded.track.totalSamples == total, "\(name)")
                #expect(EngineValues.difference(Array(decoded.values.prefix(whole.count)), whole) == nil, "\(name)")
                #expect(decoded.values.count == Int(total) * 2, "\(name)")
            }
        }
    }

    /// AAC in an MP4 file with neither `iTunSMPB` nor an edit list (each renamed away here): Apple's
    /// parser has no packet table, and the reader does as Apple's file reading does (the user's
    /// answer of 2026-11-24, "Follow Apple: skip 2112"): 2112 samples of the base layer are priming
    /// (twice as many decoded ones for HE-AAC and HE-AAC v2) and every sample after them plays, so
    /// its total and its samples are `AVAudioFile`'s.
    @Test(arguments: [AudioFileFixture.afAAC, AudioFileFixture.afHE, AudioFileFixture.afHEv2, AudioFileFixture.ffAACFast])
    func anAACFileWithoutGaplessInformationFollowsApplesPriming(_ name: String) async throws {
        let fixture = try AudioFileFixture.load(name)
        let isApples = name != AudioFileFixture.ffAACFast
        let plain = try isApples
            ? AudioFileTestFiles.replacing(fixture.data, "iTunSMPB", with: "iTunXXXX") : AudioFileTestFiles.replacing(fixture.data, "edts", with: "free")
        try await TemporaryFolder.with { folder in
            let url = folder.appending(path: "plain.m4a")
            try plain.write(to: url)
            let decoded = try await AudioFileTestFiles.decode(url, kind: .mp4)
            let layout = try #require(decoded.header as? EngineAudioFileLayout)
            let scale: Int64 = fixture.isHighEfficiency ? 2 : 1
            let all = Int64(layout.packetCount * layout.framesPerPacket)
            #expect(layout.priming == 2_112 * scale, "\(name)")
            #expect(decoded.track.totalSamples == all - 2_112 * scale, "\(name)")
            let apple = try AudioFileTestFiles.appleRead(url, bits: 16)
            #expect(apple.frames == decoded.track.totalSamples, "\(name): Apple's \(apple.frames)")
            #expect(EngineValues.difference(decoded.values, apple.values) == nil, "\(name)")
            #expect(decoded.header.openNote?.hasSuffix(
                "; total \(all - 2_112 * scale) priming \(2_112 * scale) from the packets, Apple's priming for AAC without gapless information"
            ) == true, "\(decoded.header.openNote ?? "none")")
            // A seek lands on the asked sample of that count.
            let target = decoded.track.totalSamples / 2 + 3
            let seek = try await AudioFileTestFiles.decode(url, kind: .mp4, from: target, count: 1_500)
            #expect(seek.first == target, "\(name)")
            let expected = AudioStreamTestFiles.slice(decoded.values, target..<target + 1_500)
            let largest = try #require(AudioStreamTestFiles.largestDifference(seek.values, expected), "\(name)")
            #expect(largest <= Self.tolerance(fixture), "\(name): \(largest)")
        }
        // The numbers for Apple's own AAC file: 132 packets, 135,168 samples, 133,056 after 2112.
        if name == AudioFileFixture.afAAC { #expect(fixture.totalSamples == 132_300, "with its `iTunSMPB`") }
    }

    /// Apple Lossless whose total nothing gives (no packet table, and a media time scale that
    /// isn't the sample rate, so `stts` isn't taken): every packet's samples until the decoder
    /// cuts the last packet itself; the song ends there and its total is corrected.
    @Test func appleLosslessWithoutATotalEndsWhereItsLastPacketEnds() async throws {
        let fixture = try AudioFileFixture.load(AudioFileFixture.ffALAC)
        // The time scale 44100 becomes 44101.
        let data = try AudioFileTestFiles.withoutATotal(fixture.data)
        try await TemporaryFolder.with { folder in
            let expected = try await AudioFileTestFiles.decode(try fixture.write(in: folder), kind: .mp4).values
            let url = folder.appending(path: "scale.m4a")
            try data.write(to: url)
            let source = try LocalFileSource(url: url)
            let header = try await EngineReaderKind.mp4.open(source, filling: true)
            let track = try EngineTrack(song: EngineSong(tag: 1, source: source, reader: .mp4), header: header)
            #expect(track.totalSamples == 11 * 4_096, "every packet's samples at the open")
            let (first, values) = try await EngineTrackDriver.decode(track, from: 0, count: .max)
            await source.close()
            #expect(first == 0)
            #expect(values == expected)
            #expect(track.totalSamples == 44_100, "corrected at the end")
        }
    }

    // MARK: - Damage

    /// Decodes the file at `url` from its start until it ends or fails.
    static func decodeUntilItStops(_ url: URL, kind: EngineReaderKind = .mp4) async throws -> (values: [Int32], failure: EngineFailure?) {
        let source = try LocalFileSource(url: url)
        let header = try await kind.open(source, filling: true)
        let track = try EngineTrack(song: EngineSong(tag: 1, source: source, reader: kind), header: header)
        var values: [Int32] = []
        var failure: EngineFailure?
        track.start(at: 0)
        loop: while true {
            switch track.next() {
            case .pcm(let pcm): values += EngineValues.values(pcm.bytes, bytesPerValue: track.bitsPerChannel / 8)
            case .needs(let range):
                do {
                    let fetched = try await EngineTrack.fetch(range, from: source)
                    try track.supply(fetched)
                } catch {
                    failure = EngineFailure(error)
                    break loop
                }
            case .end: break loop
            case .failed(let found):
                failure = found
                break loop
            }
        }
        await source.close()
        return (values, failure)
    }

    /// Damage in the audio of an AAC file (a packet's bytes noise): Apple's decoder gives another
    /// number of samples; the reader fails after only good samples, never a skip. No garbage came
    /// out for this noise (one seed): a damaged packet that happens to decode to its right number
    /// of samples can't be told from a good one (the research's finding), for AAC as for others.
    @Test func noiseInAnAACPacketFailsAsDamage() async throws {
        let fixture = try AudioFileFixture.load(AudioFileFixture.afAAC)
        try await TemporaryFolder.with { folder in
            let whole = try await AudioFileTestFiles.decode(try fixture.write(in: folder), kind: .mp4).values
            var data = fixture.data
            var state: UInt32 = 7
            for i in data.count / 2..<data.count / 2 + 400 {
                state = state &* 1_103_515_245 &+ 12_345
                data[i] = UInt8(truncatingIfNeeded: state >> 16)
            }
            let url = folder.appending(path: "noise.m4a")
            try data.write(to: url)
            let (values, failure) = try await Self.decodeUntilItStops(url)
            #expect(failure == .unreadable(.mp4, .damagedAudio))
            #expect(!values.isEmpty)
            #expect(EngineValues.difference(values, Array(whole.prefix(values.count))) == nil)
        }
    }

    /// A file cut in its audio (`moov` first, so it still opens): the packets that are whole play,
    /// then the song fails as truncated; it never ends as if it were whole.
    @Test(arguments: [AudioFileFixture.afAAC, AudioFileFixture.afALAC16, AudioFileFixture.cafAAC])
    func aFileCutInItsAudioFailsAfterItsWholePackets(_ name: String) async throws {
        let fixture = try AudioFileFixture.load(name)
        try await TemporaryFolder.with { folder in
            let whole = try await AudioFileTestFiles.decode(try fixture.write(in: folder), kind: fixture.kind).values
            let url = folder.appending(path: "cut.\(fixture.fileExtension)")
            try fixture.data.prefix(fixture.data.count * 2 / 3).write(to: url)
            let (values, failure) = try await Self.decodeUntilItStops(url, kind: fixture.kind)
            #expect(failure == .unreadable(fixture.kind, .truncated), "\(name)")
            #expect(!values.isEmpty && values.count < whole.count, "\(name)")
            #expect(EngineValues.difference(values, Array(whole.prefix(values.count))) == nil, "\(name)")
        }
    }

    /// A file whose `moov` came after `mdat` and was cut off, garbage, and files of another kind:
    /// the open fails with the reader's words.
    @Test func filesThatAreNotWholeOrNotMP4FailTheirOpen() async throws {
        let end = try AudioFileFixture.load(AudioFileFixture.ffAACEnd)
        let cases: [(String, Data, EngineReaderKind, EngineFailure)] = [
            ("the moov cut off", end.data.prefix(30_000), .mp4, .unreadable(.mp4, .damagedHeader)),
            ("zeros", Data(count: 2_000), .mp4, .unreadable(.mp4, .notThisFormat)),
            ("an mp3", try AudioStreamFixture.load(AudioStreamFixture.vbr).data, .mp4, .unreadable(.mp4, .notThisFormat)),
            ("a few bytes", Data(count: 5), .mp4, .unreadable(.mp4, .notThisFormat)),
            ("an m4a as caf", end.data, .caf, .unreadable(.caf, .notThisFormat)),
            ("a few bytes as caf", Data(count: 20), .caf, .unreadable(.caf, .notThisFormat)),
        ]
        try await TemporaryFolder.with { folder in
            for (name, data, kind, expected) in cases {
                let url = folder.appending(path: "bad.bin")
                try data.write(to: url)
                let source = try LocalFileSource(url: url)
                var failure: EngineFailure?
                do { _ = try await kind.open(source, filling: true) } catch { failure = EngineFailure(error) }
                await source.close()
                #expect(failure == expected, "\(name)")
            }
        }
    }

    // MARK: - The box walk

    static func box(_ type: String, _ body: Data, size: UInt32? = nil) -> Data {
        PCMTestFiles.big(UInt64(size ?? UInt32(body.count + 8)), 4) + Data(type.utf8) + body
    }

    /// The walk given a whole file in memory: the boxes, and every range it asked for.
    static func walk(_ file: Data, fileLength: Int64? = nil) -> (step: EngineMP4Walk.Step, asked: [Range<Int64>]) {
        var walk = EngineMP4Walk(fileLength: fileLength ?? Int64(file.count))
        var asked: [Range<Int64>] = []
        while case .need(let range) = walk.step {
            asked.append(range)
            guard range.upperBound <= Int64(file.count) else { break }
            _ = walk.feed(file.subdata(in: Int(range.lowerBound)..<Int(range.upperBound)), at: range.lowerBound)
        }
        return (walk.step, asked)
    }

    @Test func theBoxWalkJumpsMdatAndFindsAMoovAfterIt() throws {
        let fixture = try AudioFileFixture.load(AudioFileFixture.ffAACEnd)
        let (step, asked) = Self.walk(fixture.data)
        guard case .done(let boxes) = step else {
            Issue.record("\(step)")
            return
        }
        #expect(boxes.moovAtEnd)
        // Only box heads were asked for: never a range inside mdat's body.
        let body = boxes.mdat.lowerBound + 16..<boxes.mdat.upperBound
        #expect(asked.count == 3, "ftyp; free and mdat (both heads in 16 bytes); moov: \(asked)")
        for range in asked { #expect(!body.contains(range.lowerBound) && range.count <= 16, "\(range)") }
    }

    @Test func theBoxWalkRefusesHostileSizes() {
        let ftyp = Self.box("ftyp", Data("M4A ".utf8) + Data(count: 4))
        let moov = Self.box("moov", Data(count: 100))
        let mdat = Self.box("mdat", Data(count: 200))
        func outcome(_ file: Data) -> EngineMP4Walk.Step { Self.walk(file).step }
        // A box shorter than its head; a size past the file (not mdat); a 64-bit size past it.
        #expect(outcome(ftyp + Self.box("moov", Data(), size: 4) + mdat) == .failed(.damagedHeader))
        #expect(outcome(ftyp + Self.box("moov", Data(count: 10), size: 1_000_000) + mdat) == .failed(.truncated))
        #expect(outcome(ftyp + mdat + PCMTestFiles.big(1, 4) + Data("free".utf8) + PCMTestFiles.big(UInt64.max, 8)) == .failed(.truncated))
        #expect(outcome(ftyp + mdat + PCMTestFiles.big(1, 4) + Data("free".utf8) + PCMTestFiles.big(15, 8)) == .failed(.damagedHeader))
        // A 64-bit size that fits is taken.
        let wide = PCMTestFiles.big(1, 4) + Data("mdat".utf8) + PCMTestFiles.big(16 + 50, 8) + Data(count: 50)
        guard case .done(let large) = outcome(ftyp + moov + wide) else {
            Issue.record("a 64-bit size")
            return
        }
        #expect(large.mdatHead == Int64(16))
        #expect(large.mdat.count == 66)
        // The first box isn't ftyp; a fragmented file; no moov; no mdat.
        #expect(outcome(moov + ftyp + mdat) == .failed(.notThisFormat))
        #expect(outcome(ftyp + moov + Self.box("moof", Data(count: 8)) + mdat) == .failed(.unsupportedEncoding))
        #expect(outcome(ftyp + mdat) == .failed(.damagedHeader))
        #expect(outcome(ftyp + moov) == .failed(.noAudio))
        // mdat of size 0 runs to the file's end; an mdat claiming more than the file is cut to it.
        guard case .done(let open) = outcome(ftyp + moov + Self.box("mdat", Data(count: 50), size: 0)) else {
            Issue.record("size 0")
            return
        }
        #expect(open.mdat.upperBound == Int64(ftyp.count + moov.count + 58))
        guard case .done(let cut) = outcome(ftyp + moov + Self.box("mdat", Data(count: 50), size: 9_999)) else {
            Issue.record("mdat past the end")
            return
        }
        #expect(cut.mdat.upperBound == Int64(ftyp.count + moov.count + 58))
        // More boxes than the walk takes; just as many as it takes.
        let free = Self.box("free", Data())
        let many = (0..<EngineMP4Walk.largestBoxCount).reduce(into: Data()) { data, _ in data.append(free) }
        #expect(outcome(ftyp + many + moov + mdat) == .failed(.damagedHeader))
        if case .done = outcome(ftyp + many.dropLast(3 * 8) + moov + mdat) {} else { Issue.record("256 boxes") }
    }

    /// A `moov` over the cap is refused from its head, in a file that is long enough to hold it
    /// (only its head is ever asked for), with a 32-bit or a 64-bit size; one at the cap isn't.
    @Test func aMoovOverTheCapIsRefusedBeforeItIsRead() {
        let ftyp = Self.box("ftyp", Data("M4A ".utf8) + Data(count: 4))
        let mdat = Self.box("mdat", Data(count: 200))
        let cap = EngineMP4Walk.largestMovie
        let over = PCMTestFiles.big(UInt64(cap + 1), 4) + Data("moov".utf8) + Data(count: 8)
        let wide = PCMTestFiles.big(1, 4) + Data("moov".utf8) + PCMTestFiles.big(UInt64.max, 8)
        let length = Int64(ftyp.count + mdat.count) + cap + 1
        for head in [over, wide] {
            let (step, asked) = Self.walk(ftyp + mdat + head, fileLength: length)
            #expect(step == .failed(.unsupportedEncoding))
            #expect(asked.allSatisfy { $0.count <= 16 && $0.upperBound <= Int64(ftyp.count + mdat.count + 16) }, "\(asked)")
        }
        // At the cap: the walk goes on (to the box after it, which this file's bytes don't hold).
        let atCap = PCMTestFiles.big(UInt64(cap), 4) + Data("moov".utf8) + Data(count: 8)
        if case .done(let boxes) = Self.walk(ftyp + mdat + atCap, fileLength: Int64(ftyp.count + mdat.count) + cap).step {
            #expect(boxes.moov.count == Int(cap))
        } else {
            Issue.record("a moov of the cap's size")
        }
        #expect(EngineMP4Walk.largestMovie == Int64(32 << 20))
    }

    /// Bytes that don't hold what the walk asked for (a source shorter than it said) fail it: it
    /// never asks for the same bytes twice.
    @Test func theWalksNeverAskTwiceForTheSameBytes() {
        var walk = EngineMP4Walk(fileLength: 1_000)
        #expect(walk.step == .need(0..<16))
        let short = walk.feed(Data(count: 4), at: 0)
        #expect(short == .failed(.truncated))
        let again = walk.feed(Data(count: 400), at: 0)
        #expect(again == .failed(.truncated), "a failure stays")
        var caf = EngineCAFWalk(fileLength: 1_000)
        #expect(caf.step == .need(0..<52))
        let shortCAF = caf.feed(Data(count: 30), at: 0)
        #expect(shortCAF == .failed(.truncated))
        #expect(EngineMP4Walk(fileLength: 7).step == .failed(.notThisFormat))
        #expect(EngineCAFWalk(fileLength: 51).step == .failed(.notThisFormat))
    }

    // MARK: - The sample tables

    /// The `moov` of a generated file.
    static func movie(of name: String) throws -> [UInt8] {
        let fixture = try AudioFileFixture.load(name)
        guard case .done(let boxes) = Self.walk(fixture.data).step else { throw AudioFileFixture.Missing(name: "\(name)'s boxes") }
        return [UInt8](fixture.data.subdata(in: Int(boxes.moov.lowerBound)..<Int(boxes.moov.upperBound)))
    }

    /// Sample tables that don't fit their boxes or each other are refused before Apple's parser
    /// gets them (it walks every sample a table claims: a `stsz` count of 4 billion kept
    /// `AudioFileStreamParseBytes` busy for minutes, found by fuzzing).
    @Test func sampleTablesThatDoNotFitAreRefused() throws {
        for name in AudioFileFixture.allNames where !name.hasPrefix("caf") {
            #expect(EngineMP4Movie.sampleTablesFit(try Self.movie(of: name), fileLength: 1 << 20), "\(name)")
        }
        let moov = try Self.movie(of: AudioFileFixture.afHE)
        func fits(_ box: String, _ offset: Int, _ value: UInt32, fileLength: Int64 = 1 << 20) throws -> Bool {
            var bytes = moov
            let type = try #require(Data(moov).range(of: Data(box.utf8))).lowerBound
            for i in 0..<4 { bytes[type + 4 + offset + i] = UInt8(truncatingIfNeeded: value >> UInt32(24 - 8 * i)) }
            return EngineMP4Movie.sampleTablesFit(bytes, fileLength: fileLength)
        }
        // The file has 68 samples in 7 chunks (`stsc`: 11 a chunk from chunk 1, 2 from chunk 7).
        #expect(EngineMP4Movie.big32(moov, try #require(Data(moov).range(of: Data("stsz".utf8))).lowerBound + 12) == Int64(68))
        // `stsz`: a count its box doesn't hold (what the fuzzing found), one more than the chunks hold.
        #expect(try !fits("stsz", 8, 0xFFFF_FFF0))
        #expect(try !fits("stsz", 8, 69))
        #expect(try fits("stsz", 8, 67))
        // One size for all samples: they have to fit in the file, and be no more than the cap.
        #expect(try fits("stsz", 4, 400), "68 samples of 400 bytes each fit a file of 1 MiB")
        #expect(try !fits("stsz", 4, 400, fileLength: 20_000))
        // `stco`, `stsc`, `stts`: entry counts past their boxes.
        for box in ["stco", "stsc", "stts"] {
            #expect(try !fits(box, 4, 0xFFFF_FFFF), "\(box)")
            #expect(try !fits(box, 4, 0x1000_0000), "\(box)")
        }
        // `stsc`: its first chunk 0, or not before the next run's, or its chunks holding fewer
        // samples than there are (from chunk 2: 5 × 11 + 2; 10 a chunk: 6 × 10 + 2); no chunks.
        #expect(try !fits("stsc", 8, 0))
        #expect(try !fits("stsc", 8, 7))
        #expect(try !fits("stsc", 8, 2))
        #expect(try !fits("stsc", 12, 10))
        #expect(try fits("stsc", 12, 0xFFFF_FFFF), "more than enough")
        #expect(try !fits("stco", 4, 0))
        #expect(try !fits("stco", 4, 6), "the second run's first chunk is past them")
        // Not a `moov`.
        #expect(!EngineMP4Movie.sampleTablesFit([], fileLength: 100))
        #expect(!EngineMP4Movie.sampleTablesFit(Array(moov.dropFirst(8)), fileLength: 100))
    }

    /// `moov` (one track) with `box` put into its sample table, before or after the tables it has;
    /// every size above it fixed.
    static func addingToSampleTable(_ moov: [UInt8], _ box: [UInt8], first: Bool) throws -> [UInt8] {
        let (top, _) = try #require(EngineMP4Movie.tracks(moov))
        func rebuild(_ parent: EngineMP4Movie.Box, _ path: ArraySlice<String>) throws -> [UInt8] {
            let kids = try #require(EngineMP4Movie.children(moov, parent.body))
            guard let type = path.first else {
                let body = kids.flatMap { Array(moov[$0.range]) }
                return EngineMP4Movie.wrap(parent.type, first ? box + body : body + box)
            }
            let target = try #require(kids.first { $0.type == type })
            var body: [UInt8] = []
            for kid in kids { body += kid == target ? try rebuild(kid, path.dropFirst()) : Array(moov[kid.range]) }
            return EngineMP4Movie.wrap(parent.type, body)
        }
        return try rebuild(top, ["trak", "mdia", "minf", "stbl"])
    }

    /// A second table of sample sizes, chunk offsets or chunk runs in a track is refused wherever
    /// it stands: Apple's parser reads the first of each, so a first `stsz` of millions of entries
    /// (which fits its own box) before the real one would be walked sample by sample (6.8 s and
    /// 2 GB for 8.3 million, found in review).
    @Test func aSecondSampleTableOfAKindIsRefused() async throws {
        let moov = try Self.movie(of: AudioFileFixture.afHE)
        func big(_ value: Int) -> [UInt8] { [UInt8](PCMTestFiles.big(UInt64(value), 4)) }
        // 1,000 samples of 100 bytes each, a table that fits its box.
        let sizes = EngineMP4Movie.wrap("stsz", big(0) + big(0) + big(1_000) + (0..<1_000).flatMap { _ in big(100) })
        let compact = EngineMP4Movie.wrap("stz2", big(0) + big(8) + big(4) + [1, 2, 3, 4])
        let offsets = EngineMP4Movie.wrap("stco", big(0) + big(1) + big(4_096))
        let wide = EngineMP4Movie.wrap("co64", big(0) + big(1) + big(0) + big(4_096))
        let runs = EngineMP4Movie.wrap("stsc", big(0) + big(1) + big(1) + big(68) + big(1))
        for (name, box) in [("stsz", sizes), ("stz2", compact), ("stco", offsets), ("co64", wide), ("stsc", runs)] {
            for first in [true, false] {
                let twice = try Self.addingToSampleTable(moov, box, first: first)
                #expect(EngineMP4Movie.big32(twice, 0) == Int64(twice.count), "\(name)")
                #expect(!EngineMP4Movie.sampleTablesFit(twice, fileLength: 1 << 20), "\(name) first \(first)")
            }
        }
        // A box that is no sample table changes nothing.
        #expect(EngineMP4Movie.sampleTablesFit(try Self.addingToSampleTable(moov, EngineMP4Movie.wrap("free", big(0)), first: true), fileLength: 1 << 20))

        // Through the open: the file with the large table first.
        let fixture = try AudioFileFixture.load(AudioFileFixture.afHE)
        guard case .done(let boxes) = Self.walk(fixture.data).step else {
            Issue.record("the boxes")
            return
        }
        let hostile = try Self.addingToSampleTable(moov, sizes, first: true)
        let file = fixture.data.prefix(Int(boxes.moov.lowerBound)) + Data(hostile) + fixture.data.suffix(from: Int(boxes.moov.upperBound))
        try await TemporaryFolder.with { folder in
            let url = folder.appending(path: "twice.m4a")
            try file.write(to: url)
            let source = try LocalFileSource(url: url)
            var failure: EngineFailure?
            do { _ = try await EngineReaderKind.mp4.open(source, filling: true) } catch { failure = EngineFailure(error) }
            await source.close()
            #expect(failure == .unreadable(.mp4, .damagedHeader))
        }
    }

    /// Chunks that don't lie in the file one after another (two of the seven chunk offsets swapped;
    /// a chunk at or inside its predecessor): Apple's parser would give no packets, or packets
    /// that aren't the file's, from there on, so the open refuses the file as an encoding it
    /// doesn't play.
    @Test func chunksOutOfTheFilesOrderAreRefusedAtTheOpen() async throws {
        for name in AudioFileFixture.allNames where !name.hasPrefix("caf") {
            #expect(EngineMP4Movie.soundChunksAscend(try Self.movie(of: name)), "\(name)")
        }
        let fixture = try AudioFileFixture.load(AudioFileFixture.afHE)
        var data = fixture.data
        let stco = try #require(data.range(of: Data("stco".utf8)))
        // Version and flags, the count (7), then the offsets.
        let second = stco.upperBound + 8 + 4..<stco.upperBound + 8 + 8
        let third = stco.upperBound + 8 + 8..<stco.upperBound + 8 + 12
        let (a, b) = (data.subdata(in: second), data.subdata(in: third))
        data.replaceSubrange(second, with: b)
        data.replaceSubrange(third, with: a)
        try await TemporaryFolder.with { folder in
            let url = folder.appending(path: "swapped.m4a")
            try data.write(to: url)
            let source = try LocalFileSource(url: url)
            var failure: EngineFailure?
            do { _ = try await EngineReaderKind.mp4.open(source, filling: true) } catch { failure = EngineFailure(error) }
            await source.close()
            #expect(failure == .unreadable(.mp4, .unsupportedEncoding))
        }
        // A chunk at its predecessor's byte, or inside its predecessor's bytes (the fixture's
        // chunks follow one another without a gap: one byte earlier is inside): Apple's parser
        // would give packets that aren't the file's. Refused at the open too.
        let moov = try Self.movie(of: AudioFileFixture.afHE)
        let table = try #require(Data(moov).range(of: Data("stco".utf8))).upperBound
        func offset(_ chunk: Int) -> Int64 { EngineMP4Movie.big32(moov, table + 8 + chunk * 4) }
        func ascends(_ change: (inout [UInt8]) -> Void) -> Bool {
            var bytes = moov
            change(&bytes)
            return EngineMP4Movie.soundChunksAscend(bytes)
        }
        func put(_ bytes: inout [UInt8], _ at: Int, _ value: Int64) { bytes.replaceSubrange(at..<at + 4, with: [UInt8](PCMTestFiles.big(UInt64(value), 4))) }
        #expect(!ascends { put(&$0, table + 8 + 4, offset(0)) }, "the second chunk at the first one's byte")
        #expect(!ascends { put(&$0, table + 8 + 4, offset(1) - 1) }, "a byte inside the first chunk")
        #expect(!ascends { put(&$0, table + 8 + 4, offset(1) + 1) }, "a byte later, its end is inside the third chunk")
        #expect(ascends { put(&$0, table + 8 + 6 * 4, offset(6) + 1) }, "a gap before the last chunk is no disorder")
        var same = fixture.data
        same.replaceSubrange(second, with: fixture.data.subdata(in: stco.upperBound + 8..<stco.upperBound + 12))
        try await TemporaryFolder.with { folder in
            let url = folder.appending(path: "same.m4a")
            try same.write(to: url)
            let source = try LocalFileSource(url: url)
            var failure: EngineFailure?
            do { _ = try await EngineReaderKind.mp4.open(source, filling: true) } catch { failure = EngineFailure(error) }
            await source.close()
            #expect(failure == .unreadable(.mp4, .unsupportedEncoding))
        }
        // Chunks without samples (the first run's samples per chunk set to none) may share a byte.
        let runs = try #require(Data(moov).range(of: Data("stsc".utf8))).upperBound
        #expect(ascends {
            put(&$0, runs + 8 + 4, 0)
            for chunk in 1..<6 { put(&$0, table + 8 + chunk * 4, offset(0)) }
        })
        // Samples in a chunk whose sizes the table doesn't hold; no chunk table, no table of sizes,
        // nothing.
        let sizes = try #require(Data(moov).range(of: Data("stsz".utf8))).upperBound
        #expect(!ascends {
            put(&$0, sizes + 8, 1_000_000)
            put(&$0, runs + 8 + 4, 100_000)
        })
        #expect(!ascends { $0.replaceSubrange(table - 4..<table, with: Array("stcx".utf8)) })
        #expect(!ascends { $0.replaceSubrange(sizes - 4..<sizes, with: Array("stsx".utf8)) })
        #expect(!EngineMP4Movie.soundChunksAscend([]))
    }

    /// The file the fuzzing found, through the open: refused at once.
    @Test func aSampleCountOfFourBillionFailsTheOpenAtOnce() async throws {
        let fixture = try AudioFileFixture.load(AudioFileFixture.afHE)
        var data = fixture.data
        let stsz = try #require(data.range(of: Data("stsz".utf8)))
        data.replaceSubrange(stsz.upperBound + 8..<stsz.upperBound + 12, with: PCMTestFiles.big(0xFFFF_FFF0, 4))
        try await TemporaryFolder.with { folder in
            let url = folder.appending(path: "count.m4a")
            try data.write(to: url)
            let began = ContinuousClock.now
            let source = try LocalFileSource(url: url)
            var failure: EngineFailure?
            do { _ = try await EngineReaderKind.mp4.open(source, filling: true) } catch { failure = EngineFailure(error) }
            await source.close()
            #expect(failure == .unreadable(.mp4, .damagedHeader))
            // Apple's parser took minutes with it: a bound with room for any load.
            #expect(ContinuousClock.now - began < .seconds(20))
        }
    }

    // MARK: - The MOV rewrite

    /// The `moov` of the generated MOV and where its sound description's entry begins.
    static func movie() throws -> (moov: [UInt8], entry: Int) {
        let mov = try AudioFileFixture.load(AudioFileFixture.mov)
        guard case .done(let boxes) = Self.walk(mov.data).step else { throw AudioFileFixture.Missing(name: "the MOV's boxes") }
        let moov = mov.data.subdata(in: Int(boxes.moov.lowerBound)..<Int(boxes.moov.upperBound))
        let type = try #require(moov.range(of: Data("mp4a".utf8)))
        return ([UInt8](moov), type.lowerBound - 4)
    }

    /// The rewrite changes only the sound description: QuickTime's version 1 with a `wave` box
    /// becomes ISO's version 0 with the `esds` right after its 28 bytes, 16 + the `wave`'s other
    /// boxes shorter, every size above it fixed.
    @Test func theMOVRewriteChangesOnlyTheSoundDescription() throws {
        let (moov, entry) = try Self.movie()
        #expect(moov[entry + 16...entry + 17] == [0, 1], "QuickTime's version 1")
        #expect(moov[entry + 28...entry + 29] == [0xFF, 0xFE], "compression ID -2")
        guard case .rewritten(let iso) = EngineMP4Movie.isoMovie(fromQuickTime: moov) else {
            Issue.record("the fixture's MOV")
            return
        }
        #expect(EngineMP4Movie.big32(iso, 0) == Int64(iso.count), "the moov's own size")
        #expect(iso.count < moov.count)
        let (_, traks) = try #require(EngineMP4Movie.tracks(iso))
        let trak = try #require(traks.first)
        let stsd = try #require(EngineMP4Movie.path(iso, trak, ["mdia", "minf", "stbl", "stsd"]))
        let entries = try #require(EngineMP4Movie.children(iso, stsd.body.lowerBound + 8..<stsd.range.upperBound))
        let entryTypes = entries.map { $0.type }
        #expect(entryTypes == ["mp4a"])
        let first = try #require(entries.first)
        let base = first.range.lowerBound
        #expect(iso[base + 16..<base + 18] == [0, 0], "version 0")
        #expect(iso[base + 28..<base + 32] == [0, 0, 0, 0], "no compression ID, no packet size")
        #expect(iso[base + 24..<base + 28] == moov[entry + 24..<entry + 28], "channels and sample size kept")
        #expect(iso[base + 32..<base + 36] == moov[entry + 32..<entry + 36], "the sample rate kept")
        let inside = try #require(EngineMP4Movie.children(iso, base + 36..<first.range.upperBound))
        let insideTypes = inside.map { $0.type }
        #expect(insideTypes == ["esds"])
        // Everything before the sound track's `stsd` but the sizes above it, and everything after
        // it, is as it was.
        #expect(Array(iso[4..<12]) == Array(moov[4..<12]))
        #expect(Array(iso.suffix(200)) == Array(moov.suffix(200)))
        let sound = try #require(EngineMP4Movie.soundTrack(iso))
        #expect(sound == EngineMP4Movie.soundTrack(moov), "the same track")
        #expect(sound.entry == "mp4a" && sound.timeScale == Int64(44_100))
        // Rewritten again it stays as it is.
        #expect(EngineMP4Movie.isoMovie(fromQuickTime: iso) == .rewritten(iso))
        #expect(EngineMP4Movie.isQuickTime(Array("\0\0\0\u{14}ftypqt  \0\0\u{2}\0qt  ".utf8)))
        #expect(!EngineMP4Movie.isQuickTime(EngineMP4Movie.isoFileType))
        #expect(!EngineMP4Movie.isQuickTime([0, 0, 0, 8, 0x66, 0x74, 0x79, 0x70]))
    }

    /// The MOV rewrite takes only one AAC sound track and no video; anything else, and any size
    /// that doesn't fit, is refused, never a trap.
    @Test func theMOVRewriteRefusesWhatItCanNotRewrite() throws {
        let (moov, entry) = try Self.movie()
        func changed(_ change: (inout [UInt8]) -> Void) -> EngineMP4Movie.Rewrite {
            var bytes = moov
            change(&bytes)
            return EngineMP4Movie.isoMovie(fromQuickTime: bytes)
        }
        func place(_ text: String) throws -> Int { try #require(Data(moov).range(of: Data(text.utf8))).lowerBound }
        func put(_ bytes: inout [UInt8], _ at: Int, _ value: UInt32) {
            for i in 0..<4 { bytes[at + i] = UInt8(truncatingIfNeeded: value >> UInt32(24 - 8 * i)) }
        }
        // A version 2 description; another codec; a `wave` without an `esds`; no sound track.
        #expect(changed { $0[entry + 17] = 2 } == .unsupported)
        let type = entry + 4
        #expect(changed { $0.replaceSubrange(type..<type + 4, with: Array("sowt".utf8)) } == .unsupported)
        #expect(changed { $0.replaceSubrange(type..<type + 4, with: Array("alac".utf8)) } == .unsupported)
        let esds = try place("esds")
        #expect(changed { $0[esds + 3] = 0x78 } == .unsupported)
        let handler = try place("soun")
        #expect(changed { $0.replaceSubrange(handler..<handler + 4, with: Array("text".utf8)) } == .unsupported)
        #expect(changed { $0.replaceSubrange(handler..<handler + 4, with: Array("vide".utf8)) } == .unsupported)
        // The entry's size: shorter than a sound description, past its `stsd`, huge.
        for size: UInt32 in [1, 8, 20, 35, 36, 52, 0x7FFF_FFFF, 0xFFFF_FFFF] {
            #expect(changed { put(&$0, entry, size) } == .unsupported, "\(size)")
        }
        // The `stsd`'s, the `wave`'s and the `esds`'s sizes.
        for name in ["stsd", "wave", "esds", "stbl", "minf", "mdia", "trak"] {
            let at = try place(name) - 4
            for size: UInt32 in [1, 7, 9, 0x7FFF_FFFF, 0xFFFF_FFFF] {
                #expect(changed { put(&$0, at, size) } == .unsupported, "\(name) \(size)")
            }
        }
        // A second sound track (the first trak twice): both are rewritten. A second one of another
        // codec: refused. A track that isn't sound beside the sound track stays as it is.
        let (moovBox, traks) = try #require(EngineMP4Movie.tracks(moov))
        let trak = try #require(traks.first)
        let doubled = EngineMP4Movie.wrap("moov", Array(moov[moovBox.body]) + Array(moov[trak.range]))
        guard case .rewritten(let both) = EngineMP4Movie.isoMovie(fromQuickTime: doubled) else {
            Issue.record("two sound tracks")
            return
        }
        let wavesLeft = Data(both).range(of: Data("wave".utf8))
        #expect(wavesLeft == nil, "no QuickTime description left")
        var other = Array(moov[trak.range])
        let entryInTrak = try #require(Data(other).range(of: Data("mp4a".utf8))).lowerBound
        other.replaceSubrange(entryInTrak..<entryInTrak + 4, with: Array("sowt".utf8))
        #expect(EngineMP4Movie.isoMovie(fromQuickTime: EngineMP4Movie.wrap("moov", Array(moov[moovBox.body]) + other)) == .unsupported)
        var video = Array(moov[trak.range])
        let inTrak = try #require(Data(video).range(of: Data("soun".utf8))).lowerBound
        video.replaceSubrange(inTrak..<inTrak + 4, with: Array("vide".utf8))
        guard case .rewritten(let withVideo) = EngineMP4Movie.isoMovie(fromQuickTime: EngineMP4Movie.wrap("moov", Array(moov[moovBox.body]) + video)),
              case .rewritten(let alone) = EngineMP4Movie.isoMovie(fromQuickTime: moov)
        else {
            Issue.record("a video track beside the sound track")
            return
        }
        #expect(Array(withVideo.suffix(video.count)) == video, "the track that isn't sound is as it was")
        #expect(withVideo.count == alone.count + video.count)
        // Not a moov, nothing, a head alone.
        #expect(EngineMP4Movie.isoMovie(fromQuickTime: []) == .unsupported)
        #expect(EngineMP4Movie.isoMovie(fromQuickTime: Array(moov.prefix(8))) == .unsupported)
        #expect(EngineMP4Movie.isoMovie(fromQuickTime: Array(moov.dropFirst(8))) == .unsupported)
    }

    /// A MOV the rewrite refuses fails its open as an unsupported encoding (the engine's
    /// `.unsupportedFormat`).
    @Test func aMOVThatCanNotBeRewrittenIsUnsupported() async throws {
        let mov = try AudioFileFixture.load(AudioFileFixture.mov)
        var data = mov.data
        let entry = try #require(data.range(of: Data("mp4a".utf8)))
        data[entry.lowerBound + 13] = 2  // a version 2 sound description
        try await TemporaryFolder.with { folder in
            let url = folder.appending(path: "v2.m4a")
            try data.write(to: url)
            let source = try LocalFileSource(url: url)
            var failure: EngineFailure?
            do { _ = try await EngineReaderKind.mp4.open(source, filling: true) } catch { failure = EngineFailure(error) }
            await source.close()
            #expect(failure == .unreadable(.mp4, .unsupportedEncoding))
        }
    }

    // MARK: - CAF

    /// Numbers a CAF gives straight from its bytes: a sample rate that isn't a number, or is huge
    /// or zero, fails the open; a packet table that claims more valid samples than the packets
    /// hold keeps its priming and ends where the packets end; one whose priming they can't hold is
    /// left out; one that counts more packets than its chunk can hold fails the open before
    /// Apple's parser gets it. Never a trap.
    @Test func aHostileCAFHeaderNeverTraps() async throws {
        let fixture = try AudioFileFixture.load(AudioFileFixture.cafAAC)
        func rate(_ value: Double) -> Data {
            var data = fixture.data
            data.replaceSubrange(20..<28, with: PCMTestFiles.big(value.bitPattern, 8))
            return data
        }
        let pakt = try #require(fixture.data.range(of: Data("pakt".utf8)))
        func valid(_ frames: Int64) -> Data {
            var data = fixture.data
            // The chunk's size, the packets, then the valid frames.
            data.replaceSubrange(pakt.upperBound + 16..<pakt.upperBound + 24, with: PCMTestFiles.big(UInt64(bitPattern: frames), 8))
            return data
        }
        try await TemporaryFolder.with { folder in
            func open(_ data: Data, _ name: String) async throws -> (header: (any EngineTrackHeader)?, failure: EngineFailure?) {
                let url = folder.appending(path: "\(name).caf")
                try data.write(to: url)
                let source = try LocalFileSource(url: url)
                defer { Task { await source.close() } }
                do {
                    return (try await EngineReaderKind.caf.open(source, filling: true), nil)
                } catch {
                    return (nil, EngineFailure(error))
                }
            }
            let rates: [Double] = [.nan, .infinity, -.infinity, 1e300, -44_100, 0, 44_100.5]
            for (index, value) in rates.enumerated() {
                let result = try await open(rate(value), "rate-\(index)")
                #expect(result.header == nil && result.failure != nil, "\(value): \(String(describing: result.failure))")
                if case .unreadable(.caf, _) = result.failure {} else { Issue.record("\(value): \(String(describing: result.failure))") }
            }
            // The table of 173 bytes holds 132 packets; past its 24-byte head at most 149 could fit.
            let packetCounts: [Int64] = [.max, 1 << 40, -1, .min, 150]
            for (index, count) in packetCounts.enumerated() {
                var data = fixture.data
                data.replaceSubrange(pakt.upperBound + 8..<pakt.upperBound + 16, with: PCMTestFiles.big(UInt64(bitPattern: count), 8))
                let result = try await open(data, "packets-\(index)")
                #expect(result.failure == .unreadable(.caf, .damagedHeader), "\(count): \(String(describing: result.failure))")
            }
            #expect(EngineCAFWalk.packetTableFits([UInt8](fixture.data.subdata(in: pakt.lowerBound..<pakt.lowerBound + 12 + 173))))
            #expect(!EngineCAFWalk.packetTableFits([]))
            #expect(!EngineCAFWalk.packetTableFits([UInt8](repeating: 0, count: 35)))
            #expect(EngineCAFWalk.packetTableFits([UInt8](repeating: 0, count: 36)), "no packets")
            // Valid frames the packets can't hold (or none): the table's priming of 2112 is kept and
            // the song ends where the packets end (the ruling "End where the audio ends"); one
            // sample more than they hold after the priming counts as that too.
            let counts: [Int64] = [.max, .max / 2 + 1, .min, -1, 0, 132 * 1_024 - 2_112 + 1]
            for (index, frames) in counts.enumerated() {
                let result = try await open(valid(frames), "valid-\(index)")
                let layout = try #require(result.header as? EngineAudioFileLayout, "\(frames): \(String(describing: result.failure))")
                #expect(layout.priming == Int64(2_112) && layout.totalSamples == Int64(132 * 1_024 - 2_112), "\(frames): \(layout.totalSamples) \(layout.priming)")
                #expect(layout.note?.hasSuffix("total 133056 priming 2112 from the packet table's priming and the packets") == true, "\(layout.note ?? "none")")
            }
            // As many as they hold after the priming: the table's count stands.
            let most = try await open(valid(132 * 1_024 - 2_112), "valid-most")
            #expect((most.header as? EngineAudioFileLayout)?.note?.hasSuffix("total 133056 priming 2112 from the packet table") == true)
            // The samples of such a file are the whole file's, then the encoder's padding.
            let whole = try await AudioFileTestFiles.decode(try fixture.write(in: folder), kind: .caf).values
            let longURL = folder.appending(path: "long.caf")
            try valid(.max).write(to: longURL)
            let long = try await AudioFileTestFiles.decode(longURL, kind: .caf)
            #expect(long.track.totalSamples == 133_056)
            #expect(long.values.count == 133_056 * 2)
            #expect(EngineValues.difference(Array(long.values.prefix(whole.count)), whole) == nil)
            // A priming the packets can't hold: the table is left out.
            var hugePriming = fixture.data
            hugePriming.replaceSubrange(pakt.upperBound + 24..<pakt.upperBound + 28, with: PCMTestFiles.big(0x7FFF_FFFF, 4))
            let none = try await open(hugePriming, "priming")
            let noneLayout = try #require(none.header as? EngineAudioFileLayout)
            #expect(noneLayout.priming == Int64(0) && noneLayout.totalSamples == Int64(132 * 1_024))
        }
    }

    /// A CAF whose packet table follows its audio (as `ffmpeg` writes one; here Apple's own file
    /// with its `pakt` chunk moved to the end): the walk jumps the audio by its size to find it,
    /// Apple's parser gets it before the audio's head, and the song decodes as the file it was
    /// made from. Without any packet table Apple's parser doesn't take the file: unsupported.
    @Test func aCAFWithItsPacketTableAfterItsAudioDecodesAsWithItBefore() async throws {
        for name in [AudioFileFixture.cafAAC, AudioFileFixture.cafALAC] {
            let fixture = try AudioFileFixture.load(name)
            let moved = try AudioFileTestFiles.movingPacketTableToTheEnd(fixture.data)
            #expect(Array(AudioFileTestFiles.chunkTypes(moved).suffix(2)) == ["data", "pakt"])
            // The walk asks for chunk heads only: never for a byte of the audio.
            var walk = EngineCAFWalk(fileLength: Int64(moved.count))
            var asked: [Range<Int64>] = []
            while case .need(let range) = walk.step {
                asked.append(range)
                _ = walk.feed(moved.subdata(in: Int(range.lowerBound)..<Int(range.upperBound)), at: range.lowerBound)
            }
            guard case .done(let chunks) = walk.step else {
                Issue.record("\(name): \(walk.step)")
                continue
            }
            let table = try #require(chunks.tableAfterAudio, "\(name)")
            #expect(table.lowerBound == chunks.audioEnd && table.upperBound == Int64(moved.count), "\(name)")
            for range in asked { #expect(range.count <= 52 && !(chunks.audioStart..<chunks.audioEnd).contains(range.lowerBound), "\(name) \(range)") }

            try await TemporaryFolder.with { folder in
                let expected = try await AudioFileTestFiles.decode(try fixture.write(in: folder), kind: .caf).values
                let url = folder.appending(path: "moved.caf")
                try moved.write(to: url)
                let decoded = try await AudioFileTestFiles.decode(url, kind: .caf)
                #expect(decoded.track.totalSamples == fixture.totalSamples, "\(name)")
                #expect(decoded.values == expected, "\(name)")
                let target = fixture.totalSamples / 2 + 5
                let seek = try await AudioFileTestFiles.decode(url, kind: .caf, from: target, count: 2_000)
                #expect(seek.first == target, "\(name)")
                #expect(seek.values == AudioStreamTestFiles.slice(expected, target..<target + 2_000), "\(name)")

                // The table cut off: no packet table anywhere.
                let none = folder.appending(path: "none.caf")
                try moved.prefix(Int(table.lowerBound)).write(to: none)
                let source = try LocalFileSource(url: none)
                var failure: EngineFailure?
                do { _ = try await EngineReaderKind.caf.open(source, filling: true) } catch { failure = EngineFailure(error) }
                await source.close()
                #expect(failure == .unreadable(.caf, .unsupportedEncoding), "\(name)")
            }
        }
    }

    /// The bits Apple Lossless is decoded to: by the format's flags, and where they don't say
    /// (`ffmpeg`'s CAF: 0) by the magic cookie's bit depth, bare or inside its atoms.
    @Test func appleLosslessOutputBitsAreTheFlagsOrTheCookies() {
        func config(_ depth: UInt8) -> [UInt8] { [0, 0, 16, 0, 0, depth] + [UInt8](repeating: 0, count: 18) }
        let atoms: [UInt8] = [0, 0, 0, 12] + Array("frmaalac".utf8) + [0, 0, 0, 36] + Array("alac".utf8) + [0, 0, 0, 0]
        let bits = EngineAudioCodec.appleLosslessSourceBits
        #expect(bits(kAppleLosslessFormatFlag_16BitSourceData, config(24)) == 16)
        #expect(bits(kAppleLosslessFormatFlag_20BitSourceData, config(16)) == 20)
        #expect(bits(kAppleLosslessFormatFlag_24BitSourceData, []) == 24)
        #expect(bits(kAppleLosslessFormatFlag_32BitSourceData, []) == 32)
        #expect(bits(0, config(16)) == 16)
        #expect(bits(0, config(24)) == 24)
        #expect(bits(0, atoms + config(16)) == 16)
        #expect(bits(0, atoms + config(20)) == 20)
        #expect(bits(0, Array(atoms.dropFirst(12)) + config(16)) == 16, "an alac atom alone")
        #expect(bits(0, atoms + config(16) + [0, 0, 0, 8, 0, 0, 0, 0]) == 16, "a terminator after it")
        #expect(bits(0, []) == nil)
        #expect(bits(0, Array(atoms.prefix(20))) == nil)
        #expect(bits(0, config(12)) == nil, "not a size Apple Lossless has")
        #expect(bits(99, config(16)) == 16)
        // 16 bits out for a source of 16; 32 (the sample in the high bits) for more, or unknown.
        #expect(EngineAudioCodec.appleLosslessOutputBits(sourceBits: 16) == 16)
        for source in [20, 24, 32, nil] { #expect(EngineAudioCodec.appleLosslessOutputBits(sourceBits: source) == 32) }
    }

    /// A streamed or downloaded CAF's reader is chosen by its `desc` chunk: PCM is the PCM
    /// reader's (its own layout), Apple Lossless and AAC go to Apple's parser.
    @Test func aCAFsReaderIsChosenByItsDescription() async throws {
        try await TemporaryFolder.with { folder in
            let pcm = folder.appending(path: "pcm.caf")
            try PCMTestFiles.write(pcm, settings: PCMTestFiles.settings(bits: 16), frames: 2_000)
            let source = try LocalFileSource(url: pcm)
            let header = try await EngineReaderKind.caf.open(source, filling: true)
            await source.close()
            #expect(header is PCMLayout)
            let decoded = try await AudioFileTestFiles.decode(pcm, kind: .caf)
            #expect(decoded.track.totalSamples == 2_000)
            #expect(EngineValues.difference(decoded.values, try PCMTestFiles.appleRead(pcm, bits: 16).values) == nil)

            // Apple Lossless in a CAF as `AVAudioFile` writes it (its `pakt` before the audio).
            let lossless = folder.appending(path: "alac.caf")
            try PCMTestFiles.write(lossless, settings: PCMTestFiles.appleLosslessSettings(), frames: 30_000)
            let alac = try await AudioFileTestFiles.decode(lossless, kind: .caf)
            #expect(alac.header is EngineAudioFileLayout)
            #expect(alac.track.totalSamples == 30_000)
            #expect(EngineValues.difference(alac.values, try PCMTestFiles.appleRead(lossless, bits: 16).values) == nil)
        }
    }

    // MARK: - What the open reads

    /// The open asks its source only for the header: with a source that says nothing has arrived
    /// (so no read is widened to what is at hand), no read touches the audio past its head, and
    /// what is read is no more than the bytes around the audio, each at most twice (`moov` first
    /// or last, a MOV, Apple Lossless, CAF with its packet table before or after the audio).
    @Test(arguments: [AudioFileFixture.afAAC, AudioFileFixture.ffAACEnd, AudioFileFixture.mov, AudioFileFixture.afALAC24, AudioFileFixture.videoMP4,
                      AudioFileFixture.cafALAC, AudioFileFixture.ffCAF])
    func theOpenAsksOnlyForItsHeader(_ name: String) async throws {
        let fixture = try AudioFileFixture.load(name)
        let audio: Range<Int64>
        if fixture.kind == .caf {
            let data = try #require(AudioFileTestFiles.chunks(fixture.data).first { $0.type == "data" })
            audio = Int64(data.offset + 16)..<Int64(data.offset + 12 + data.size)
        } else {
            let mdat = try #require(AudioFileTestFiles.boxes(fixture.data).first { $0.type == "mdat" })
            audio = Int64(mdat.offset + 16)..<Int64(mdat.offset + mdat.size)
        }
        try await TemporaryFolder.with { folder in
            let source = try ArrivingByteSource(try fixture.write(in: folder), nothingArrived: true)
            _ = try await fixture.kind.open(source, filling: true)
            let reads = await source.reads
            await source.close()
            #expect(!reads.isEmpty && reads.count <= 12, "\(name): \(reads)")
            for read in reads { #expect(!read.overlaps(audio), "\(name): \(read) in the audio \(audio)") }
            let asked = reads.reduce(Int64(0)) { $0 + Int64($1.count) }
            #expect(asked <= 2 * (Int64(fixture.data.count) - Int64(audio.count)), "\(name): \(asked) bytes in \(reads)")
            #expect(reads.first == (fixture.kind == .caf ? 0..<52 : 0..<16), "\(name): \(reads)")
        }
    }

    // MARK: - A picture track, more channels

    /// An MP4 and a MOV with a picture track before the sound track (the user's answer of
    /// 2026-11-24, "Play the sound of both"): the sound track plays, the picture's bytes between
    /// its packets are passed over by Apple's parser; the MOV's sound description is rewritten with
    /// the picture track left as it is, and it decodes as the MP4 made from the same samples
    /// (whose samples are `AVAudioFile`'s: `everyFileDecodesToApplesSamplesWithItsExactTotal`).
    @Test func aFileWithAPictureTrackPlaysItsSoundTrack() async throws {
        let mp4 = try AudioFileFixture.load(AudioFileFixture.videoMP4)
        let mov = try AudioFileFixture.load(AudioFileFixture.videoMOV)
        for name in [AudioFileFixture.videoMP4, AudioFileFixture.videoMOV] {
            let moov = try Self.movie(of: name)
            let (_, traks) = try #require(EngineMP4Movie.tracks(moov))
            let handlers = traks.map { EngineMP4Movie.handler(moov, $0) }
            #expect(handlers == ["vide", "soun"], "\(name)")
        }
        try await TemporaryFolder.with { folder in
            let expected = try await AudioFileTestFiles.decode(try mp4.write(in: folder), kind: .mp4)
            let decoded = try await AudioFileTestFiles.decode(try mov.write(in: folder), kind: .mp4)
            #expect(expected.track.totalSamples == 44_100 && decoded.track.totalSamples == 44_100)
            #expect(decoded.values == expected.values)
            #expect(decoded.header.openNote?.contains(" after mdat, mov sound description rewritten; total 44100 priming 1024 from the packet table") == true,
                    "\(decoded.header.openNote ?? "none")")
            // The picture's bytes lie between the sound's packets: more bytes up to the last packet
            // than the sound's own.
            let layout = try #require(expected.header as? EngineAudioFileLayout)
            let parser = try #require(EngineAudioStreamParser(hint: layout.fileType))
            #expect(parser.parse(layout.parserHeader))
            let own = try #require(parser.audioByteCount)
            let last = try #require(parser.seek(toPacket: Int64(layout.packetCount - 1))).offset
            #expect(last > own, "\(last) \(own)")
        }
    }

    // More than two channels (Phase 36, decision 1): `EngineChannelLayoutTests` (5.1 AAC and
    // Apple Lossless in M4A and CAF, `ffmpeg`'s 5.1 M4A, a CAF claiming 9 channels).

    // MARK: - Files written for the test (mono, other rates, HE-AAC in CAF)

    /// `AVAudioFile`'s settings for AAC (LC or HE) or Apple Lossless.
    static func settings(_ format: AudioFormatID, rate: Double, channels: Int, depth: Int = 16) -> [String: Any] {
        var settings: [String: Any] = [AVFormatIDKey: format, AVSampleRateKey: rate, AVNumberOfChannelsKey: channels]
        switch format {
        case kAudioFormatAppleLossless: settings[AVEncoderBitDepthHintKey] = depth
        case kAudioFormatMPEG4AAC_HE: settings[AVEncoderBitRateKey] = channels == 1 ? 32_000 : 48_000
        default: settings[AVEncoderBitRateKey] = channels == 1 ? 32_000 : 96_000
        }
        return settings
    }

    /// Mono, and rates other than 44.1 kHz, in MP4 and in CAF; HE-AAC in CAF and in mono (files
    /// `AVAudioFile` writes for the test): the rate, the channels, the exact total and every sample
    /// as `AVAudioFile` reads them back, and a seek on the asked sample.
    @Test func monoAndOtherRatesDecodeAsApplesFileReadingDoes() async throws {
        let (aac, he, lossless) = (kAudioFormatMPEG4AAC, kAudioFormatMPEG4AAC_HE, kAudioFormatAppleLossless)
        let cases: [(name: String, format: AudioFormatID, rate: Double, channels: Int, frames: Int, depth: Int)] = [
            ("mono-22.m4a", aac, 22_050, 1, 22_050, 16), ("stereo-48.caf", aac, 48_000, 2, 24_000, 16), ("mono-32.caf", aac, 32_000, 1, 16_000, 16),
            ("mono-48-24.m4a", lossless, 48_000, 1, 12_000, 24), ("stereo-96.caf", lossless, 96_000, 2, 24_000, 16),
            ("mono-22.caf", lossless, 22_050, 1, 11_025, 16),
            ("he-48.caf", he, 48_000, 2, 96_000, 16), ("he-44.caf", he, 44_100, 2, 66_150, 16), ("he-mono-44.m4a", he, 44_100, 1, 66_150, 16),
        ]
        try await TemporaryFolder.with { folder in
            for file in cases {
                let url = folder.appending(path: file.name)
                try PCMTestFiles.write(url, settings: Self.settings(file.format, rate: file.rate, channels: file.channels, depth: file.depth),
                                       frames: file.frames, channels: file.channels, rate: file.rate)
                let kind: EngineReaderKind = file.name.hasSuffix(".caf") ? .caf : .mp4
                let bits = file.depth > 16 ? 32 : 16
                let apple = try AudioFileTestFiles.appleRead(url, bits: bits)
                let decoded = try await AudioFileTestFiles.decode(url, kind: kind)
                #expect(decoded.header is EngineAudioFileLayout, "\(file.name)")
                #expect(decoded.track.sampleRate == Int(file.rate), "\(file.name)")
                #expect(decoded.track.trackFormat.channels == file.channels, "\(file.name)")
                #expect(decoded.track.bitsPerChannel == bits, "\(file.name)")
                #expect(decoded.track.totalSamples == Int64(file.frames), "\(file.name): \(decoded.track.totalSamples)")
                #expect(apple.frames == Int64(file.frames), "\(file.name)")
                #expect(EngineValues.difference(decoded.values, apple.values) == nil, "\(file.name)")
                let target = Int64(file.frames) / 2 + 3
                let seek = try await AudioFileTestFiles.decode(url, kind: kind, from: target, count: 1_000)
                #expect(seek.first == target, "\(file.name)")
                #expect(seek.values.count == 1_000 * file.channels, "\(file.name)")
                // HE-AAC's high band after a seek is noise of its own (the next test compares its
                // energy); Apple's AAC-LC and Apple Lossless are exact.
                if file.format != he {
                    let expected = AudioStreamTestFiles.slice(decoded.values, target..<target + 1_000, channels: file.channels)
                    #expect(EngineValues.difference(seek.values, expected) == nil, "\(file.name)")
                }
            }
        }
    }

    /// The energy of `values` (interleaved) in the high band: the sum of the squared differences of
    /// neighbouring samples of each channel, which weighs a frequency by its square.
    static func highBandEnergy(_ values: [Int32], channels: Int) -> Double {
        var sum = 0.0
        for index in stride(from: channels, to: values.count, by: 1) {
            let step = Double(values[index] - values[index - channels])
            sum += step * step
        }
        return sum
    }

    /// HE-AAC's high band (SBR) after a seek, on a broadband signal (a tone and noise; 6 s written
    /// by `AVAudioFile`, as M4A, as CAF and as ADTS for part 5a's reader): the first packet a seek
    /// gives has the high band's energy of the same samples in a decode from the start, at seek
    /// points all over the file. With the 4 packets of pre-roll the reader first had, the band was
    /// missing until the next packet that carries its header (about one in 21): a fifth of the
    /// energy or less at such targets. The samples themselves differ (the band is noise).
    @Test func aSeekInBroadbandHEAACHasItsHighBandFromItsFirstPacket() async throws {
        try await TemporaryFolder.with { folder in
            for (name, kind) in [("he.m4a", EngineReaderKind.mp4), ("he.caf", .caf), ("he.aac", .adts)] {
                let url = folder.appending(path: name)
                try PCMTestFiles.write(url, settings: Self.settings(kAudioFormatMPEG4AAC_HE, rate: 44_100, channels: 2), frames: 6 * 44_100)
                let whole = try await AudioFileTestFiles.decode(url, kind: kind)
                let total = Int64(whole.values.count / 2)
                #expect(total >= 6 * 44_100, "\(name)")
                var lowest = Double.infinity
                var highest = 0.0
                var targets = 0
                // From before the pre-roll can be whole (the decode then starts at the file's first
                // packet) to the file's end, a little more than a packet apart.
                for target in stride(from: Int64(1_000), to: total - 2_048, by: 2_048 + 311) {
                    let seek = try await AudioFileTestFiles.decode(url, kind: kind, from: target, count: 2_048)
                    #expect(seek.first == target, "\(name) at \(target)")
                    let reference = Self.highBandEnergy(AudioStreamTestFiles.slice(whole.values, target..<target + 2_048), channels: 2)
                    let ratio = Self.highBandEnergy(seek.values, channels: 2) / reference
                    lowest = min(lowest, ratio)
                    highest = max(highest, ratio)
                    targets += 1
                }
                #expect(targets > 100, "\(name)")
                #expect(lowest > 0.6 && highest < 1.6, "\(name): the high band's energy after a seek is \(lowest) to \(highest) of a decode's from the start")
            }
        }
    }

    // MARK: - A used reader

    /// One reader used again and again (as the output's scrubs use it): seeks back and forth, each
    /// given only the bytes it asks for (never more than 8 KiB a time), land on the asked sample
    /// with the samples of a decode from the start.
    @Test(arguments: [AudioFileFixture.afAAC, AudioFileFixture.ffAACEnd, AudioFileFixture.afALAC16, AudioFileFixture.afHE, AudioFileFixture.cafAAC,
                      AudioFileFixture.ffCAF])
    func aUsedReaderSeeksBackAndForthWithOnlyTheBytesItAsksFor(_ name: String) async throws {
        let fixture = try AudioFileFixture.load(name)
        try await TemporaryFolder.with { folder in
            let url = try fixture.write(in: folder)
            let whole = try await AudioFileTestFiles.decode(url, kind: fixture.kind).values
            let source = try LocalFileSource(url: url)
            let track = try EngineTrack(song: EngineSong(tag: 1, source: source, reader: fixture.kind), header: try await fixture.kind.open(source, filling: true))
            await source.close()
            let total = fixture.totalSamples
            let bytesPerValue = track.bitsPerChannel / 8
            // A seek into the bytes handed over last asks for none; over all of them some are asked.
            var asked = 0
            for target in [total - 4_000, 2_000, total / 2 + 11, 5, total - 1, total / 2, 0, total - 4_000] {
                track.start(at: target)
                var first: Int64?
                var values: [Int32] = []
                loop: while values.count < 2_500 * 2 {
                    switch track.next() {
                    case .pcm(let pcm):
                        if first == nil { first = pcm.firstSample }
                        values += EngineValues.values(pcm.bytes, bytesPerValue: bytesPerValue)
                    case .needs(let range):
                        asked += 1
                        #expect(range.count <= Int(EngineAudioFileReader.feedAsk) && range.upperBound <= Int64(fixture.data.count), "\(name): \(range)")
                        track.reader.supply(fixture.data.subdata(in: Int(range.lowerBound)..<Int(range.upperBound)), at: range.lowerBound)
                    case .end: break loop
                    case .failed(let failure): throw failure
                    }
                }
                #expect(first == target, "\(name) at \(target)")
                let count = Int64(values.count / 2)
                let expected = AudioStreamTestFiles.slice(whole, target..<target + count)
                let largest = try #require(AudioStreamTestFiles.largestDifference(values, expected), "\(name) at \(target)")
                #expect(largest <= Self.tolerance(fixture), "\(name) at \(target): \(largest)")
            }
            #expect(asked >= 1, "\(name): \(asked)")
        }
    }

    @Test func theReaderKindsByContainerAndExtension() {
        for container in ["m4a", "M4A", "m4b", "mp4", "mov"] { #expect(EngineReaderKind.forContainer(container) == .mp4, "\(container)") }
        #expect(EngineReaderKind.forContainer("caf") == .caf)
        #expect(EngineReaderKind.forLocalFile(URL(filePath: "/a/b.m4a")) == .mp4)
        #expect(EngineReaderKind.forLocalFile(URL(filePath: "/a/b.caf")) == .caf)
        #expect(EngineReaderKind.forLocalFile(URL(filePath: "/a/b.mov")) == nil, "downloads are stored as .m4a")
    }
}
