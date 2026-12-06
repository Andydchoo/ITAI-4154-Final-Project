import JellyfinMusicCore
import SwiftUI

/// Sheets presented from Settings. They are owned by `SettingsView`: a `.sheet` attached to
/// a `Section` is applied to each of its rows, and those competing presenters dismissed the
/// Settings sheet instead of showing the new one.
enum SettingsSheet: Identifiable {
    case addServer
    case signIn(ServerProfile)

    var id: String {
        switch self {
        case .addServer: "addServer"
        case .signIn(let profile): "signIn-\(profile.id)"
        }
    }
}

/// The active server's connection status in Settings.
struct ServerStatusSection: View {
    @Environment(AccountsModel.self) private var accounts
    @Binding var sheet: SettingsSheet?

    var body: some View {
        Section("Server") {
            switch accounts.status {
            case .unavailable:
                Label("Secure storage couldn't be opened, so servers can't be used. Restart FinMusic.",
                      systemImage: "lock.trianglebadge.exclamationmark")
            case .noServer:
                LabeledContent("Status", value: "Not connected")
                    .accessibilityIdentifier("serverStatus")
                Button("Add Server…") { sheet = .addServer }
                    .accessibilityIdentifier("addServerButton")
            case .connecting(let profile):
                HStack(spacing: Spacing.small) {
                    ProgressView()
                    Text("Connecting to \(profile.name)…")
                }
            case .connected(let connection, let songCount):
                LabeledContent("Status") {
                    RowValue(text: "Connected", systemImage: "checkmark.circle.fill", color: .green)
                }
                .accessibilityIdentifier("serverStatus")
                LabeledContent("Server", value: "\(connection.serverName) (\(connection.serverVersion))")
                LabeledContent("Signed In As", value: connection.user.name)
                LabeledContent("Address") { AliasLabel(alias: connection.alias) }
                LabeledContent("Connected Via") {
                    RowValue(text: accounts.addressChoice.routeTitle(for: connection.alias), systemImage: connection.alias.route.systemImage)
                }
                .accessibilityIdentifier("serverRoute")
                if case .fallback = accounts.addressChoice {
                    VStack(alignment: .leading, spacing: Spacing.xSmall) {
                        Label(AccountsModel.AddressChoice.notReachable, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Label { Text(AccountsModel.AddressChoice.connectedAutomatically(inUse: connection.alias)) } icon: { ConnectedDot() }
                            .foregroundStyle(Palette.secondaryText)
                    }
                    .font(.footnote)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(AccountsModel.AddressChoice.fallbackNote(inUse: connection.alias))
                    .accessibilityIdentifier("serverRouteFallback")
                }
                LabeledContent("Songs", value: songCount.map { $0.formatted() } ?? "…")
            case .signedOut(let profile):
                LabeledContent("Status", value: "Signed out of \(profile.name)")
                    .accessibilityIdentifier("serverStatus")
                Button("Sign In…") { sheet = .signIn(profile) }
            case .expired(let profile):
                Label("Your session on \(profile.name) has expired.", systemImage: "person.crop.circle.badge.exclamationmark")
                    .accessibilityIdentifier("serverStatus")
                Button("Sign In Again…") { sheet = .signIn(profile) }
            case .failed(_, let error):
                ConnectionErrorRow(error: error)
                Button("Try Again") {
                    Task { await accounts.connectActive() }
                }
            }
        }
    }
}

/// A row's value as an icon and text: in `color`, or the icon in the accent color and the
/// text in the label color. Not a `Label`: as the value of a `LabeledContent` row, a `Label`
/// made the row several times too tall on iOS 27 and pulled the row's separator in to its
/// text (seen in `ConnectViaRenderTests`; the iPhone's iOS 18.5 wasn't checked).
private struct RowValue: View {
    let text: String
    let systemImage: String
    var color: Color?

    var body: some View {
        HStack(spacing: Spacing.xSmall) {
            Image(systemName: systemImage)
                .foregroundStyle(color.map(AnyShapeStyle.init) ?? AnyShapeStyle(.tint))
                .accessibilityHidden(true)
            Text(text)
                .foregroundStyle(color ?? Color(uiColor: .label))
        }
    }
}

/// All configured servers; the active one has a checkmark.
struct ServerListSection: View {
    @Environment(AccountsModel.self) private var accounts
    @Binding var sheet: SettingsSheet?

    var body: some View {
        if !accounts.registry.profiles.isEmpty {
            Section("Servers") {
                ForEach(accounts.registry.profiles) { profile in
                    NavigationLink(value: ServerRoute(serverID: profile.id)) {
                        HStack {
                            VStack(alignment: .leading) {
                                Text(profile.name)
                                Text(profile.user?.name ?? "Signed out")
                                    .font(.footnote)
                                    .foregroundStyle(Palette.secondaryText)
                            }
                            Spacer()
                            if profile.id == accounts.registry.activeServerID {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(.tint)
                                    .accessibilityLabel("Active")
                            }
                        }
                    }
                }
                Button("Add Server…") { sheet = .addServer }
            }
        }
    }
}
