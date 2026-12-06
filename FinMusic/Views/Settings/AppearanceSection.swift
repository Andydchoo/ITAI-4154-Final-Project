import JellyfinMusicCore
import SwiftUI

/// Appearance, accent color, album artwork size, Now Playing colors and Reduce Motion.
struct AppearanceSection: View {
    @Environment(PreferencesModel.self) private var preferences

    var body: some View {
        @Bindable var preferences = preferences
        Section {
            Picker("Appearance", selection: $preferences.preferences.appearance) {
                ForEach(AppPreferences.Appearance.allCases) { Text($0.title).tag($0) }
            }
            .accessibilityIdentifier("appearancePicker")
            AccentPicker(selection: $preferences.preferences.accent)
            Picker("Album Grid Size", selection: $preferences.preferences.artworkSize) {
                ForEach(AppPreferences.ArtworkSize.allCases) { Text($0.title).tag($0) }
            }
            Toggle("Now Playing Uses Cover Colors", isOn: $preferences.preferences.artworkBackground)
                .accessibilityIdentifier("artworkBackgroundToggle")
            Toggle("Reduce Motion", isOn: $preferences.preferences.reduceMotion)
                .accessibilityIdentifier("reduceMotionToggle")
        } header: {
            Text("Appearance")
        } footer: {
            Text(SettingsText.appearanceFooter)
        }
    }
}

/// Color swatches in a wrapping row; each is a 44 pt button with its name for VoiceOver.
struct AccentPicker: View {
    @Binding var selection: AppPreferences.Accent

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.small) {
            Text("Accent Color")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: HitTarget.minimum), spacing: Spacing.xSmall)], spacing: Spacing.xSmall) {
                ForEach(AppPreferences.Accent.allCases) { accent in
                    Button {
                        selection = accent
                    } label: {
                        Circle()
                            .fill(accent.swatch)
                            .frame(width: 30, height: 30)
                            .overlay {
                                if selection == accent {
                                    Image(systemName: "checkmark")
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(.white)
                                }
                            }
                            .padding(3)
                            .overlay(Circle().strokeBorder(selection == accent ? accent.swatch : .clear, lineWidth: 2))
                            .frame(width: HitTarget.minimum, height: HitTarget.minimum)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(accent.title)
                    .accessibilityAddTraits(selection == accent ? .isSelected : [])
                    .accessibilityValue(selection == accent ? "Selected" : "")
                    .accessibilityIdentifier("accent-\(accent.rawValue)")
                }
            }
        }
        .padding(.vertical, Spacing.xSmall)
    }
}
