import JellyfinMusicCore
import SwiftUI
import UIKit

/// Minimal design tokens, kept small on purpose.
enum Spacing {
    static let xSmall: CGFloat = 4
    static let small: CGFloat = 8
    static let medium: CGFloat = 12
    static let large: CGFloat = 20
}

enum CornerRadius {
    static let artworkSmall: CGFloat = 6
    static let artworkLarge: CGFloat = 10
    /// The mini-player's corners, concentric with its cover's (6 pt, inset 4 pt).
    static let miniPlayer: CGFloat = artworkSmall + Spacing.xSmall
    /// The Now Playing sheet's top corners: rounder than the default sheet, closer to the
    /// iPhone's screen corners, as Apple Music's player card is.
    static let nowPlayingSheet: CGFloat = 40
}

/// The smallest comfortable tap target (Apple's 44 pt).
enum HitTarget {
    static let minimum: CGFloat = 44
}

enum ArtworkSize {
    /// A cover in a list row. No taller than a row's two lines of text at the standard text
    /// size, so a row with a cover is as tall as a row without one (the user's request,
    /// Phase 29 round 1: it was 48, and rows with covers were taller). Rows without a cover
    /// are at least this tall too (`TrackRow`), so the two also match at small text sizes.
    static let row: CGFloat = 40
    /// Search's Top Hit row.
    static let topHit: CGFloat = 72
    static let header: CGFloat = 240
}

/// Placeholder artwork while an image loads, or for items without one. The color is derived
/// from the item ID with a stable hash, so it doesn't change between launches.
struct ArtworkPlaceholder: View {
    let id: String
    var systemImage = "music.note"
    var cornerRadius = CornerRadius.artworkSmall

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(Self.gradient(for: id))
            .overlay {
                Image(systemName: systemImage)
                    .font(.title2)
                    .foregroundStyle(.white.opacity(0.85))
            }
            .aspectRatio(1, contentMode: .fit)
            .accessibilityHidden(true)
    }

    static let palette: [Color] = [.indigo, .purple, .pink, .orange, .teal, .blue, .mint, .red]

    static func paletteIndex(for id: String) -> Int {
        id.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0x7FFF_FFFF } % palette.count
    }

    private static func gradient(for id: String) -> LinearGradient {
        let base = palette[paletteIndex(for: id)]
        return LinearGradient(colors: [base, base.opacity(0.6)], startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

/// Screen colors. Light mode uses soft grays instead of pure white (white screens felt like a
/// flash in a dark room); dark mode keeps the system's colors.
enum Palette {
    /// Behind lists, grids and scroll views.
    static let background = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor.systemGroupedBackground.resolvedColor(with: traits)
            : UIColor(red: 0.898, green: 0.898, blue: 0.918, alpha: 1)
    })
    /// Grouped list rows (the cards on `background`).
    static let card = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor.secondarySystemGroupedBackground.resolvedColor(with: traits)
            : UIColor(red: 0.941, green: 0.941, blue: 0.953, alpha: 1)
    })
    /// Secondary text (artists, notes, times): use it instead of `.secondary`. In light mode
    /// iOS's gray (about 3.1:1 on `background`) failed the accessibility audit; this
    /// one has 5.5:1 on `background`, 6.1:1 on `card` (WCAG AA is 4.5:1). Dark mode, and Now
    /// Playing on cover colors (always dark), keep the system's color.
    static let secondaryText = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor.secondaryLabel.resolvedColor(with: traits)
            : UIColor(red: 0.35, green: 0.35, blue: 0.37, alpha: 1)
    })
}

extension View {
    /// A screen's background: `Palette.background` behind its (transparent) scroll content.
    func themedBackground() -> some View {
        scrollContentBackground(.hidden)
            .background(Palette.background, ignoresSafeAreaEdges: .all)
    }

    /// Grouped rows on `Palette.card`. Apply to each section (or the row `ForEach`) of a list.
    func themedRows() -> some View {
        listRowBackground(Palette.card)
    }
}

// MARK: - Preferences

extension EnvironmentValues {
    /// Reduce Motion: the system setting, or FinMusic's own (Settings › Appearance).
    @Entry var reducesMotion = false
}

/// Applies the appearance and accent to every window of the app, so sheets, menus and alerts
/// (each their own presentation) follow them too.
@MainActor
enum AppearanceApplier {
    static func apply(_ preferences: AppPreferences) {
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        for window in windows {
            window.overrideUserInterfaceStyle = preferences.appearance.interfaceStyle
            window.tintColor = preferences.accent.color.map(UIColor.init)
        }
    }
}

// MARK: - Dynamic Type

/// One line normally; at accessibility text sizes up to three, so names wrap instead of
/// shrinking to a few letters.
private struct AdaptiveLineLimit: ViewModifier {
    @Environment(\.dynamicTypeSize) private var size

    func body(content: Content) -> some View {
        content.lineLimit(size.isAccessibilitySize ? 3 : 1)
    }
}

extension View {
    func adaptiveLineLimit() -> some View {
        modifier(AdaptiveLineLimit())
    }
}
