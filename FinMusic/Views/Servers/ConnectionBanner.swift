import JellyfinMusicCore
import SwiftUI

/// Shown for a moment when there is something to say about the address in use: after a
/// launch, after a network change (e.g. "Connected via Tailscale" after leaving home Wi-Fi),
/// and after the user chose an address.
struct ConnectionBanner: View {
    let change: AccountsModel.AddressChange

    var body: some View {
        Group {
            if change.isFallback {
                // A warning, and connected all the same: the green dot says the second. A grid,
                // so both lines start at the same place although the icons differ in width.
                Grid(alignment: .leading, horizontalSpacing: Spacing.small, verticalSpacing: 2) {
                    GridRow {
                        Image(systemName: "exclamationmark.triangle.fill").gridColumnAlignment(.center)
                        Text(AccountsModel.AddressChoice.notReachable)
                    }
                    GridRow {
                        ConnectedDot()
                        Text(change.standInLine)
                    }
                }
            } else {
                Label(change.bannerText, systemImage: change.alias.route.systemImage)
            }
        }
        .font(.footnote.weight(.semibold))
        .multilineTextAlignment(.leading)
        .padding(.horizontal, Spacing.medium)
        .padding(.vertical, Spacing.small)
        // Two lines when the chosen address gave way: a capsule would cut their corners.
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: change.isFallback ? 16 : 100, style: .continuous))
        .shadow(color: .black.opacity(0.15), radius: 6, y: 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(change.announcement)
        .accessibilityIdentifier("connectionBanner")
    }
}

/// The green dot before "connected" in the two warnings about a chosen address that doesn't
/// answer (the banner and Settings): there is a connection, through another address.
struct ConnectedDot: View {
    var body: some View {
        Image(systemName: "circle.fill")
            .imageScale(.small)
            .foregroundStyle(.green)
            .accessibilityHidden(true)
    }
}

/// Shows `AccountsModel.addressChange` at the top of a screen for a few seconds. A sheet
/// covers the screen under it, so each screen that can be in front carries its own: the main
/// screen, Settings and a server's screen (Phase 27; before, only the main screen had it and
/// the banner was hidden while Settings was open).
private struct ConnectionBannerOverlay: ViewModifier {
    @Environment(AccountsModel.self) private var accounts
    @Environment(\.reducesMotion) private var environmentReducesMotion
    /// Set where the screen is outside the app's own `reducesMotion` environment value.
    let reducesMotion: Bool?
    @State private var shown: AccountsModel.AddressChange?

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .top) {
                if let shown {
                    ConnectionBanner(change: shown)
                        .padding(.top, Spacing.xSmall)
                        .transition((reducesMotion ?? environmentReducesMotion) ? .opacity : .move(edge: .top).combined(with: .opacity))
                }
            }
            .onChange(of: accounts.addressChange) { _, change in
                guard let change else { return }
                withAnimation { shown = change }
            }
            .task(id: shown?.id) {
                guard let shown else { return }
                // The two lines about a chosen address that gave way take longer to read.
                try? await Task.sleep(for: .seconds(shown.isFallback ? 5 : 3))
                guard !Task.isCancelled else { return }
                withAnimation { self.shown = nil }
            }
    }
}

extension View {
    /// The "Connected via …" banner at the top of this screen (`ConnectionBannerOverlay`).
    func connectionBanner(reducesMotion: Bool? = nil) -> some View {
        modifier(ConnectionBannerOverlay(reducesMotion: reducesMotion))
    }
}

#Preview {
    VStack(spacing: Spacing.medium) {
        ConnectionBanner(change: .init(alias: ServerAlias(url: URL(string: "http://100.101.102.103:8096")!)))
        ConnectionBanner(change: .init(alias: ServerAlias(url: URL(string: "http://192.168.1.20:8096")!), isFallback: true))
        ConnectionBanner(change: .init(alias: ServerAlias(url: URL(string: "https://music.example.com")!)))
    }
}
