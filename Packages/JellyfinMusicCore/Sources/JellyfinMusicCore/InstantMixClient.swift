import Foundation

/// The server's Instant Mix for a song (Phase 38): the songs it suggests as similar, only as IDs.
/// The app looks them up in its saved library, so no other field is asked for. This is the
/// adapter boundary of that one request; `JellyfinLibraryClient` is the live implementation. It is
/// a protocol of its own, not a requirement of `LibraryClient`, so no sync fixture needs it.
///
/// Errors are `ConnectionError`s (`serverError(404)` for a seed the server doesn't know).
public protocol InstantMixClient: Sendable {
    /// Up to `limit` song IDs (each once, in the server's order, written as the server wrote them,
    /// which is the form the saved library stores) that the server suggests for `seedID`. The seed
    /// itself is never in the list, whatever form the server wrote it in.
    func instantMix(seedID: String, limit: Int) async throws -> [String]
}

/// Where the autoplay picker gets a client for the signed-in account.
@MainActor
public protocol InstantMixClientProvider: AnyObject {
    /// A client for `scope` on the current verified connection; throws when there is none (or
    /// it belongs to another account).
    func instantMixClient(for scope: LibraryScope) async throws -> any InstantMixClient
}

extension JellyfinLibraryClient: InstantMixClient {
    /// `GET Items/{seedID}/InstantMix?userId=&limit=` (read from the server's source and the SDK's;
    /// the `enableUserData` and `enableImages` switches are the route's own, off to keep the answer
    /// small). The answer has the shape of `/Items`; its first song is the seed, which is dropped
    /// wherever it is. Items that are not songs, have no usable ID or repeat an earlier one are
    /// left out. Ids are returned as the server wrote them (the library stores them so); the normalized
    /// form is used only to recognize the seed and repeats, the first form of an ID being kept. No logging here: `URLSessionTransport` logs the request, redacted.
    func instantMix(seedID: String, limit: Int) async throws -> [String] {
        guard JellyfinID.isValid(seedID), limit > 0 else { throw ConnectionError.invalidResponse }
        let (data, _) = try await api.get(at: alias, token: token, path: "Items/\(seedID)/InstantMix", query: [
            URLQueryItem(name: "userId", value: userID),
            URLQueryItem(name: "limit", value: String(limit)),
            URLQueryItem(name: "enableUserData", value: "false"),
            URLQueryItem(name: "enableImages", value: "false"),
        ])
        guard let response = try? JellyfinDecoding.makeDecoder().decode(ItemsResponseDTO.self, from: data) else {
            throw ConnectionError.invalidResponse
        }
        var seen: Set<String> = [JellyfinID.normalize(seedID)]
        var ids: [String] = []
        for item in response.items where JellyfinID.isValid(item.id) && (item.type ?? "Audio") == "Audio" {
            if seen.insert(JellyfinID.normalize(item.id)).inserted { ids.append(item.id) }
        }
        return Array(ids.prefix(limit))
    }
}
