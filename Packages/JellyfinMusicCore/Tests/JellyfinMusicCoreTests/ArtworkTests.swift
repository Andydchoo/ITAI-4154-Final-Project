import Foundation
import Testing
@testable import JellyfinMusicCore

@Suite("Artwork cache contract")
struct ArtworkTests {
    let server = FakeLibraryServer.hex("sv", 1)
    let item = FakeLibraryServer.hex("al", 1)

    @Test func noTagOrInvalidIDMeansNoArtwork() {
        #expect(ArtworkRequest(serverID: server, itemID: item, tag: nil, size: .row) == nil)
        #expect(ArtworkRequest(serverID: server, itemID: item, tag: "", size: .row) == nil)
        #expect(ArtworkRequest(serverID: server, itemID: "../etc/passwd", tag: "t", size: .row) == nil)
    }

    @Test func pathIsRelativeAndBuiltFromIDsAndHashesOnly() throws {
        let request = try #require(ArtworkRequest(serverID: server, itemID: item, tag: "../../evil tag", size: .tile))
        #expect(request.relativePath.hasPrefix("Artwork/\(server)/\(item)-"))
        #expect(request.relativePath.hasSuffix("-360.jpg"))
        #expect(!request.relativePath.contains("evil") && !request.relativePath.contains(".."))
        let base = URL(filePath: "/tmp/base")
        #expect(ArtworkCache.resolve(request.relativePath, in: base)?.path().hasPrefix("/tmp/base/Artwork/") == true)
        #expect(ArtworkCache.resolve("../outside.jpg", in: base) == nil)
        #expect(ArtworkCache.resolve("/absolute.jpg", in: base) == nil)
    }

    @Test func keyChangesWithTagSizeAndServer() throws {
        let a = try #require(ArtworkRequest(serverID: server, itemID: item, tag: "t1", size: .row))
        let newTag = try #require(ArtworkRequest(serverID: server, itemID: item, tag: "t2", size: .row))
        let bigger = try #require(ArtworkRequest(serverID: server, itemID: item, tag: "t1", size: .header))
        let otherServer = try #require(ArtworkRequest(serverID: FakeLibraryServer.hex("sv", 2), itemID: item, tag: "t1", size: .row))
        let keys = [a, newTag, bigger, otherServer].map(\.cacheKey)
        #expect(Set(keys).count == 4)
        #expect(Set([a, newTag, bigger, otherServer].map(\.relativePath)).count == 4)
    }

    @Test func urlUsesTheImageEndpointOnTheGivenAlias() throws {
        let request = try #require(ArtworkRequest(serverID: server, itemID: item, tag: "abc", size: .row))
        let url = request.url(on: URL(string: "https://music.example.com")!)
        #expect(url.absoluteString == "https://music.example.com/Items/\(item)/Images/Primary?tag=abc&maxWidth=144&maxHeight=144&quality=90")
    }
}
