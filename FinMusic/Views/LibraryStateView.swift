import JellyfinMusicCore
import SwiftUI

/// Shows the no-server, loading, failure and empty states for library-backed screens, and
/// the content once the saved library has at least one item.
struct LibraryStateView<Content: View>: View {
    @Environment(LibraryModel.self) private var library
    @Environment(AccountsModel.self) private var accounts
    @Environment(\.isShowingSettings) private var isShowingSettings
    @ViewBuilder let content: () -> Content

    var body: some View {
        Group {
            switch library.presentation {
            case .noLibrary:
                ContentUnavailableView {
                    if let profile = accounts.activeProfile {
                        Label("Signed Out", systemImage: "person.crop.circle.badge.xmark")
                            .accessibilityIdentifier("noLibraryTitle")
                        Text("Sign in to \(profile.name) in Settings to see your music.")
                    } else {
                        Label("No Server", systemImage: "server.rack")
                            .accessibilityIdentifier("noLibraryTitle")
                        Text("Add your Jellyfin server in Settings to see your music.")
                    }
                } actions: {
                    Button("Open Settings") { isShowingSettings.wrappedValue = true }
                        .buttonStyle(.borderedProminent)
                        .accessibilityIdentifier("openSettingsButton")
                }
            case .loading:
                ProgressView(library.syncStatus == .syncing ? "Loading Your Library…" : "Loading Library…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .failed(let error):
                ContentUnavailableView {
                    Label("Couldn't Load Library", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(error.localizedDescription)
                } actions: {
                    Button("Try Again") {
                        Task { await library.refresh() }
                    }
                    .buttonStyle(.borderedProminent)
                }
            case .unavailable:
                ContentUnavailableView(
                    "Library Unavailable",
                    systemImage: "externaldrive.badge.exclamationmark",
                    description: Text("The library saved on this iPhone couldn't be opened.")
                )
            case .empty:
                ContentUnavailableView {
                    Label("No Music", systemImage: "music.note.list")
                } description: {
                    Text("This library has no music yet.")
                } actions: {
                    Button("Check Again") {
                        Task { await library.refresh() }
                    }
                }
            case .content:
                content()
            }
        }
        // Behind every state, so the Home, Library and Search roots have the soft light background.
        .themedBackground()
    }
}

/// Labels the sample library so nobody mistakes it for a connected server's music.
struct SampleLibraryNotice: View {
    @Environment(LibraryModel.self) private var library

    var body: some View {
        if library.scope == .sample {
            Label("Sample library. No server is connected.", systemImage: "info.circle")
                .font(.footnote)
                .foregroundStyle(Palette.secondaryText)
                .accessibilityIdentifier("sampleLibraryNotice")
        }
    }
}

/// One line about the last sync: updating, failed (while showing saved music), or when.
struct LibrarySyncStatus: View {
    @Environment(LibraryModel.self) private var library

    var body: some View {
        Group {
            switch library.syncStatus {
            case .syncing:
                Label {
                    Text("Updating library…")
                } icon: {
                    ProgressView().controlSize(.small)
                }
            case .failed(let error):
                Label {
                    Text("Couldn't update the library. \(error.localizedDescription) Showing music saved on this iPhone.")
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
            case .idle, .succeeded:
                if let lastSync = library.lastSync {
                    Label("Updated \(lastSync.formatted(.relative(presentation: .named)))", systemImage: "checkmark.circle")
                }
            }
        }
        .font(.footnote)
        .foregroundStyle(Palette.secondaryText)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("librarySyncStatus")
    }
}
