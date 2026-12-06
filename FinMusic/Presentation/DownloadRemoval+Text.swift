import JellyfinMusicCore

/// The words of the confirmation for removing a selection on the Downloads screen (the
/// user's choice in Phase 29: the count and the space freed).
extension DownloadRemoval {
    /// "Remove 3 Downloads?", "Remove 5 Songs from Smart Cache?", "Remove 4 Items?".
    var confirmationTitle: String {
        switch kind {
        case .downloads, nil: count == 1 ? "Remove Download?" : "Remove \(count) Downloads?"
        case .cachedSongs: "Remove \(Self.songs(count)) from Smart Cache?"
        case .mixed: "Remove \(count) Items?"
        }
    }

    var confirmationButton: String {
        switch kind {
        case .downloads, nil: count == 1 ? "Remove Download" : "Remove \(count) Downloads"
        case .cachedSongs: "Remove \(Self.songs(count))"
        case .mixed: "Remove \(count) Items"
        }
    }

    /// What the removal means. The space is left out when it isn't known or nothing is freed
    /// (songs still downloading, or all of them kept by something not selected).
    func confirmationMessage(_ estimate: RemovalEstimate?) -> String {
        let freed = estimate.flatMap { $0.bytes > 0 ? $0.bytes.fileSizeText : nil }
        let downloads = "The songs stay in your library, but they'll need a connection to play. Songs also downloaded with an album or playlist you didn't select are kept."
        switch kind {
        case .downloads, nil:
            return Self.sentences(freed.map { "This frees about \($0) on this iPhone." }, downloads)
        case .cachedSongs:
            let again = count == 1 ? "It'll be cached again only if you play it again."
                : "They'll be cached again only if you play them again."
            return Self.sentences(freed.map { "This frees about \($0)." }, again)
        case .mixed:
            return Self.sentences(freed.map { "This frees about \($0) on this iPhone." }, downloads,
                                  "Smart Cache songs are cached again only if you play them again.")
        }
    }

    /// "Clear Smart Cache?": what clearing means for `songs` cached songs of `bytes` in all.
    static func clearSmartCacheMessage(songs: Int, bytes: Int64) -> String {
        let what = songs == 1 ? "the song" : "all \(songs) songs"
        return "This removes \(what) in Smart Cache and frees about \(bytes.fileSizeText). Songs are cached again only from what you play afterwards. Your downloads aren't affected."
    }

    private static func songs(_ count: Int) -> String {
        count == 1 ? "1 Song" : "\(count) Songs"
    }

    private static func sentences(_ parts: String?...) -> String {
        parts.compactMap { $0 }.joined(separator: " ")
    }
}
