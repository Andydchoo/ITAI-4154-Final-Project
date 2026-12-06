import Foundation
import Testing
@testable import JellyfinMusicCore

/// Phase 38, increment 4: the request for the server's Instant Mix, on the app's own client.
/// The transport is the scripted one of the personal client's tests; nothing here leaves the Mac.
@Suite("Instant Mix request")
struct InstantMixClientTests {
    static let user = FakeLibraryServer.hex("us", 1)
    static let seed = FakeLibraryServer.hex("tr", 1)

    let transport = ScriptedTransport()

    var client: JellyfinLibraryClient {
        JellyfinLibraryClient(
            api: JellyfinAPI(transport: transport, identity: ClientIdentity(device: "Test", deviceID: "dev", version: "1")),
            alias: ServerAlias(url: try! ServerURL.parse("https://music.example.com"), allowsInsecureHTTP: false),
            token: "secret-token", userID: Self.user
        )
    }

    private func song(_ n: Int) -> String { FakeLibraryServer.hex("tr", n) }

    /// A `/Items`-shaped answer of audio items.
    private func answer(_ ids: [String], type: String? = "Audio", total: Int? = nil) -> String {
        let items = ids.map { #"{"Id":"\#($0)","Name":"Song"\#(type.map { #","Type":"\#($0)""# } ?? "")}"# }
        return #"{"Items":[\#(items.joined(separator: ","))],"TotalRecordCount":\#(total ?? ids.count)}"#
    }

    private func mixPath(_ id: String? = nil) -> String { "GET /Items/\(id ?? Self.seed)/InstantMix" }

    @Test func theRequestIsTheDocumentedRouteWithOnlyItsOwnQueryNames() async throws {
        transport.on(mixPath(), .init(status: 200, body: answer([song(2)])))
        _ = try await client.instantMix(seedID: Self.seed, limit: 50)
        #expect(transport.lines == [
            "GET /Items/\(Self.seed)/InstantMix?userId=\(Self.user)&limit=50&enableUserData=false&enableImages=false",
        ])
    }

    @Test func theTokenTravelsOnlyInTheHeader() async throws {
        transport.on(mixPath(), .init(status: 200, body: answer([])))
        _ = try await client.instantMix(seedID: Self.seed, limit: 50)
        let request = try #require(transport.requests.first)
        #expect(request.value(forHTTPHeaderField: "Authorization")?.contains("Token=\"secret-token\"") == true)
        #expect(request.url?.absoluteString.contains("secret-token") == false)
        #expect(request.httpMethod == "GET" || request.httpMethod == nil)
    }

    @Test func theSeedIsDroppedWhereverItIsAndSongsKeepTheServersOrder() async throws {
        transport.on(mixPath(), .init(status: 200, body: answer([Self.seed, song(2), song(3)])),
                     .init(status: 200, body: answer([song(4), song(5), Self.seed, song(6)])))
        #expect(try await client.instantMix(seedID: Self.seed, limit: 50) == [song(2), song(3)])
        #expect(try await client.instantMix(seedID: Self.seed, limit: 50) == [song(4), song(5), song(6)])
    }

    @Test func idsComeBackAsTheServerWroteThemAndTheSeedIsRecognizedInAnyForm() async throws {
        let s = Array(Self.seed)
        let guid = String(s[0..<8]) + "-" + String(s[8..<12]) + "-" + String(s[12..<16]) + "-" + String(s[16..<20]) + "-" + String(s[20..<32])
        let upper = "ABCDEF" + String(repeating: "0", count: 26)
        let dashed = "abcdef00-0000-0000-0000-000000000001"
        transport.on(mixPath(), .init(status: 200, body: answer([guid.uppercased(), upper, song(2), dashed])))
        // The seed written as a dashed upper-case GUID is still the seed. The others are returned in the
        // form written, which is how the library stores them: matching them is the library's.
        #expect(try await client.instantMix(seedID: Self.seed, limit: 50) == [upper, song(2), dashed])
    }

    @Test func twoFormsOfTheSameIDCountOnceAndTheFirstIsKept() async throws {
        let plain = "abcdef" + String(repeating: "0", count: 26)
        let upperDashed = "ABCDEF00-0000-0000-0000-000000000000"
        transport.on(mixPath(), .init(status: 200, body: answer([upperDashed, song(2), plain])),
                     .init(status: 200, body: answer([plain, song(2), upperDashed])))
        #expect(try await client.instantMix(seedID: Self.seed, limit: 50) == [upperDashed, song(2)])
        #expect(try await client.instantMix(seedID: Self.seed, limit: 50) == [plain, song(2)])
    }

    @Test func duplicatesAreRemovedKeepingTheFirstPlace() async throws {
        transport.on(mixPath(), .init(status: 200, body: answer([song(2), song(3), song(2), song(4), song(3)])))
        #expect(try await client.instantMix(seedID: Self.seed, limit: 50) == [song(2), song(3), song(4)])
    }

    @Test func idsThatCantBeUsedSafelyAreDropped() async throws {
        let bad = ["../etc", "zz-not-hex", "", String(repeating: "a", count: 65)]
        transport.on(mixPath(), .init(status: 200, body: answer(bad + [song(2)])))
        #expect(try await client.instantMix(seedID: Self.seed, limit: 50) == [song(2)])
    }

    @Test func itemsThatAreNotSongsAreLeftOut() async throws {
        let body = #"""
        {"Items":[{"Id":"\#(song(2))","Type":"Audio"},{"Id":"\#(song(3))","Type":"MusicAlbum"},
        {"Id":"\#(song(4))","Type":"Playlist"},{"Id":"\#(song(5))"},{"Name":"no id at all"},"junk",{"Id":"\#(song(6))","Type":"Audio"}],
        "TotalRecordCount":7}
        """#
        transport.on(mixPath(), .init(status: 200, body: body))
        // A missing type is accepted (the library lookup keeps only songs it holds); undecodable entries are skipped.
        #expect(try await client.instantMix(seedID: Self.seed, limit: 50) == [song(2), song(5), song(6)])
    }

    @Test func noMoreThanTheLimitIsReturned() async throws {
        transport.on(mixPath(), .init(status: 200, body: answer((2...20).map(song))))
        #expect(try await client.instantMix(seedID: Self.seed, limit: 5) == (2...6).map(song))
    }

    @Test func anEmptyAnswerIsAnEmptyList() async throws {
        transport.on(mixPath(), .init(status: 200, body: #"{"Items":[],"TotalRecordCount":0}"#))
        #expect(try await client.instantMix(seedID: Self.seed, limit: 50).isEmpty)
    }

    @Test func anUnknownSeedIsAnError() async throws {
        transport.on(mixPath(), .init(status: 404, body: ""))
        await #expect(throws: ConnectionError.serverError(404)) { _ = try await client.instantMix(seedID: Self.seed, limit: 50) }
    }

    @Test func aBodyThatIsNotTheExpectedShapeIsAnError() async throws {
        transport.on(mixPath(), .init(status: 200, body: "<html>not json</html>"))
        await #expect(throws: ConnectionError.invalidResponse) { _ = try await client.instantMix(seedID: Self.seed, limit: 50) }
    }

    @Test func aRedirectIsNeverFollowed() async throws {
        transport.on(mixPath(), .init(status: 302, body: "", headers: ["Location": "https://elsewhere.example.com/"]))
        await #expect(throws: ConnectionError.redirected) { _ = try await client.instantMix(seedID: Self.seed, limit: 50) }
        #expect(transport.requests.count == 1)
    }

    @Test func aSeedThatCouldShapeTheURLIsRefusedWithoutSendingAnything() async throws {
        for bad in ["", "../Users", "ab/cd", "zz", "tr1?x=1", String(repeating: "a", count: 65)] {
            await #expect(throws: ConnectionError.invalidResponse) { _ = try await client.instantMix(seedID: bad, limit: 50) }
        }
        #expect(transport.requests.isEmpty)
    }

    @Test func aLimitBelowOneSendsNothing() async throws {
        await #expect(throws: ConnectionError.invalidResponse) { _ = try await client.instantMix(seedID: Self.seed, limit: 0) }
        #expect(transport.requests.isEmpty)
    }
}
