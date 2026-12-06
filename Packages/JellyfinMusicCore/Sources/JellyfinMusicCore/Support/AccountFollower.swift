import Foundation

/// The lifecycle the Downloads and Personal models share. Each follows the signed-in
/// account's store (`attach`), and each holds something bound to the verified connection (a
/// download source, a personal client) that it fetches again whenever the connection
/// changes (`refresh`).
///
/// Two rules live here:
/// - Work started for an earlier account stops: it keeps the `generation` it started with
///   and compares it after every `await` (`isCurrent`).
/// - Only the newest connection check is applied: two quick connection changes must not let
///   the older, slower fetch win over the newer result.
@MainActor
final class AccountFollower {
    /// The account's open store, nil while signed out.
    private(set) var store: LibraryStore?
    /// Changes whenever the account does.
    private(set) var generation = 0
    /// Whether a verified connection to the account's server exists.
    var hasConnection = false
    /// Counts `refresh` calls.
    private var refreshes = 0

    /// Follows `store`'s account (or none). False when it is the store already followed;
    /// otherwise everything started for the previous account is outdated from now on.
    func attach(_ store: LibraryStore?) -> Bool {
        guard store !== self.store else { return false }
        generation += 1
        self.store = store
        return true
    }

    /// Whether the account is still the one work with `generation` was started for.
    func isCurrent(_ generation: Int) -> Bool {
        generation == self.generation
    }

    /// One connection check: fetches the account's connection-bound resource and hands it to
    /// `apply`, unless the account changed or a newer check started meanwhile.
    ///
    /// - Parameters:
    ///   - available: a further condition for fetching at all (the network path).
    ///   - fetch: the resource for the current connection; not called without a connection.
    ///   - failed: `fetch` threw; `apply` then gets nil, as without a connection.
    ///   - apply: gets the resource, and a check to repeat after its own `await`s: whether
    ///     this is still the newest connection check.
    func refresh<Resource>(
        when available: Bool = true,
        fetch: @MainActor (LibraryScope) async throws -> Resource,
        failed: @MainActor (any Error) -> Void,
        apply: @MainActor (Resource?, _ isNewest: @MainActor () -> Bool) async -> Void
    ) async {
        guard let scope = store?.scope else { return }
        let attempt = generation
        refreshes += 1
        let ticket = refreshes
        var resource: Resource?
        if hasConnection, available {
            do {
                resource = try await fetch(scope)
            } catch {
                failed(error)
            }
        }
        guard attempt == generation, ticket == refreshes else { return }
        await apply(resource) { ticket == self.refreshes }
    }
}
