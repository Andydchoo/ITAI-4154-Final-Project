import JellyfinMusicCore
import SwiftUI

extension SearchMatchReason {
    /// The line under a result, e.g. "Composer: …".
    var label: String {
        switch self {
        case .album(let name): "Album: \(name)"
        case .albumArtist(let name): "Album artist: \(name)"
        case .composer(let name): "Composer: \(name)"
        case .genre(let name): "Genre: \(name)"
        }
    }
}
