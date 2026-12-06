import JellyfinMusicCore
import SwiftUI

/// What is saved on this iPhone and when it was last updated.
struct LibrarySection: View {
    @Environment(LibraryModel.self) private var library

    var body: some View {
        if library.state == .ready {
            Section {
                LabeledContent("Songs", value: library.counts.songs, format: .number)
                    .accessibilityIdentifier("librarySongCount")
                LabeledContent("Albums", value: library.counts.albums, format: .number)
                LabeledContent("Last Updated") {
                    if let lastSync = library.lastSync {
                        Text(lastSync, format: .dateTime.day().month().hour().minute())
                    } else {
                        Text("Never")
                    }
                }
                if case .failed(let error) = library.syncStatus {
                    Text(error.localizedDescription)
                        .font(.footnote)
                        .foregroundStyle(.orange)
                }
                Button {
                    Task { await library.refresh() }
                } label: {
                    if library.syncStatus == .syncing {
                        LabeledContent("Updating Library…") { ProgressView() }
                    } else {
                        Text("Update Library Now")
                    }
                }
                .disabled(library.syncStatus == .syncing)
            } header: {
                Text("Library on This iPhone")
            } footer: {
                Text(SettingsText.libraryFooter)
            }
        }
    }
}
