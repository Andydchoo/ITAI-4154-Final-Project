import JellyfinMusicCore
import SwiftUI

extension SmartPlaylistKind {
    var systemImage: String {
        switch self {
        case .onRepeat: "repeat"
        case .mostPlayed: "chart.bar.fill"
        case .recentlyPlayed: "clock.arrow.circlepath"
        case .forgottenFavorites: "sparkles"
        case .favorites: "heart.fill"
        }
    }
}
