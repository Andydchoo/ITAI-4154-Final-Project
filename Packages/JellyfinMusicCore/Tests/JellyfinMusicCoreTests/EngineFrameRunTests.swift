import Foundation
@testable import JellyfinMusicCore
import Testing

/// The frame run on bytes whose end isn't known yet (Phase 35, increment 6: a converted song as
/// it arrives): counted as they come, no tags looked for, the end told late.
@Suite("Frame run of unknown length")
struct EngineFrameRunTests {
    struct Fixture {
        let data: Data
        let frames: Int
        let stream: UInt32
        /// Where each frame starts, and the file's end.
        let edges: [Int]
    }

    static func fixture() throws -> Fixture {
        let file = try AudioStreamFixture.load(AudioStreamFixture.adtsLC)
        let first = try #require(file.data.withUnsafeBytes { EngineFrameHeader.parse(.adts, $0, at: 0) })
        var whole = EngineFrameRun(format: .adts, stream: first.stream, firstIndex: 0, offset: 0, fileLength: Int64(file.data.count),
                                   tagEnds: [Int64(file.data.count)], limit: nil)
        whole.extend(file.data, at: 0)
        try #require(whole.isEnded && whole.endIndex == file.listing.frames)
        let edges = (0..<whole.endIndex).compactMap { whole.bounds(of: $0).map { Int($0.lowerBound) } } + [file.data.count]
        return Fixture(data: file.data, frames: whole.endIndex, stream: first.stream, edges: edges)
    }

    static func unknown(_ fixture: Fixture) -> EngineFrameRun {
        EngineFrameRun(format: .adts, stream: fixture.stream, firstIndex: 0, offset: 0, fileLength: nil, tagEnds: nil, limit: nil)
    }

    /// Feeds `run` the bytes up to `stop` in pieces of `piece`, each from the run's next header on
    /// (as a reader is supplied).
    static func arrive(_ run: inout EngineFrameRun, _ data: Data, upTo stop: Int, piece: Int) {
        var arrived = 0
        while arrived < stop, run.state == .open {
            arrived = min(stop, arrived + piece)
            let from = Int(run.next)
            if from < arrived { run.extend(data.subdata(in: from..<arrived), at: Int64(from)) }
        }
    }

    @Test(arguments: [371, 4_096, 65_536])
    func everyFrameIsCountedAsItsBytesArriveAndTheLengthEndsIt(_ piece: Int) throws {
        let fixture = try Self.fixture()
        var run = Self.unknown(fixture)
        #expect(!run.endIsKnown)
        Self.arrive(&run, fixture.data, upTo: fixture.data.count, piece: piece)
        #expect(run.state == .open, "no end by bytes while the length is unknown")
        #expect(!run.awaitsTail)
        #expect(run.endIndex == fixture.frames)
        run.setFileLength(Int64(fixture.data.count))
        #expect(run.isEnded)
        #expect(run.endIsKnown)
        #expect(!run.endsInsideAFrame)
        #expect(run.endIndex == fixture.frames)
        #expect(run.next == Int64(fixture.data.count))
    }

    @Test func bytesThatEndOnAFramesEdgeEndTheRunThere() throws {
        let fixture = try Self.fixture()
        let half = fixture.frames / 2
        var run = Self.unknown(fixture)
        Self.arrive(&run, fixture.data, upTo: fixture.edges[half], piece: 4_096)
        #expect(run.state == .open)
        run.setFileLength(Int64(fixture.edges[half]))
        #expect(run.isEnded)
        #expect(!run.endsInsideAFrame)
        #expect(run.endIndex == half)
    }

    /// A cut inside a header (1 to 6 bytes of it), at its end, and inside the frame's data: the
    /// frame isn't counted, and the run says the bytes ended inside one.
    @Test(arguments: [1, 6, 7, 9, 100])
    func bytesThatEndInsideAFrameSaySo(_ extra: Int) throws {
        let fixture = try Self.fixture()
        let half = fixture.frames / 2
        let end = fixture.edges[half] + extra
        var run = Self.unknown(fixture)
        Self.arrive(&run, fixture.data, upTo: end, piece: 4_096)
        run.setFileLength(Int64(end))
        #expect(run.isEnded)
        #expect(run.endsInsideAFrame)
        #expect(run.endIndex == half, "the cut frame isn't counted")
        #expect(run.next == Int64(fixture.edges[half]))
    }

