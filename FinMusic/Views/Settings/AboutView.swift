import JellyfinMusicCore
import SwiftUI

/// Settings › About: the app's name, version and build, and the privacy policy, Terms of Use
/// and support rows that this build has addresses for. Jellyfin is named only as
/// what FinMusic works with; no Jellyfin logo.
struct AboutView: View {
    private let links = AboutLinksFactory.make(options: .current)

    var body: some View {
        List {
            Group {
                Section {
                    VStack(spacing: Spacing.xSmall) {
                        Text("FinMusic")
                            .font(.title2.bold())
                        Text("A music player for your Jellyfin server")
                            .foregroundStyle(Palette.secondaryText)
                    }
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, Spacing.small)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("aboutTitle")
                }
                Section {
                    LabeledContent("Version", value: AppInfo.version ?? "?")
                        .accessibilityIdentifier("aboutVersion")
                    LabeledContent("Build", value: AppInfo.build ?? "?")
                        .accessibilityIdentifier("aboutBuild")
                }
                if !links.rows.isEmpty {
                    Section {
                        ForEach(links.rows) { row in
                            Link(destination: row.url) {
                                Label(row.kind.title, systemImage: row.kind.systemImage)
                            }
                            .accessibilityHint(row.kind == .email ? "Opens Mail" : "Opens in your browser")
                            .accessibilityIdentifier("aboutLink-\(row.kind.rawValue)")
                        }
                    }
                }
            }
            .themedRows()
        }
        .themedBackground()
        .navigationTitle("About")
        .navigationBarTitleDisplayMode(.inline)
    }
}

#Preview {
    NavigationStack { AboutView() }
}
