import JellyfinMusicCore
import SwiftUI

/// Volume normalization (like Sound Check), from the server's loudness analysis, and the switch
/// for autoplay of similar songs. The autoplay switch is the same preference as Up Next's
/// (`PreferencesModel.autoplayEnabled`); the app passes it to the player.
struct PlaybackSection: View {
    @Environment(PlaybackCoordinator.self) private var player
    @Environment(PreferencesModel.self) private var preferences

    var body: some View {
        @Bindable var preferences = preferences
        Section {
            Toggle("Volume Normalization", isOn: $preferences.normalizationEnabled)
                .accessibilityIdentifier("normalizationToggle")
                .onChange(of: preferences.normalizationEnabled, initial: true) { _, enabled in
                    player.normalizationEnabled = enabled
                }
        } header: {
            Text("Playback")
        } footer: {
            Text(SettingsText.playbackFooter)
        }
        Section {
            Toggle("Autoplay Similar Songs", isOn: $preferences.autoplayEnabled)
                .accessibilityIdentifier("autoplayToggle")
        } footer: {
            Text(SettingsText.autoplayFooter)
        }
    }
}