    /// The length told while bytes after the last frame counted haven't been looked at yet: they
    /// are counted against it by the next `extend`, a whole frame as a frame, a cut one as a cut.
    @Test func theLengthToldBeforeTheLastBytesWereCounted() throws {
        let fixture = try Self.fixture()
        let half = fixture.frames / 2
        // Whole: counted to frame `half - 3`, then told the end at frame `half`'s start.
        var whole = Self.unknown(fixture)
        Self.arrive(&whole, fixture.data, upTo: fixture.edges[half - 3], piece: 4_096)
        whole.setFileLength(Int64(fixture.edges[half]))
        #expect(whole.state == .open, "bytes are left to count")
        #expect(!whole.endsInsideAFrame)
        let from = Int(whole.next)
        whole.extend(fixture.data.subdata(in: from..<fixture.edges[half]), at: Int64(from))
        #expect(whole.isEnded)
        #expect(!whole.endsInsideAFrame)
        #expect(whole.endIndex == half)
        // Cut: the same, the end 40 bytes into frame `half`.
        var cut = Self.unknown(fixture)
        Self.arrive(&cut, fixture.data, upTo: fixture.edges[half - 3], piece: 4_096)
        let end = fixture.edges[half] + 40
        cut.setFileLength(Int64(end))
        #expect(cut.state == .open)
        let start = Int(cut.next)
        cut.extend(fixture.data.subdata(in: start..<end), at: Int64(start))
        #expect(cut.isEnded)
        #expect(cut.endsInsideAFrame)
        #expect(cut.endIndex == half)
        // Cut inside a header that the count reaches only after the length was told.
        var header = Self.unknown(fixture)
        Self.arrive(&header, fixture.data, upTo: fixture.edges[half - 3], piece: 4_096)
        let short = fixture.edges[half] + 3
        header.setFileLength(Int64(short))
        let begin = Int(header.next)
        header.extend(fixture.data.subdata(in: begin..<short), at: Int64(begin))
        #expect(header.isEnded)
        #expect(header.endsInsideAFrame)
        #expect(header.endIndex == half)
    }

    @Test func nothingArrivedAndALengthOfZeroIsAnEndWithoutFrames() throws {
        let fixture = try Self.fixture()
        var run = Self.unknown(fixture)
        run.setFileLength(0)
        #expect(run.isEnded)
        #expect(!run.endsInsideAFrame)
        #expect(run.endIndex == 0)
    }

    /// No tags are looked for in a source of unknown length: what isn't a header is damage at once.
    @Test func zerosWhereAHeaderHasToBeAreDamageAtOnce() throws {
        let fixture = try Self.fixture()
        let half = fixture.frames / 2
        var bytes = fixture.data
        bytes[fixture.edges[half]] = 0
        bytes[fixture.edges[half] + 1] = 0
        var run = Self.unknown(fixture)
        Self.arrive(&run, bytes, upTo: bytes.count, piece: 4_096)
        #expect(run.isDamaged)
        #expect(!run.awaitsTail)
        #expect(run.endIndex == half)
    }

    /// A file of known length cut inside a frame still ends before it (increment 5a's ruling), and
    /// says where it ended.
    @Test func aFileOfKnownLengthCutInsideAFrameEndsBeforeIt() throws {
        let fixture = try Self.fixture()
        let half = fixture.frames / 2
        let end = fixture.edges[half] + 40
        var run = EngineFrameRun(format: .adts, stream: fixture.stream, firstIndex: 0, offset: 0, fileLength: Int64(end), tagEnds: [Int64(end)], limit: nil)
        run.extend(fixture.data.prefix(end), at: 0)
        #expect(run.isEnded)
        #expect(run.endIndex == half)
        #expect(run.endsInsideAFrame)
        // The length was known: telling it again changes nothing.
        run.setFileLength(Int64(fixture.data.count))
        #expect(run.isEnded)
        #expect(run.endIndex == half)
    }
}
