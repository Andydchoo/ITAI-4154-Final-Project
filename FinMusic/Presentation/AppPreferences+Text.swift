import JellyfinMusicCore
import SwiftUI
import UIKit

extension AppPreferences.Appearance {
    var title: String {
        switch self {
        case .system: "Automatic"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    var interfaceStyle: UIUserInterfaceStyle {
        switch self {
        case .system: .unspecified
        case .light: .light
        case .dark: .dark
        }
    }
}

extension AppPreferences.Accent {
    /// Nil for the app's own accent color (the asset catalog's AccentColor).
    var color: Color? {
        switch self {
        case .standard: nil
        case .red: .red
        case .orange: .orange
        case .yellow: .yellow
        case .green: .green
        case .mint: .mint
        case .teal: .teal
        case .blue: .blue
        case .indigo: .indigo
        case .purple: .purple
        case .pink: .pink
        }
    }

    var swatch: Color { color ?? .accentColor }

    var title: String {
        switch self {
        case .standard: "FinMusic Purple"
        default: rawValue.capitalized
        }
    }
}

extension AppPreferences.ArtworkSize {
    var title: String { rawValue.capitalized }
}
