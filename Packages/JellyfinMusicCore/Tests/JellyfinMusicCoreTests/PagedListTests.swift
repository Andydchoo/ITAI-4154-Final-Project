import Foundation
import Testing
@testable import JellyfinMusicCore

@Suite("Paged list")
@MainActor
struct PagedListTests {
    struct Row: Identifiable, Sendable { let id: Int }

    final class Source {
        var rows = (0..<45).map(Row.init)
        var calls: [(Int, Int)] = []
        func load(_ offset: Int, _ limit: Int) -> [Row] {
            calls.append((offset, limit))
            return Array(rows.dropFirst(offset).prefix(limit))
        }
    }

    @Test func loadsPagesUntilAShortPage() async {
        let source = Source()
        let list = PagedList<Row>(pageSize: 20) { source.load($0, $1) }
        await list.reload()
        #expect(list.items.count == 20 && !list.isComplete)

        await list.loadMore(ifNeededAfter: list.items[2])
        #expect(list.items.count == 20, "not near the end yet")
        await list.loadMore(ifNeededAfter: list.items[17])
        #expect(list.items.count == 40)
        await list.loadMore(ifNeededAfter: list.items[39])
        #expect(list.items.map(\.id) == Array(0..<45))
        #expect(list.isComplete)
        await list.loadNextPage()
        #expect(source.calls.map(\.0) == [0, 20, 40])
    }

    @Test func reloadKeepsTheLoadedDepthAndPicksUpChanges() async {
        let source = Source()
        let list = PagedList<Row>(pageSize: 20) { source.load($0, $1) }
        await list.reload()
        await list.loadNextPage()
        source.rows.removeFirst(3)

        await list.reload()

        #expect(source.calls.last! == (0, 40))
        #expect(list.items.first?.id == 3 && list.items.count == 40)
    }

    /// A source whose next load waits until the test lets it answer.
    @MainActor
    final class HeldSource {
        var rows: [Row]
        private var held: CheckedContinuation<Void, Never>?
        var holdsNext = false
        let holding: AsyncStream<Void>
        private let isHolding: AsyncStream<Void>.Continuation

        init(_ ids: Range<Int>) {
            rows = ids.map(Row.init)
            (holding, isHolding) = AsyncStream.makeStream(of: Void.self)
        }

        func load(_ offset: Int, _ limit: Int) async -> [Row] {
            if holdsNext {
                holdsNext = false
                await withCheckedContinuation { continuation in
                    held = continuation
                    isHolding.yield()
                }
            }
            return Array(rows.dropFirst(offset).prefix(limit))
        }

        func release() {
            held?.resume()
            held = nil
        }
    }

    @Test func theSameKeyReloadsInPlaceAndAnotherKeyStartsOver() async {
        let byTitle = Source()
        let byLength = Source()
        byLength.rows = (100..<145).map(Row.init)
        let list = PagedList<Row>(pageSize: 20)
        #expect(list.key == nil && list.items.isEmpty)

        await list.show("title") { byTitle.load($0, $1) }
        await list.loadNextPage()
        #expect(list.key == AnyHashable("title") && list.items.count == 40)

        // The store changed: the same listing again, at the same depth.
        byTitle.rows.removeFirst(3)
        await list.show("title") { byTitle.load($0, $1) }
        #expect(byTitle.calls.last! == (0, 40))
        #expect(list.items.first?.id == 3 && list.items.count == 40)

        // Another order: from the first page of the other listing.
        await list.show("length") { byLength.load($0, $1) }
        #expect(list.key == AnyHashable("length"))
        #expect(byLength.calls.last! == (0, 20))
        #expect(list.items.map(\.id) == Array(100..<120) && !list.isComplete)
        await list.loadNextPage()
        #expect(list.items.count == 40 && byLength.calls.last! == (20, 20))
    }

    @Test func aLatePageOfTheEarlierListingIsDropped() async {
        let earlier = HeldSource(0..<45)
        let later = Source()
        later.rows = (100..<145).map(Row.init)
        let list = PagedList<Row>(pageSize: 20)
        await list.show("earlier") { await earlier.load($0, $1) }
        earlier.holdsNext = true
        async let page: Void = list.loadNextPage()
        for await _ in earlier.holding { break }

        await list.show("later") { later.load($0, $1) }
        earlier.release()
        await page

        #expect(list.items.map(\.id) == Array(100..<120), "rows of the earlier listing were appended to the new one")
        await list.loadNextPage()
        #expect(list.items.map(\.id) == Array(100..<140))
    }
}
