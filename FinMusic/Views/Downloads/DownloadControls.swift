import JellyfinMusicCore
import SwiftUI

/// The download button of an album or playlist screen: download, progress, done (with
/// removal behind a confirmation), or retry after failures.
struct DownloadButton: View {
    @Environment(DownloadsModel.self) private var downloads
    let collection: DownloadCollection
    @State private var removal: DownloadCollection?

    var body: some View {
        let state = downloads.state(of: collection)
        Group {
            switch state {
            case .notDownloaded:
                Button("Download", systemImage: "arrow.down.circle") {
                    Task { await downloads.download(collection) }
                }
                .disabled(downloads.scope == nil)
            case .downloading(let done, let total):
                Menu {
                    Button("Remove Download", systemImage: "trash", role: .destructive) { removal = collection }
                } label: {
                    Label("Downloading \(done) of \(total)", systemImage: "arrow.down.circle.dotted")
                }
            case .downloaded:
                Menu {
                    Button("Remove Download", systemImage: "trash", role: .destructive) { removal = collection }
                } label: {
                    Label("Downloaded", systemImage: "arrow.down.circle.fill")
                }
            case .failed(let done, let total):
                Menu {
                    Button("Retry", systemImage: "arrow.clockwise") { Task { await downloads.retryFailed() } }
                    Button("Remove Download", systemImage: "trash", role: .destructive) { removal = collection }
                } label: {
                    Label("\(done) of \(total) Downloaded", systemImage: "exclamationmark.circle")
                }
            }
        }
        .accessibilityIdentifier("downloadButton")
        .removeDownloadDialog(for: $removal)
    }
}

/// "Remove Download?" for the collection set in `removal`, with what removal means.
private struct RemoveDownloadDialog: ViewModifier {
    @Environment(DownloadsModel.self) private var downloads
    @Binding var removal: DownloadCollection?

    func body(content: Content) -> some View {
        content.confirmationDialog("Remove Download?", isPresented: isShowing($removal), titleVisibility: .visible, presenting: removal) { collection in
            Button("Remove Download", role: .destructive) {
                Task { await downloads.remove(collection) }
            }
        } message: { _ in
            Text("The songs stay in your library, but they'll need a connection to play. Songs also downloaded with another album or playlist are kept.")
        }
    }
}

extension View {
    /// Asks before the download in `removal` is removed; the binding clears when the dialog closes.
    func removeDownloadDialog(for removal: Binding<DownloadCollection?>) -> some View {
        modifier(RemoveDownloadDialog(removal: removal))
    }
}

/// A small status glyph for rows.
struct DownloadStateIcon: View {
    let state: DownloadsModel.CollectionState

    var body: some View {
        switch state {
        case .notDownloaded:
            EmptyView()
        case .downloading:
            Image(systemName: "arrow.down.circle.dotted")
                .foregroundStyle(Palette.secondaryText)
                .accessibilityLabel("Downloading")
        case .downloaded:
            Image(systemName: "arrow.down.circle.fill")
                .foregroundStyle(Palette.secondaryText)
                .accessibilityLabel("Downloaded")
        case .failed:
            Image(systemName: "exclamationmark.circle")
                .foregroundStyle(.orange)
                .accessibilityLabel("Some downloads failed")
        }
    }
}

/// A song row's download mark: downloaded, waiting, a progress ring, or failed.
struct SongDownloadMark: View {
    @Environment(DownloadsModel.self) private var downloads: DownloadsModel?
    let trackID: String

    var body: some View {
        Group {
            if let transfer = downloads?.transfer(of: trackID) {
                switch transfer {
                case .waiting:
                    Image(systemName: "arrow.down.circle.dotted")
                        .foregroundStyle(Palette.secondaryText)
                        .symbolEffect(.pulse)
                        .accessibilityLabel("Waiting to download")
                case .downloading(let fraction):
                    DownloadRing(fraction: fraction)
                case .failed:
                    Image(systemName: "exclamationmark.circle")
                        .foregroundStyle(.orange)
                        .accessibilityLabel("Download failed")
                }
            } else if downloads?.isAvailableOffline(trackID) == true {
                Image(systemName: "arrow.down.circle.fill")
                    .foregroundStyle(Palette.secondaryText)
                    .accessibilityLabel("Available offline")
                    .accessibilityIdentifier("availableOffline")
            }
        }
        .font(.caption)
    }
}

/// Progress of one download as a small ring (spinning while the size isn't known yet).
struct DownloadRing: View {
    let fraction: Double?

    var body: some View {
        ZStack {
            Circle()
                .stroke(.quaternary, lineWidth: 2)
            if let fraction {
                Circle()
                    .trim(from: 0, to: max(0.04, min(fraction, 1)))
                    .stroke(.tint, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.linear(duration: 0.25), value: fraction)
            } else {
                ProgressView()
                    .controlSize(.mini)
            }
        }
        .frame(width: 13, height: 13)
        .accessibilityElement()
        .accessibilityLabel(fraction.map { "Downloading, \(Int(($0 * 100).rounded())) percent" } ?? "Downloading")
    }
}

/// Download items for a song's context menu.
struct SongDownloadMenuItems: View {
    @Environment(DownloadsModel.self) private var downloads: DownloadsModel?
    let track: Track

    var body: some View {
        let song = DownloadCollection(kind: .song, itemID: track.id)
        if let downloads, downloads.snapshot.collections.contains(song) {
            Button("Remove Download", systemImage: "trash", role: .destructive) {
                Task { await downloads.remove(song) }
            }
        } else if let downloads, !downloads.isPinned(track.id), downloads.scope != nil {
            Button("Download", systemImage: "arrow.down.circle") {
                Task { await downloads.download(song) }
            }
        }
    }
}
