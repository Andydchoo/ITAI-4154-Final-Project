import Foundation
@testable import JellyfinMusicCore
import Testing

/// A converted song for the tests (Phase 35, increment 6): the `ffmpeg` ADTS fixture (`adts-ff`,
/// 4 s; what the server's `stream.aac` is made with) one or more times in a row (each ADTS frame
/// stands alone, so the repeats are one valid stream), with where its frames start.
struct ConvertedTestStream: Sendable {
    let data: Data
    /// Where each frame starts, and the stream's end.
    let edges: [Int]
    static let sampleRate = 44_100

    var frames: Int { edges.count - 1 }
    var samples: Int64 { Int64(frames) * 1_024 }
    var seconds: Double { Double(samples) / Double(Self.sampleRate) }
    /// The first byte of the frame that holds `seconds`.
    func edge(atSeconds seconds: Double) -> Int { edges[min(frames, Int(seconds * Double(Self.sampleRate) / 1_024))] }

    static func make(repeats: Int = 1) throws -> ConvertedTestStream {
        let fixture = try AudioStreamFixture.load(AudioStreamFixture.adtsFF)
        var data = Data()
        for _ in 0..<repeats { data.append(fixture.data) }
        let first = try #require(data.withUnsafeBytes { EngineFrameHeader.parse(.adts, $0, at: 0) })
        var run = EngineFrameRun(format: .adts, stream: first.stream, firstIndex: 0, offset: 0, fileLength: Int64(data.count),
                                 tagEnds: [Int64(data.count)], limit: nil)
        run.extend(data, at: 0)
        try #require(run.isEnded && !run.endsInsideAFrame && run.endIndex == fixture.listing.frames * repeats)
        let edges = (0..<run.endIndex).compactMap { run.bounds(of: $0).map { Int($0.lowerBound) } } + [data.count]
        return ConvertedTestStream(data: data, edges: edges)
    }

    /// The stream's samples as the ADTS reader decodes them from a file (left and right in turn).
    func decoded() async throws -> [Int32] {
        var values: [Int32] = []
        try await TemporaryFolder.with { folder in
            let url = folder.appending(path: "converted.aac")
            try data.write(to: url)
            values = try await AudioStreamTestFiles.decode(url, kind: .adts).values
        }
        return values
    }
}
