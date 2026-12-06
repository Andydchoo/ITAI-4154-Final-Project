import Foundation
import Synchronization
import Testing
@testable import JellyfinMusicCore

/// Phase 38, increment 4, acceptance check 11 on real sockets: the picker with the app's own client
/// and `URLSession`, against the loopback test server (127.0.0.1 only) made to answer badly:
/// a slow first byte, a stall in the body, a dropped connection, a `404`, an empty list, a list of
/// songs the library doesn't hold. The picker's deadline is fired by hand in every test, so none
/// races two real timers; the server's delays are far longer than any test waits for.
@MainActor
@Suite("Autoplay picker on the loopback server")
struct AutoplayPickerLoopbackTests {
    nonisolated static let scope = AutoplayPickerTests.scope
    static let token = "loopback-token"
    private func song(_ n: Int) -> String { AutoplayPickerTests.song(n) }

    /// A JSON answer in the shape of `/Items` with the given IDs.
    static func body(_ ids: [String]) -> Data {
        let items = ids.map { #"{"Id":"\#($0)","Name":"Song","Type":"Audio"}"# }.joined(separator: ",")
        return Data(#"{"Items":[\#(items)],"TotalRecordCount":\#(ids.count)}"#.utf8)
    }

    struct Rig {
        let server: RangeTestServer
        let picker: AutoplayPicker
        let timers: HandTimers
        let seed: Track
        let store: LibraryStore

        var request: AutoplayRequest {
            AutoplayRequest(scope: AutoplayPickerLoopbackTests.scope, seed: seed, queuedTrackIDs: [seed.id], downloadedOnly: false, batchNumber: 0)
        }
    }

    /// Runs `body` with a loopback server that serves `blob` at any `…/InstantMix` path, and always stops it.
    private func withRig(blob: Data, _ body: (Rig) async throws -> Void) async throws {
        let directory = try TemporaryDirectory()
        let store = try await AutoplayPickerTests.library(directory)
        let server = try RangeTestServer(blob: blob)
        server.serveBlob(atPathsEndingWith: "/InstantMix")
        let url = try await server.start()
        let port = try #require(url.port)
        let base = try #require(URL(string: "http://127.0.0.1:\(port)"))
        let client = JellyfinLibraryClient(
            api: JellyfinAPI(transport: URLSessionTransport(), identity: ClientIdentity(device: "Test", deviceID: "dev", version: "1")),
            alias: ServerAlias(url: base, allowsInsecureHTTP: true), token: Self.token, userID: Self.scope.userID
        )
        let timers = HandTimers()
        let sources = AutoplayPicker.Sources(
            reader: { $0 == store.scope ? store.reader : nil }, mixClient: { _ in client }, downloadedTrackIDs: { _ in [] }
        )
        let picker = AutoplayPicker(sources: sources, sleep: { await timers.sleep($0) }, now: { AutoplayPickerTests.now }, salt: { _ in 7 })
        let found = try await store.reader.tracks(ids: [song(1)])
        let seed = try #require(found[song(1)])
        let rig = Rig(server: server, picker: picker, timers: timers, seed: seed, store: store)
        do {
            try await body(rig)
        } catch {
            timers.fireAll()
            server.stop()
            throw error
        }
        timers.fireAll()
        server.stop()
    }

    private func ids(_ batch: AutoplayBatch) -> Set<String> { Set(batch.tracks.map(\.id)) }
    private func songs(_ numbers: [Int]) -> Set<String> { Set(numbers.map(song)) }
    private let libraryOnly = [2, 3, 4, 5]

    /// Fails the test (it stops there) when the condition doesn't hold within 10 s of real time.
    private func eventually(_ what: String, _ condition: () -> Bool) async throws {
        for _ in 0..<2_000 where !condition() { try? await Task.sleep(for: .milliseconds(5)) }
        try #require(condition(), "timed out: \(what)")
    }

    @Test func aGoodAnswerIsRequestedWithTheTokenInTheHeaderOnlyAndMergedIn() async throws {
        let blob = Self.body([song(1), song(6), AutoplayPickerTests.unknownID, song(4)])
        try await withRig(blob: blob) { rig in
            let batch = await rig.picker.batch(for: rig.request)
            #expect(ids(batch) == songs([2, 3, 4, 5, 6]))
            #expect(batch.server == .answered(count: 2))
            let logged = try #require(rig.server.requests.first)
            #expect(rig.server.requests.count == 1)
            #expect(logged.method == "GET")
            #expect(logged.path == "/Items/\(song(1))/InstantMix")
            #expect(logged.target.contains("userId=\(Self.scope.userID)") && logged.target.contains("limit=50"))
            #expect(!logged.target.contains(Self.token))
            #expect(logged.authorization?.contains("Token=\"\(Self.token)\"") == true)
        }
    }

    @Test func aFirstByteThatComesAfterTheDeadlineGivesTheLibraryBatchAndEndsTheRequest() async throws {
        try await withRig(blob: Self.body([song(6)])) { rig in
            rig.server.shape(fromRequest: 1, RangeTestServer.Shape(firstByteDelay: .seconds(120)))
            let task = Task { await rig.picker.batch(for: rig.request) }
            let arrived = await rig.server.waitUntil { !$0.isEmpty }
            try #require(arrived, "the request never reached the server")
            try await eventually("the deadline's timer is parked") { rig.timers.started == 1 }
            rig.timers.fire(0)
            let finished = await finishes(task, "the batch after the deadline")
            let batch = try #require(finished)
            #expect(batch.server == .timedOut)
            #expect(ids(batch) == songs(libraryOnly), "from the library alone; tr6 never arrived")
            #expect(await rig.server.waitUntil { $0.first?.clientClosedEarly == true }, "the client gave up its connection")
        }
    }

    @Test func aBodyThatStallsHalfWayGivesTheLibraryBatchAfterTheDeadline() async throws {
        try await withRig(blob: Self.body([song(6), song(7), song(4), song(3)])) { rig in
            rig.server.answerAll(.stallAfter(bodyBytes: 40))
            let task = Task { await rig.picker.batch(for: rig.request) }
            let stalled = await rig.server.waitUntil { $0.first?.bodyBytesSent == 40 }
            try #require(stalled, "the server never sent the first 40 bytes")
            try await eventually("the deadline's timer is parked") { rig.timers.started == 1 }
            rig.timers.fire(0)
            let finished = await finishes(task, "the batch after the deadline")
            let batch = try #require(finished)
            #expect(batch.server == .timedOut)
            #expect(ids(batch) == songs(libraryOnly))
        }
    }

    @Test func aDroppedConnectionIsAFailedPartWithTheLibraryBatch() async throws {
        try await withRig(blob: Self.body([song(6), song(7), song(4), song(3)])) { rig in
            rig.server.answerAll(.cut(afterBodyBytes: 40))
            let batch = await rig.picker.batch(for: rig.request)
            #expect(batch.server == .failed)
            #expect(ids(batch) == songs(libraryOnly))
        }
    }

    @Test func aServerThatSaysNothingBeforeTheDeadlineIsTimedOut() async throws {
        try await withRig(blob: Self.body([song(6)])) { rig in
            rig.server.answerAll(.silent)
            let task = Task { await rig.picker.batch(for: rig.request) }
            let arrived = await rig.server.waitUntil { !$0.isEmpty }
            try #require(arrived, "the request never reached the server")
            try await eventually("the deadline's timer is parked") { rig.timers.started == 1 }
            rig.timers.fire(0)
            let finished = await finishes(task, "the batch after the deadline")
            let batch = try #require(finished)
            #expect(batch.server == .timedOut)
            #expect(ids(batch) == songs(libraryOnly))
        }
    }

    @Test func aNotFoundSeedIsAFailedPartAndNeverAnError() async throws {
        try await withRig(blob: Self.body([song(6)])) { rig in
            rig.server.answerAll(.notFound)
            let batch = await rig.picker.batch(for: rig.request)
            #expect(batch.server == .failed)
            #expect(ids(batch) == songs(libraryOnly))
        }
    }

    @Test func aServerErrorAndARedirectAreFailedParts() async throws {
        try await withRig(blob: Self.body([song(6)])) { rig in
            rig.server.answerNext(.serverError, .redirect(to: URL(string: "http://127.0.0.1:9/elsewhere")!))
            for _ in 0..<2 {
                let batch = await rig.picker.batch(for: rig.request)
                #expect(batch.server == .failed)
                #expect(ids(batch) == songs(libraryOnly))
            }
            #expect(rig.server.requests.count == 2, "the redirect was not followed")
        }
    }

    @Test func anEmptyListIsAnsweredWithNothing() async throws {
        try await withRig(blob: Self.body([])) { rig in
            let batch = await rig.picker.batch(for: rig.request)
            #expect(batch.server == .answered(count: 0))
            #expect(ids(batch) == songs(libraryOnly))
        }
    }

    @Test func aListOfUnknownSongsIsAnsweredWithNothing() async throws {
        let unknown = (1...5).map { FakeLibraryServer.hex("zz", $0) }
        try await withRig(blob: Self.body(unknown)) { rig in
            let batch = await rig.picker.batch(for: rig.request)
            #expect(batch.server == .answered(count: 0))
            #expect(ids(batch) == songs(libraryOnly))
        }
    }

    @Test func aBodyThatIsNotJSONIsAFailedPart() async throws {
        try await withRig(blob: Data("<html>a login page</html>".utf8)) { rig in
            let batch = await rig.picker.batch(for: rig.request)
            #expect(batch.server == .failed)
            #expect(ids(batch) == songs(libraryOnly))
        }
    }
}
