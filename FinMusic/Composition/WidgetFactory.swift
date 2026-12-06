import JellyfinMusicCore
import JellyfinMusicShared
import os
import WidgetKit

/// The Home and Lock Screen widgets read a snapshot the app writes to the App Group
/// container (`group.<bundle ID>`); without that entitlement nothing is written. The
/// widgets' play/pause button is `TogglePlaybackIntent`, which iOS runs in this process.
enum WidgetFactory {
    static func publisher(artwork: ArtworkStore) -> WidgetSnapshotPublisher? {
        guard let container = AppGroup.containerURL(), let store = WidgetSnapshotStore(container: container) else {
            Logger.finMusic("widget").notice("No App Group container: widgets get no data")
            return nil
        }
        return WidgetSnapshotPublisher(
            store: store,
            artworkData: { [artwork] track in await artwork.data(for: track, size: .tile) },
            reload: {
                for kind in WidgetKinds.all {
                    WidgetCenter.shared.reloadTimelines(ofKind: kind)
                }
            }
        )
    }

    /// The widgets' play/pause, next and previous buttons. iOS may launch the app in the
    /// background just for a button, with no scene and so no `AppSession` start:
    /// `PlaybackCoordinator.perform` restores the saved queue first. The snapshot is written
    /// before returning, since WidgetKit reloads the widget right after.
    static func connectPlaybackButtons(playback: PlaybackSystem, library: LibraryModel) {
        WidgetPlaybackHandler.perform = { [playback, library] command in
            // The same scope the session activates (the signed-in account, or the fixtures).
            await playback.coordinator.perform(command, scope: library.activationKey.scope)
            await playback.widgets?.flush()
        }
    }
}
