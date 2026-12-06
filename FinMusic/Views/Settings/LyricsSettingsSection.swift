import JellyfinMusicCore
import SwiftUI

/// The opt-in LRCLIB lookup, with what it sends and to whom.
struct LyricsSettingsSection: View {
    @Environment(PreferencesModel.self) private var preferences
    @Environment(LyricsModel.self) private var lyrics

    var body: some View {
        @Bindable var preferences = preferences
        Section {
            Toggle("Highlight Words as They're Sung", isOn: $preferences.preferences.lyricsWordHighlight)
                .accessibilityIdentifier("wordHighlightToggle")
            if lyrics.hasProvider {
                Toggle("Find Missing Lyrics on LRCLIB", isOn: $preferences.preferences.lyricsProviderEnabled)
                    .accessibilityIdentifier("lrclibToggle")
            } else {
                LabeledContent("Find Missing Lyrics on LRCLIB", value: "Not Available")
                    .accessibilityIdentifier("lrclibUnavailable")
            }
        } header: {
            Text("Lyrics")
        } footer: {
            if lyrics.hasProvider {
                Text(SettingsText.lyricsProviderFooter)
            }
        }
    }
}
