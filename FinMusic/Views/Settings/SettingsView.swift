import JellyfinMusicCore
import SwiftUI

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var sheet: SettingsSheet?

    private var version: String { "\(AppInfo.version ?? "?") (\(AppInfo.build ?? "?"))" }

    var body: some View {
        NavigationStack {
            List {
                Group {
                    ServerStatusSection(sheet: $sheet)
                    ServerListSection(sheet: $sheet)
                    LibrarySection()
                    AppearanceSection()
                    PlaybackSection()
                    LyricsSettingsSection()
                    DownloadSettingsSections()
                    ArtworkCacheSection()
                    PrivacySection()
                    Section("About") {
                        LabeledContent("Version", value: version)
                        NavigationLink("About FinMusic") { AboutView() }
                            .accessibilityIdentifier("aboutLink")
                    }
                }
                .themedRows()
            }
            .themedBackground()
            .connectionBanner()
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: ServerRoute.self) { route in
                ServerDetailView(serverID: route.serverID)
            }
            .sheet(item: $sheet) { sheet in
                switch sheet {
                case .addServer: AddServerView()
                case .signIn(let profile): SignInView(profile: profile)
                }
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

#Preview {
    SettingsView()
        .environment(LibraryModel.preview())
        .environment(AccountsModel.preview())
        .environment(DownloadsModel.preview())
        .environment(PreferencesModel())
        .environment(LyricsModel.preview())
}
