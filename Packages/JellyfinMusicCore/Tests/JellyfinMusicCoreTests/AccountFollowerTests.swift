import Foundation
import Testing
@testable import JellyfinMusicCore

/// A fetch the test lets go on when it chooses.
@MainActor
private final class HeldFetch {
    private var held: CheckedContinuation<Void, Never>?
    let holding: AsyncStream<Void>
    private let isHolding: AsyncStream<Void>.Continuation

    init() {
        (holding, isHolding) = AsyncStream.makeStream(of: Void.self)
    }

    func hold() async {
        await withCheckedContinuation { continuation in
            held = continuation
            isHolding.yield()
        }
    }

    func release() {
        held?.resume()
        held = nil
    }
}

@MainActor
@Suite("Account follower")
final class AccountFollowerTests {
    static let scope = LibraryScope(serverID: FakeLibraryServer.hex("sv", 1), userID: FakeLibraryServer.hex("us", 1))
    static let otherScope = LibraryScope(serverID: FakeLibraryServer.hex("sv", 1), userID: FakeLibraryServer.hex("us", 2))

    let directory: TemporaryDirectory
    let store: LibraryStore
    let follower = AccountFollower()

    init() throws {
        directory = try TemporaryDirectory()
        store = try LibraryStore.open(Self.scope, in: directory.location)
    }

    /// One connection check that fetches `value`; returns what was applied (nil: nothing).
    private func check(_ value: String, when available: Bool = true, hold: HeldFetch? = nil) async -> [String?]? {
        var applied: [String?]?
        await follower.refresh(when: available) { _ in
            await hold?.hold()
            return value
        } failed: { _ in
        } apply: { resource, _ in
            applied = [resource]
        }
        return applied
    }

    @Test func attachingTheSameStoreAgainChangesNothing() throws {
        #expect(follower.attach(store))
        let generation = follower.generation
        #expect(!follower.attach(store))
        #expect(follower.generation == generation && follower.isCurrent(generation))
        #expect(follower.attach(nil))
        #expect(follower.store == nil && !follower.isCurrent(generation))
        #expect(!follower.attach(nil))
    }

    @Test func nothingIsFetchedOrAppliedWithoutAnAccount() async {
        follower.hasConnection = true
        #expect(await check("a") == nil)
    }

    @Test func withoutAConnectionNoResourceIsAppliedAndNothingIsFetched() async {
        _ = follower.attach(store)
        var fetched = false
        var applied: [String?] = []
        await follower.refresh { _ in
            fetched = true
            return "a"
        } failed: { _ in
        } apply: { resource, _ in
            applied.append(resource)
        }
        #expect(!fetched)
        #expect(applied == [nil])

        follower.hasConnection = true
        #expect(await check("a", when: false) == [nil], "a further condition (the network path) isn't met")
        #expect(await check("a") == ["a"])
    }

    @Test func theFetchGetsTheAccountsScope() async {
        _ = follower.attach(store)
        follower.hasConnection = true
        var asked: LibraryScope?
        await follower.refresh { scope in
            asked = scope
            return 1
        } failed: { _ in
        } apply: { _, _ in
        }
        #expect(asked == Self.scope)
    }

    @Test func aFailedFetchIsReportedAndAppliedAsNoResource() async {
        _ = follower.attach(store)
        follower.hasConnection = true
        var failures: [ConnectionError] = []
        var applied: [String?] = []
        await follower.refresh { _ -> String in
            throw ConnectionError.unreachable
        } failed: { error in
            failures.append(ConnectionError(error))
        } apply: { resource, _ in
            applied.append(resource)
        }
        #expect(failures == [.unreachable])
        #expect(applied == [nil])
    }

    @Test func anOlderCheckIsDroppedWhenANewerOneStartedMeanwhile() async {
        _ = follower.attach(store)
        follower.hasConnection = true
        let slow = HeldFetch()
        async let older = check("older", hold: slow)
        for await _ in slow.holding { break }
        // The connection was lost meanwhile: the newer check applies "no resource".
        follower.hasConnection = false
        #expect(await check("newer") == [nil])
        slow.release()
        #expect(await older == nil, "the slow check for the earlier connected state won")
    }

    @Test func aCheckIsDroppedWhenTheAccountChangedMeanwhile() async throws {
        _ = follower.attach(store)
        follower.hasConnection = true
        let slow = HeldFetch()
        async let earlier = check("earlier account", hold: slow)
        for await _ in slow.holding { break }
        let other = try LibraryStore.open(Self.otherScope, in: directory.location)
        #expect(follower.attach(other))
        slow.release()
        #expect(await earlier == nil)
    }

    @Test func applyCanSeeThatANewerCheckStartedWhileItWaited() async {
        _ = follower.attach(store)
        follower.hasConnection = true
        let waiting = HeldFetch()
        var newestAfterWaiting: Bool?
        async let first: Void = follower.refresh { _ in
            "first"
        } failed: { _ in
        } apply: { _, isNewest in
            #expect(isNewest())
            await waiting.hold()
            newestAfterWaiting = isNewest()
        }
        for await _ in waiting.holding { break }
        #expect(await check("second") == ["second"])
        waiting.release()
        await first
        #expect(newestAfterWaiting == false)
    }
}
