import Foundation
@testable import JellyfinMusicCore
import Testing

/// Seeking, driven through a fake fetch over the file in memory that counts the round trips.
/// The expected frame is the encoder's (or the writer's) own, the drop count the distance to
/// it; no decoder is involved.
///
/// The bounds these tests hold the seek to are the ones `FLACSeek` documents, in fetches per
/// seek (most per seek / most on average):
/// - bytes per second about even (the reference files): 4 / 2; without a total 5 per seek;
/// - one long silent part before a loud one: 4 / 3; without a total 5 / 3.5;
/// - many silent and loud sections of 1 to 50 frames: 10 / 4.5; without a total 13 / 7.5;
/// never more than `FLACSeek.maximumFetches`. The bytes of each fetch are held to the bounds
/// `FLACSeek` documents as well (`checkBytes`).
@Suite("FLAC reader: seeking")
struct FLACReaderSeekTests {
    static let fetchBound = 4

    /// 2,000 frames, the first third silent, built once for the tests that read it.
    static let unevenFile = FLACTestFiles.unevenFile()
    static let unevenFileWithoutTotal = FLACTestFiles.unevenFile(writesTotalSamples: false)
    /// Every 50th frame of it, and both sides of where the silence ends.
    static let unevenEdges = Array(Set(Array(stride(from: 0, to: 2000, by: 50)) + [665, 666, 667, 668, 1998, 1999])).sorted()

    /// The frames whose edges a seek test aims at when it names none: the first three, the
    /// last two, and four between them.
    static func someEdges(_ count: Int) -> [Int] {
        Array(Set([0, 1, 2, count / 4, count / 2, count / 2 + 1, 3 * count / 4, count - 2, count - 1].filter { $0 >= 0 && $0 < count })).sorted()
    }

    /// The first two and last two samples, both sides of the first sample of the frames
    /// `edges` (by default `someEdges`), and a spread of 21 through the file.
    static func targets(frames: [FLACFixture.Frame], total: Int64, edges: [Int]? = nil) -> [Int64] {
        var targets: Set<Int64> = [0, 1, total - 2, total - 1]
        for index in edges ?? someEdges(frames.count) {
            let frame = frames[index]
            for delta: Int64 in [-1, 0, 1] where frame.firstSample + delta >= 0 && frame.firstSample + delta < total {
                targets.insert(frame.firstSample + delta)
            }
        }
        for step in 0..<21 { targets.insert(total * Int64(step) / 21 + Int64(step % 3)) }
        return targets.filter { $0 >= 0 && $0 < total }.sorted()
    }

    /// Seeks to every target and checks where it lands; gives the fetch count of each seek.
    /// `leftSamples`, for the writer's files: where the verbatim left channel of frame `i`
    /// starts, so the drop count is checked against the position formula as well.
    @discardableResult
    static func check(
        _ data: Data, layout: FLACLayout, frames: [FLACFixture.Frame], total: Int64, bound: Int,
        edges: [Int]? = nil, leftSamples: ((Int) -> Int?)? = nil, sourceLocation: SourceLocation = #_sourceLocation
    ) -> [Int] {
        var counts: [Int] = []
        let probe = FLACSeek(target: 0, layout: layout).probeLength
        for target in targets(frames: frames, total: total, edges: edges) {
            let seek = FLACReaderDriver.seek(data, layout: layout, to: target)
            guard let landing = seek.landing else {
                Issue.record("target \(target): \(seek.step) after \(seek.fetches.count) fetches", sourceLocation: sourceLocation)
                continue
            }
            guard let index = frames.lastIndex(where: { $0.firstSample <= target }) else {
                Issue.record("no frame holds \(target)", sourceLocation: sourceLocation)
                continue
            }
            let expected = frames[index]
            #expect(landing.frame == expected.readerFrame, "target \(target)", sourceLocation: sourceLocation)
            #expect(landing.samplesToDrop == Int(target - expected.firstSample), "target \(target)", sourceLocation: sourceLocation)
            #expect(landing.frame.firstSample + Int64(landing.samplesToDrop) == target, sourceLocation: sourceLocation)
            #expect(landing.samplesToDrop < landing.frame.blockSize, sourceLocation: sourceLocation)
            #expect(seek.fetches.count <= min(bound, FLACSeek.maximumFetches), "target \(target): \(seek.fetches.count) fetches", sourceLocation: sourceLocation)
            Self.checkBytes(seek, layout: layout, probe: probe, landing: landing, target: target, sourceLocation: sourceLocation)
            if let leftSamples, let start = leftSamples(index) {
                let at = start + 2 * landing.samplesToDrop
                let value = Int16(bitPattern: UInt16(data[data.startIndex + at]) << 8 | UInt16(data[data.startIndex + at + 1]))
                #expect(value == FLACTestFiles.sample(target).left, "target \(target)", sourceLocation: sourceLocation)
            }
            counts.append(seek.fetches.count)
        }
        return counts
    }

