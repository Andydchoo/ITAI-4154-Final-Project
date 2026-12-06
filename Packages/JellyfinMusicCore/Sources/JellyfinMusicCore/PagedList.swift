import Foundation
import Observation

/// A long list loaded from the local store a page at a time as the user scrolls, so a
/// 50,000-song library never has to be in memory at once.
@MainActor
@Observable
public final class PagedList<Item: Identifiable & Sendable> {
    public private(set) var items: [Item] = []
    /// True once a page came back short: there is nothing more to load.
    public private(set) var isComplete = false
    public let pageSize: Int

    /// What the list shows, when it was started with `show(_:load:)`. A view can use it as
    /// its identity, so another listing starts at the top.
    public private(set) var key: AnyHashable?

    private var load: (_ offset: Int, _ limit: Int) async -> [Item]
    private var isLoading = false
    /// Incremented by `reload`, so a page that arrives after a reload is dropped.
    private var generation = 0

    public init(pageSize: Int = 200, load: @escaping (_ offset: Int, _ limit: Int) async -> [Item]) {
        self.pageSize = pageSize
        self.load = load
    }

    /// A list without a listing yet; `show(_:load:)` gives it one.
    public convenience init(pageSize: Int = 200) {
        self.init(pageSize: pageSize) { _, _ in [] }
    }

    /// Shows the listing `key` names. The same key again re-reads it in place and keeps the
    /// scroll depth (the store changed). Another key starts over: the rows go at once and
    /// the first page is read with `load` (another sort order); a page of the earlier
    /// listing that arrives late is dropped.
    public func show(_ key: some Hashable, load: @escaping (_ offset: Int, _ limit: Int) async -> [Item]) async {
        let key = AnyHashable(key)
        if key != self.key {
            self.key = key
            self.load = load
            items = []
            isComplete = false
        }
        await reload()
    }

    /// Loads the next page when `item` is among the last rows shown.
    public func loadMore(ifNeededAfter item: Item) async {
        guard !isComplete, !isLoading,
              let index = items.lastIndex(where: { $0.id == item.id }),
              index >= items.count - pageSize / 4
        else { return }
        await loadNextPage()
    }

    public func loadNextPage() async {
        guard !isComplete, !isLoading else { return }
        isLoading = true
        let attempt = generation
        let page = await load(items.count, pageSize)
        isLoading = false
        guard attempt == generation else { return }
        items += page
        isComplete = page.count < pageSize
    }

    /// Re-reads everything loaded so far (at least one page), e.g. after a sync changed the
    /// store, keeping the scroll depth.
    public func reload() async {
        generation += 1
        let attempt = generation
        let count = max(items.count, pageSize)
        let fresh = await load(0, count)
        guard attempt == generation else { return }
        items = fresh
        isComplete = fresh.count < count
        isLoading = false
    }
}
