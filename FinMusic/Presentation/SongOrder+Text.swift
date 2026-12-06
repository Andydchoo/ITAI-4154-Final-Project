import JellyfinMusicCore
import SwiftUI

extension SongOrder.Field {
    var label: String {
        switch self {
        case .title: "Title"
        case .artist: "Artist"
        case .album: "Album"
        case .length: "Length"
        case .dateAdded: "Date Added"
        }
    }
}