    /// The bytes `FLACSeek` documents: every fetch before the last read at most 1.1 probes +
    /// the largest frame + a header; the last read (at most two fetches) between the lower
    /// bracket and the upper one plus two of the largest frames and a header, around the
    /// landing frame.
    static func checkBytes(
        _ seek: FLACReaderDriver.Seek, layout: FLACLayout, probe: Int, landing: FLACSeek.Landing, target: Int64,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        let perFetch = Int64(probe + (probe + 9) / 10 + layout.maxFrameLength + FLACFrameHeader.maximumLength)
        let lastStart = seek.lastRead?.firstFetch ?? seek.fetches.count
        for (index, range) in seek.fetches.enumerated() {
            if index < lastStart {
                #expect(range.upperBound - range.lowerBound <= perFetch, "target \(target), fetch \(index): \(range)", sourceLocation: sourceLocation)
            } else if let last = seek.lastRead {
                #expect(range.lowerBound >= last.bounds.lowerBound && range.upperBound <= last.bounds.upperBound,
                        "target \(target), fetch \(index): \(range) outside \(last.bounds)", sourceLocation: sourceLocation)
            }
        }
        if let last = seek.lastRead {
            #expect(seek.fetches.count - last.firstFetch <= 2, "target \(target)", sourceLocation: sourceLocation)
            #expect(last.bounds.lowerBound <= landing.frame.offset && landing.frame.end <= last.bounds.upperBound,
                    "target \(target): \(landing.frame) outside \(last.bounds)", sourceLocation: sourceLocation)
        }
    }

    static func layout(of data: Data) throws -> FLACLayout {
        try #require(FLACReaderDriver.walk(data).layout)
    }

    @Test(arguments: FLACFixture.allNames)
    func seeksInTheReferenceFiles(name: String) throws {
        let fixture = try FLACFixture.shared(name)
        let layout = try Self.layout(of: fixture.data)
        let counts = Self.check(fixture.data, layout: layout, frames: fixture.frames, total: fixture.totalSamples, bound: Self.fetchBound)
        let mean = Double(counts.reduce(0, +)) / Double(max(1, counts.count))
        #expect(mean <= 2, "\(mean) fetches per seek")
    }

    @Test func seeksInAFileOfVaryingBlockSizes() throws {
        let file = FLACTestFiles.make(.init(blockSizes: FLACTestFiles.varyingBlockSizes(count: 30, seed: 21)))
        let layout = try Self.layout(of: file.data)
        #expect(layout.isVariableBlockSize)
        let counts = Self.check(
            file.data, layout: layout, frames: file.frames, total: file.totalSamples, bound: Self.fetchBound,
            leftSamples: file.leftSamplesOffset(of:))
        let mean = Double(counts.reduce(0, +)) / Double(max(1, counts.count))
        #expect(mean <= 2, "\(mean) fetches per seek")
    }

    /// Fixed blocks with a STREAMINFO of only bounds (16 to 65535): the script's placeholder
    /// file and the writer's, with a total and without.
    @Test func seeksInAFixedStreamWhoseStreamInfoGivesBounds() throws {
        let fixture = try FLACFixture.shared(FLACFixture.placeholderName)
        let layout = try Self.layout(of: fixture.data)
        // No frame sizes in STREAMINFO: a frame is bounded by a verbatim one of 4096 samples,
        // not of the 65535 STREAMINFO allows (about 17 kB instead of 262 kB).
        #expect(layout.streamInfo.maxFrameSize == 0)
        #expect(layout.largestBlockSize == 4096)
        #expect(layout.maxFrameLength == layout.verbatimFrameLength)
        #expect(layout.verbatimFrameLength < 18_000)
        #expect(layout.verbatimFrameLength >= fixture.frames.map(\.length).max() ?? 0)
        Self.check(fixture.data, layout: layout, frames: fixture.frames, total: fixture.totalSamples, bound: Self.fetchBound)

        // Frames of 200, the first block size in 8 bits: one seek into the middle of a frame.
        let small = FLACTestFiles.fixedFileWithBounds(blockSize: 200, last: 77)
        let smallLayout = try Self.layout(of: small.data)
        #expect(smallLayout.fixedBlockSize == 200)
        let target: Int64 = 31 * 200 + 57
        let seek = FLACReaderDriver.seek(small.data, layout: smallLayout, to: target)
        #expect(seek.landing?.frame == small.frames[31].readerFrame)
        #expect(seek.landing?.samplesToDrop == 57)
        #expect(seek.fetches.count <= Self.fetchBound)

        for total in [true, false] {
            let file = FLACTestFiles.fixedFileWithBounds(writesTotalSamples: total)
            let fileLayout = try Self.layout(of: file.data)
            #expect(fileLayout.fixedBlockSize == 1152)
            Self.check(
                file.data, layout: fileLayout, frames: file.frames, total: file.totalSamples, bound: Self.fetchBound + (total ? 0 : 1),
                leftSamples: file.leftSamplesOffset(of:))
        }
    }

    @Test(arguments: [true, false])
    func seeksPastAFalseHeader(variable: Bool) throws {
        var options = FLACTestFiles.Options(
            blockSizes: variable ? FLACTestFiles.varyingBlockSizes(count: 20, seed: 4) : Array(repeating: 4096, count: 12) + [77])
        options.isVariableBlockSize = variable
        options.falseHeaderInFrame = 6
        let file = FLACTestFiles.make(options)
        let layout = try Self.layout(of: file.data)
        // A false start costs a probe at most: one more fetch than usual. (No check of the
        // samples: the false header replaced a few of frame 6's.)
        Self.check(
            file.data, layout: layout, frames: file.frames, total: file.totalSamples, bound: Self.fetchBound + 1,
            edges: Self.someEdges(file.frames.count) + [5, 6, 7])
    }

    /// STREAMINFO with no total: the rate comes from the first frames, and a target past the
    /// end is found out when reading reaches the last frame.
    @Test(arguments: FLACFixture.allNames)
    func seeksInAReferenceFileWithoutATotal(name: String) throws {
        let fixture = try FLACFixture.shared(name)
        var data = fixture.data
        // The total is the low 4 bits of STREAMINFO's byte 13 and its bytes 14 to 17.
        data[8 + 13] &= 0xF0
        for index in 8 + 14...8 + 17 { data[index] = 0 }
        let layout = try Self.layout(of: data)
        #expect(layout.streamInfo.totalSamples == 0)
        Self.check(data, layout: layout, frames: fixture.frames, total: fixture.totalSamples, bound: Self.fetchBound + 1)

        for target in [fixture.totalSamples, fixture.totalSamples + 1, fixture.totalSamples * 3] {
            let seek = FLACReaderDriver.seek(data, layout: layout, to: target)
            #expect(seek.step == .failed(.sampleOutOfRange), "target \(target)")
            #expect(seek.fetches.count <= Self.fetchBound + 1, "target \(target): \(seek.fetches.count) fetches")
        }
    }

    @Test func seeksInAWriterFileWithoutTotalOrFrameSizes() throws {
        var options = FLACTestFiles.Options(blockSizes: FLACTestFiles.varyingBlockSizes(count: 25, seed: 8))
        options.writesTotalSamples = false
        options.writesFrameSizes = false
        let file = FLACTestFiles.make(options)
        let layout = try Self.layout(of: file.data)
        #expect(layout.streamInfo.totalSamples == 0)
        #expect(layout.streamInfo.maxFrameSize == 0)
        Self.check(
            file.data, layout: layout, frames: file.frames, total: file.totalSamples, bound: Self.fetchBound + 1,
            leftSamples: file.leftSamplesOffset(of:))
        #expect(FLACReaderDriver.seek(file.data, layout: layout, to: file.totalSamples).step == .failed(.sampleOutOfRange))
    }

    @Test(arguments: FLACFixture.allNames)
    func aTargetInTheFirstFrameReadsFromTheAudioStart(name: String) throws {
        let fixture = try FLACFixture.shared(name)
        let layout = try Self.layout(of: fixture.data)
        for target: Int64 in [0, 1, 100, Int64(fixture.frames[0].blockSize) - 1] {
            let seek = FLACReaderDriver.seek(fixture.data, layout: layout, to: target)
            #expect(seek.landing?.frame == fixture.frames[0].readerFrame)
            #expect(seek.landing?.samplesToDrop == Int(target))
            #expect(seek.fetches.count == 1)
            #expect(seek.fetches.first?.lowerBound == layout.audioStart)
        }
    }

    /// Past the end or before the start is an error the caller decides about, with no fetch
    /// when STREAMINFO has the total.
    @Test(arguments: FLACFixture.allNames)
    func refusesATargetOutsideTheStream(name: String) throws {
        let fixture = try FLACFixture.shared(name)
        let layout = try Self.layout(of: fixture.data)
        for target in [fixture.totalSamples, fixture.totalSamples + 1, Int64.max, -1, Int64.min] {
            let seek = FLACReaderDriver.seek(fixture.data, layout: layout, to: target)
            #expect(seek.step == .failed(.sampleOutOfRange), "target \(target)")
            #expect(seek.fetches.isEmpty)
        }
    }

    /// Bytes handed over as one larger range, or as a slice of larger data, give the same landing.
    @Test func takesMoreBytesThanItAskedFor() throws {
        let fixture = try FLACFixture.shared(FLACFixture.cdName)
        let layout = try Self.layout(of: fixture.data)
        let target = fixture.totalSamples / 2 + 17
        var seek = FLACSeek(target: target, layout: layout)
        guard case .fetch(let range) = seek.step else {
            Issue.record("no fetch: \(seek.step)")
            return
        }
        // The whole file from the audio start on, as a slice that doesn't start at index 0.
        let padded = Data(repeating: 0, count: 3) + fixture.data
        let all = padded[(3 + fixture.audioStart)...]
        #expect(range.lowerBound >= layout.audioStart)
        let step = seek.feed(all, at: layout.audioStart)
        let expected = try #require(fixture.frame(holding: target))
        #expect(step == .done(FLACSeek.Landing(frame: expected.readerFrame, samplesToDrop: Int(target - expected.firstSample))))
        #expect(seek.fetches == 1)
    }

    /// Damaged frames and random bytes: a seek always ends, with the right frame or an error.
    @Test(arguments: FLACFixture.allNames)
    func endsOnDamagedFiles(name: String) throws {
        let fixture = try FLACFixture.shared(name)
        let layout = try Self.layout(of: fixture.data)
        var generator = SeededGenerator(seed: 77)
        var before = 0
        for trial in 0..<6 {
            var data = fixture.data
            let damagedIndex = generator.index(below: fixture.frames.count)
            let damaged = fixture.frames[damagedIndex]
            data[damaged.offset + generator.index(below: damaged.length)] ^= 0x04
            for _ in 0..<4 {
                let target = Int64(generator.index(below: Int(fixture.totalSamples)))
                let seek = FLACReaderDriver.seek(data, layout: layout, to: target)
                // Before the frame ahead of the damaged one (whose end a damaged header hides),
                // nothing is in the way: the seek has to land.
                let index = fixture.frames.lastIndex(where: { $0.firstSample <= target }) ?? 0
                if index < damagedIndex - 1 {
                    before += 1
                    #expect(seek.landing != nil, "trial \(trial), target \(target) in frame \(index), damage in \(damagedIndex): \(seek.step)")
                }
                switch seek.step {
                case .done(let landing):
                    #expect(landing.frame == fixture.frame(holding: target)?.readerFrame, "trial \(trial), target \(target)")
                    #expect(landing.frame.firstSample + Int64(landing.samplesToDrop) == target)
                case .failed:
                    break
                case .fetch:
                    Issue.record("trial \(trial), target \(target): no end after \(seek.fetches.count) fetches")
                }
                #expect(seek.fetches.count <= FLACSeek.maximumFetches, "trial \(trial), target \(target): \(seek.fetches.count) fetches")
            }
        }

        #expect(before > 0, "no target before the damage")

        // Random bytes behind the layout of a real stream.
        for trial in 0..<4 {
            let length = 20_000 + generator.index(below: 40_000)
            let data = Data((0..<length).map { _ in UInt8(truncatingIfNeeded: generator.next()) })
            let random = FLACLayout(streamInfo: layout.streamInfo, audioStart: 0, fileLength: Int64(length), isVariableBlockSize: false)
            let target = Int64(generator.index(below: Int(fixture.totalSamples)))
            let seek = FLACReaderDriver.seek(data, layout: random, to: target)
            guard case .failed = seek.step else {
                Issue.record("random trial \(trial): \(seek.step)")
                continue
            }
            #expect(seek.fetches.count <= FLACSeek.maximumFetches, "random trial \(trial): \(seek.fetches.count) fetches")
        }
    }

    // MARK: - Uneven bytes per sample

    /// The limit `FLACSeek` documents: 2 + 2 per probe + 2.
    @Test func theHardLimit() {
        #expect(FLACSeek.maximumGuesses == 8)
        #expect(FLACSeek.maximumFetches == 20)
    }

    /// A long silent start (a few bytes per frame) before loud frames (hundreds): the first
    /// proportional guess lands far off, the local rates bring the next ones close.
    @Test func seeksInAFileWithASilentStart() throws {
        let file = Self.unevenFile
        let layout = try Self.layout(of: file.data)
        #expect(file.frames.count == 2000)
        #expect(file.silentFrames == Set(0..<667))
        let counts = Self.check(
            file.data, layout: layout, frames: file.frames, total: file.totalSamples, bound: Self.fetchBound,
            edges: Self.unevenEdges, leftSamples: file.leftSamplesOffset(of:))
        #expect(counts.count > 120)
        let mean = Double(counts.reduce(0, +)) / Double(max(1, counts.count))
        #expect(mean <= 3, "\(mean) fetches per seek")
    }

    @Test func seeksInAFileWithASilentStartWithoutATotal() throws {
        let file = Self.unevenFileWithoutTotal
        let layout = try Self.layout(of: file.data)
        #expect(layout.streamInfo.totalSamples == 0)
        let counts = Self.check(
            file.data, layout: layout, frames: file.frames, total: file.totalSamples, bound: Self.fetchBound + 1,
            edges: Self.unevenEdges, leftSamples: file.leftSamplesOffset(of:))
        let mean = Double(counts.reduce(0, +)) / Double(max(1, counts.count))
        #expect(mean <= 3.5, "\(mean) fetches per seek")
        for target in [file.totalSamples, file.totalSamples + 1] {
            let seek = FLACReaderDriver.seek(file.data, layout: layout, to: target)
            #expect(seek.step == .failed(.sampleOutOfRange), "target \(target)")
            #expect(seek.fetches.count <= Self.fetchBound + 1, "target \(target): \(seek.fetches.count) fetches")
        }
    }

    // MARK: - Trailers

    /// A tag after the last frame: seeks into the last frame (and everywhere else) land; a
    /// target past the end is an error with or without a total.
    @Test(arguments: FLACTestFiles.trailers, [true, false])
    func seeksIntoTheLastFrameBeforeATrailer(trailer: FLACTestFiles.Trailer, total: Bool) throws {
        let file = FLACTestFiles.trailerFile(trailer, writesTotalSamples: total)
        let layout = try Self.layout(of: file.data)
        let bound = total ? Self.fetchBound : Self.fetchBound + 1
        Self.check(file.data, layout: layout, frames: file.frames, total: file.totalSamples, bound: bound, leftSamples: file.leftSamplesOffset(of:))

        let last = file.frames[file.frames.count - 1]
        for target in [last.firstSample, last.firstSample + 1, file.totalSamples - 1] {
            let seek = FLACReaderDriver.seek(file.data, layout: layout, to: target)
            #expect(seek.landing == FLACSeek.Landing(frame: last.readerFrame, samplesToDrop: Int(target - last.firstSample)), "target \(target)")
        }
        for target in [file.totalSamples, file.totalSamples + 1, file.totalSamples * 2] {
            let seek = FLACReaderDriver.seek(file.data, layout: layout, to: target)
            #expect(seek.step == .failed(.sampleOutOfRange), "target \(target)")
            #expect(seek.fetches.count <= bound, "target \(target): \(seek.fetches.count) fetches")
        }
    }

    // MARK: - Parts, lying sizes, many sections

    /// Every range handed over in parts of 512 bytes: the same landing (or error) and the same
    /// fetches counted as with whole ranges; asking for the rest isn't a fetch.
    @Test(arguments: FLACFixture.allNames)
    func takesRangesInParts(name: String) throws {
        let fixture = try FLACFixture.shared(name)
        let layout = try Self.layout(of: fixture.data)
        var split = false
        for target in Self.targets(frames: fixture.frames, total: fixture.totalSamples) + [fixture.totalSamples] {
            let whole = FLACReaderDriver.seek(fixture.data, layout: layout, to: target)
            let parts = FLACReaderDriver.seek(fixture.data, layout: layout, to: target, part: 512)
            #expect(parts.step == whole.step, "target \(target)")
            #expect(parts.counted == whole.counted, "target \(target)")
            #expect(whole.counted == whole.fetches.count)
            if parts.fetches.count > whole.fetches.count { split = true }
        }
        #expect(split, "no range was larger than a part")
    }

    @Test func takesRangesInPartsInAFileWithASilentStart() throws {
        let file = Self.unevenFileWithoutTotal
        let layout = try Self.layout(of: file.data)
        for target in Self.targets(frames: file.frames, total: file.totalSamples) {
            let whole = FLACReaderDriver.seek(file.data, layout: layout, to: target)
            let parts = FLACReaderDriver.seek(file.data, layout: layout, to: target, part: 1000)
            #expect(parts.step == whole.step, "target \(target)")
            #expect(parts.counted == whole.counted, "target \(target)")
        }
    }

    /// A STREAMINFO that claims frames of up to 16 MB (its 24 bit field full): the probes stay
    /// those of the largest verbatim frame, and seeks still land.
    @Test func boundsALyingLargestFrameSize() throws {
        let fixture = try FLACFixture.shared(FLACFixture.cdName)
        var data = fixture.data
        // STREAMINFO is at byte 8; its largest frame size at its bytes 7 to 9.
        for index in 8 + 7...8 + 9 { data[index] = 0xFF }
        let layout = try Self.layout(of: data)
        #expect(layout.streamInfo.maxFrameSize == 0xFF_FFFF)
        #expect(layout.maxFrameLength == layout.verbatimFrameLength)
        #expect(layout.verbatimFrameLength < 20_000)
        #expect(layout.verbatimFrameLength >= fixture.frames.map(\.length).max() ?? 0)
        let probe = FLACSeek(target: 0, layout: layout).probeLength
        #expect(probe == 3 * layout.verbatimFrameLength + FLACFrameHeader.maximumLength)
        Self.check(data, layout: layout, frames: fixture.frames, total: fixture.totalSamples, bound: Self.fetchBound)

        // A smaller claim stays as it is.
        let real = try Self.layout(of: fixture.data)
        #expect(real.maxFrameLength == real.streamInfo.maxFrameSize)
    }

    /// 2,000 frames in silent and loud sections of 1 to 50 frames (seeded): the local rates
    /// change all the time. The bounds are `FLACSeek`'s documented ones for this case.
    static let sectionsFile = FLACTestFiles.sectionsFile()
    static let sectionsFileWithoutTotal = FLACTestFiles.sectionsFile(writesTotalSamples: false)
    static let sectionsEdges = Array(Set(Array(stride(from: 0, to: 2000, by: 50)) + [1998, 1999])).sorted()

    @Test(arguments: [true, false])
    func seeksInAFileOfManySections(total: Bool) throws {
        let file = total ? Self.sectionsFile : Self.sectionsFileWithoutTotal
        let layout = try Self.layout(of: file.data)
        #expect((600...1400).contains(file.silentFrames.count), "\(file.silentFrames.count) silent frames")
        #expect(layout.streamInfo.totalSamples == (total ? file.totalSamples : 0))
        let counts = Self.check(
            file.data, layout: layout, frames: file.frames, total: file.totalSamples, bound: total ? 10 : 13,
            edges: Self.sectionsEdges, leftSamples: file.leftSamplesOffset(of:))
        #expect(counts.count > 120)
        let mean = Double(counts.reduce(0, +)) / Double(max(1, counts.count))
        #expect(mean <= (total ? 4.5 : 7.5), "\(mean) fetches per seek")
    }
}
