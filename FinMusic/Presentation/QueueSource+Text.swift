import JellyfinMusicCore
import SwiftUI

extension QueueSource {
    /// The small line above the name, shown in capitals.
    var heading: String {
        switch kind {
        case .album: "Playing from Album"
        case .playlist: "Playing from Playlist"
        case .songs: "Playing from Library"
        case .search: "Playing from Search"
        case .downloads: "Playing from Downloads"
        }
    }

    var title: String {
        switch kind {
        case .album: name ?? "Unknown Album"
        case .playlist: name ?? "Playlist"
        case .songs: "Songs"
        case .search: name.map { "“\($0)”" } ?? "Search"
        case .downloads: name ?? "Downloads"
        }
    }
}
