import SwiftUI
import WidgetKit

/// FinMusic's widgets. They show the snapshot the app writes to the App Group container
/// (`WidgetSnapshotStore`) and nothing else: no token, no network, no library database.
@main
struct FinMusicWidgetBundle: WidgetBundle {
    var body: some Widget {
        NowPlayingWidget()
        LockScreenWidget()
    }
}
