import JellyfinMusicCore
import SwiftUI

/// The disposable artwork cache: its budget, what it uses, and a way to empty it.
struct ArtworkCacheSection: View {
    @Environment(DownloadsModel.self) private var downloads
    @Environment(\.artworkStore) private var artwork
    @State private var usage: Int64?

    var body: some View {
        @Bindable var downloads = downloads
        Section {
            Picker("Artwork Cache Size", selection: $downloads.settings.artworkCacheLimit) {
                ForEach(DownloadSettings.artworkCacheLimits, id: \.self) { limit in
                    Text(limit.fileSizeText).tag(limit)
                }
            }
            .accessibilityIdentifier("artworkCachePicker")
            LabeledContent("Used") {
                Text(usage?.fileSizeText ?? "…")
            }
            Button("Clear Artwork Cache", role: .destructive) {
                Task {
                    await artwork?.removeAll()
                    usage = await artwork?.cache.usage()
                }
            }
        } header: {
            Text("Artwork")
        } footer: {
            Text("Covers are saved for faster browsing.")
        }
        .task(id: downloads.settings.artworkCacheLimit) {
            try? await Task.sleep(for: .milliseconds(100))
            usage = await artwork?.cache.usage()
        }
    }
}
