import JellyfinMusicCore
import SwiftUI

/// Two steps: check the address (no credentials sent), then sign in.
struct AddServerView: View {
    @Environment(AccountsModel.self) private var accounts
    @Environment(\.dismiss) private var dismiss

    @State private var address = ""
    @State private var allowsInsecureHTTP = false
    @State private var server: DiscoveredServer?
    @State private var username = ""
    @State private var password = ""
    @State private var error: ConnectionError?
    @State private var isWorking = false

    var body: some View {
        ServerFormSheet(
            title: server?.info.name ?? "Add Server",
            confirmTitle: server == nil ? "Continue" : "Sign In",
            confirmIdentifier: server == nil ? "continueButton" : "signInButton",
            canConfirm: server == nil ? !address.trimmingCharacters(in: .whitespaces).isEmpty : !username.isEmpty,
            isWorking: isWorking,
            error: error,
            confirm: { if server == nil { await discover() } else { await signIn() } }
        ) {
            if let server {
                serverSummary(server)
                Section {
                    CredentialFields(username: $username, password: $password) { Task { await signIn() } }
                } header: {
                    Text("Account")
                } footer: {
                    Text(SignInText.methods)
                }
            } else {
                Section {
                    ServerAddressFields(address: $address, allowsInsecureHTTP: $allowsInsecureHTTP) {
                        Task { await discover() }
                    }
                } footer: {
                    Text("The address you open Jellyfin with in a browser, including the port, e.g. https://jellyfin.example.com or http://192.168.1.20:8096.")
                }
            }
        }
    }

    @ViewBuilder
    private func serverSummary(_ server: DiscoveredServer) -> some View {
        Section {
            LabeledContent("Server", value: server.info.name)
            LabeledContent("Version", value: server.info.version)
            LabeledContent("Address") { AliasLabel(alias: server.alias) }
            Button("Use a Different Address") {
                self.server = nil
                error = nil
            }
        } footer: {
            VStack(alignment: .leading, spacing: Spacing.small) {
                if server.info.isNewerThanTested {
                    Text("FinMusic has been tested with Jellyfin \(ServerVersion.latestTested.description). Most things should work with this version.")
                        .accessibilityIdentifier("untestedVersionNote")
                }
                if server.existingProfileID != nil {
                    Text("This server is already added. Signing in replaces its account.")
                }
            }
        }
    }

    private func discover() async {
        await performFormWork(isWorking: $isWorking, error: $error) {
            server = try await accounts.discover(address: address, allowsInsecureHTTP: allowsInsecureHTTP)
        }
    }

    private func signIn() async {
        guard let server, !username.isEmpty else { return }
        await performFormWork(isWorking: $isWorking, error: $error) {
            try await accounts.signIn(to: server, username: username, password: password)
            password = ""
            dismiss()
        }
    }
}
