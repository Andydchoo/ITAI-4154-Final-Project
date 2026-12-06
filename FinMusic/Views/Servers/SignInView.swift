import JellyfinMusicCore
import SwiftUI

/// Signs in again to a configured server, through a verified address.
struct SignInView: View {
    let profile: ServerProfile

    @Environment(AccountsModel.self) private var accounts
    @Environment(\.dismiss) private var dismiss
    @State private var username: String
    @State private var password = ""
    @State private var error: ConnectionError?
    @State private var isWorking = false

    init(profile: ServerProfile) {
        self.profile = profile
        _username = State(initialValue: profile.user?.name ?? "")
    }

    var body: some View {
        ServerFormSheet(title: profile.name, confirmTitle: "Sign In", canConfirm: !username.isEmpty,
                        isWorking: isWorking, error: error, confirm: signIn) {
            Section {
                CredentialFields(username: $username, password: $password) { Task { await signIn() } }
            } footer: {
                Text("\(SignInText.methods) Signing in as a different user replaces the account for \(profile.name).")
            }
        }
    }

    private func signIn() async {
        guard !username.isEmpty else { return }
        await performFormWork(isWorking: $isWorking, error: $error) {
            try await accounts.signIn(serverID: profile.id, username: username, password: password)
            password = ""
            dismiss()
        }
    }
}

/// Adds another address (LAN, Tailscale, HTTPS…) of the same server.
struct AddAliasView: View {
    let serverID: String

    @Environment(AccountsModel.self) private var accounts
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""
    @State private var allowsInsecureHTTP = false
    @State private var error: ConnectionError?
    @State private var isWorking = false

    var body: some View {
        ServerFormSheet(title: "Add Address", confirmTitle: "Add",
                        canConfirm: !address.trimmingCharacters(in: .whitespaces).isEmpty,
                        isWorking: isWorking, error: error, confirm: add) {
            Section {
                ServerAddressFields(address: $address, allowsInsecureHTTP: $allowsInsecureHTTP) {
                    Task { await add() }
                }
            } footer: {
                Text("FinMusic checks that the address belongs to this server before using it.")
            }
        }
    }

    private func add() async {
        await performFormWork(isWorking: $isWorking, error: $error) {
            try await accounts.addAlias(address: address, allowsInsecureHTTP: allowsInsecureHTTP, to: serverID)
            dismiss()
        }
    }
}
