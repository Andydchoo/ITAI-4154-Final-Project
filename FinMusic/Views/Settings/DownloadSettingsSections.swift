import JellyfinMusicCore
import SwiftUI

/// Downloads, Smart Cache and audio quality (one set of settings for this iPhone).
struct DownloadSettingsSections: View {
    @Environment(DownloadsModel.self) private var downloads

    var body: some View {
        @Bindable var downloads = downloads
        Section {
            Toggle("Smart Cache", isOn: $downloads.settings.smartCacheEnabled)
                .accessibilityIdentifier("smartCacheToggle")
            Picker("Smart Cache Size", selection: $downloads.settings.smartCacheLimit) {
                ForEach(DownloadSettings.smartCacheLimits, id: \.self) { limit in
                    Text(limit.fileSizeText).tag(limit)
                }
            }
            .disabled(!downloads.settings.smartCacheEnabled)
            Toggle("Smart Cache on Wi-Fi Only", isOn: $downloads.settings.smartCacheWiFiOnly)
                .disabled(!downloads.settings.smartCacheEnabled)
            Toggle("Download over Cellular", isOn: $downloads.settings.downloadsUseCellular)
        } header: {
            Text("Downloads")
        } footer: {
            Text("Smart Cache keeps songs you play often for offline listening.")
        }
        Section {
            QualityPicker(title: "Wi-Fi Streaming", selection: $downloads.settings.wifiStreamingQuality)
            QualityPicker(title: "Cellular Streaming", selection: $downloads.settings.cellularStreamingQuality)
            QualityPicker(title: "Downloads", selection: $downloads.settings.downloadQuality)
            QualityPicker(title: "Smart Cache", selection: $downloads.settings.smartCacheQuality)
        } header: {
            Text("Audio Quality")
        } footer: {
            Text("Original plays files unchanged when supported.")
        }
    }
}

struct QualityPicker: View {
    let title: String
    @Binding var selection: AudioQuality

    var body: some View {
        Picker(title, selection: $selection) {
            ForEach(AudioQuality.allCases) { quality in
                Text(quality.title).tag(quality)
            }
        }
    }
}
