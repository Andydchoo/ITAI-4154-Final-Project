import JellyfinMusicShared
import WidgetKit

/// One moment of a widget: what it shows and where the thumbnail is.
nonisolated struct SnapshotEntry: TimelineEntry {
    let date: Date
    let content: WidgetContent
    let artwork: URL?

    /// The gallery's preview and the first render before any data was read.
    static let sample = SnapshotEntry(
        date: .now,
        content: .track(WidgetContent.Track(
            title: "Song Title", artist: "Artist", album: "Album", artwork: nil,
            playback: .paused(elapsed: 0, duration: nil), playingFrom: nil, favorites: nil
        )),
        artwork: nil
    )
}

/// Reads the snapshot file (a few KB) and the thumbnail path; WidgetKit may call this off
/// the main thread, so it's nonisolated and touches nothing but the App Group folder. The
/// timeline holds the entry for now and, for a song, the moment it turns stale; then it
/// waits for the app's next reload (`.never`): nothing is polled.
nonisolated struct SnapshotProvider: TimelineProvider {
    func placeholder(in context: Context) -> SnapshotEntry {
        .sample
    }

    func getSnapshot(in context: Context, completion: @escaping @Sendable (SnapshotEntry) -> Void) {
        let entries = Self.entries(now: .now)
        if context.isPreview, let first = entries.first, !first.content.isTrack {
            completion(.sample)
        } else {
            completion(entries.first ?? .sample)
        }
    }

    func getTimeline(in context: Context, completion: @escaping @Sendable (Timeline<SnapshotEntry>) -> Void) {
        completion(Timeline(entries: Self.entries(now: .now), policy: .never))
    }

    static func entries(now: Date) -> [SnapshotEntry] {
        let store = WidgetSnapshotStore(container: AppGroup.containerURL())
        let result = store?.read() ?? .missing
        return WidgetTimeline.entries(result, now: now).map { entry in
            var artwork: URL?
            if case .track(let track) = entry.content, let url = store?.artworkURL(track.artwork),
               FileManager.default.fileExists(atPath: url.path) {
                artwork = url
            }
            return SnapshotEntry(date: entry.date, content: entry.content, artwork: artwork)
        }
    }
}
