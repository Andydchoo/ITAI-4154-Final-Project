import JellyfinMusicCore
import SwiftUI

extension PlaylistConflict {
    var message: String {
        switch self {
        case .changedOnServer: "The playlist changed on another device, so a change made here no longer fits."
        case .sharedEntryIDs: "A song is in the playlist more than once, and an earlier version of FinMusic couldn't change one copy. Try Again."
        case .notPermitted: "This playlist belongs to someone else, so it can't be changed."
        case .playlistGone: "This playlist no longer exists on the server."
        case .renamedElsewhere: "The playlist was renamed on another device."
        case .notApplied: "The server didn't apply the change."
        case .interrupted: "FinMusic couldn't finish rearranging the copies of a song, because the playlist changed on another device or the server didn't take a copy back. Some copies of that song may be missing on the server: check the list below."
        }
    }
}

extension PlaylistActionError {
    var message: String {
        switch self {
        case .offline: "This needs a connection to your server."
        case .notPermitted: "This playlist belongs to someone else."
        case .failed(let reason): reason
        }
    }
}
