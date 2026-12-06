import JellyfinMusicCore
import SwiftUI

/// One server: its addresses, switching to it, signing out and removing it.
struct ServerDetailView: View {
    let serverID: String

    @Environment(AccountsModel.self) private var accounts
    @Environment(\.dismiss) private var dismiss
    @State private var isAddingAlias = false
    @State private var isSigningIn = false
    @State private var pendingAction: Action?
    /// The address whose deletion waits for the user's confirmation.
    @State private var addressToDelete: ServerAlias?
    @State private var unreachableAction: Action?
    @State private var error: ConnectionError?
    @State private var isWorking = false
    /// The choice of an address being tried, while its check runs.
    @State private var trying: AddressPick?

    enum Action: Identifiable {
        case signOut, remove
        var id: Self { self }
    }

    private enum AddressPick: Equatable {
        case automatic
        case address(UUID)
    }

    private var profile: ServerProfile? { accounts.registry.profile(serverID) }

    var body: some View {
        if let profile {
            content(profile)
        } else {
            ContentUnavailableView("Server Removed", systemImage: "server.rack")
        }
    }

    private func content(_ profile: ServerProfile) -> some View {
        // The address in use, when this server is the connected one.
        let inUse = accounts.connection?.serverID == serverID ? accounts.connection?.alias : nil
        return List {
            Group {
                Section {
                    LabeledContent("Version", value: profile.version)
                    LabeledContent("Account", value: profile.user?.name ?? "Signed out")
                }
                Section {
                    // With two or more addresses the rows are a choice: Automatic first, the
                    // default, then each address.
                    if profile.aliases.count > 1 {
                        AutomaticChoiceRow(isChosen: profile.preferredAlias == nil, isTrying: trying == .automatic) { choose(nil) }
                    }
                    ForEach(Array(profile.aliases.enumerated()), id: \.element.id) { index, alias in
                        if profile.aliases.count > 1 {
                            AddressChoiceRow(alias: alias, isChosen: profile.preferredAlias?.id == alias.id,
                                             isInUse: inUse?.id == alias.id,
                                             isTrying: trying == .address(alias.id)) { choose(alias.id) }
                                .accessibilityIdentifier("connectViaAddress\(index)")
                                // Not a destructive-role button and no full swipe: the row stays
                                // until the deletion is confirmed.
                                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                    Button("Delete", systemImage: "trash") { addressToDelete = alias }
                                        .tint(.red)
                                }
                                // A long press offers the same (the user's request).
                                .contextMenu {
                                    Button("Delete", systemImage: "trash", role: .destructive) { addressToDelete = alias }
                                }
                        } else {
                            AddressRow(alias: alias, isInUse: inUse?.id == alias.id)
                        }
                    }
                    Button("Add Address…") { isAddingAlias = true }
                } header: {
                    Text("Addresses")
                } footer: {
                    Text(AccountsModel.AddressChoice.footer(for: profile, inUse: inUse))
                        .accessibilityIdentifier("connectViaFooter")
                }
                if let error {
                    Section { ConnectionErrorRow(error: error) }
                }
                Section {
                    if profile.id != accounts.registry.activeServerID {
                        Button("Use This Server") {
                            Task { await accounts.switchTo(serverID: serverID) }
                        }
                    }
                    if profile.user == nil {
                        Button("Sign In…") { isSigningIn = true }
                    } else {
                        Button("Sign Out", role: .destructive) { pendingAction = .signOut }
                    }
                    Button("Remove Server", role: .destructive) { pendingAction = .remove }
                } footer: {
                    Text("Sign Out keeps this server's library, downloads and listening history on this iPhone. Remove Server deletes them.")
                }
            }
            .themedRows()
        }
        .confirmationDialog("Delete This Address?", isPresented: isShowing($addressToDelete), titleVisibility: .visible,
                            presenting: addressToDelete) { alias in
            Button("Delete Address", role: .destructive) {
                Task { try? await accounts.removeAlias(alias.id, from: serverID) }
            }
        } message: { alias in
            Text(profile.deleteAddressMessage(for: alias))
        }
        .themedBackground()
        .connectionBanner()
        .navigationTitle(profile.name)
        .disabled(isWorking)
        .sheet(isPresented: $isAddingAlias) { AddAliasView(serverID: serverID) }
        .sheet(isPresented: $isSigningIn) { SignInView(profile: profile) }
        .confirmationDialog(
            pendingAction == .remove ? "Remove \(profile.name)?" : "Sign out of \(profile.name)?",
            isPresented: isShowing($pendingAction),
            titleVisibility: .visible,
            presenting: pendingAction
        ) { action in
            Button(action == .remove ? "Remove Server" : "Sign Out", role: .destructive) {
                Task { await perform(action, evenIfUnreachable: false) }
            }
        } message: { action in
            // Sign Out keeps the local data (by design); Remove Server deletes it.
            Text(action == .remove
                 ? "FinMusic signs out, forgets this server and deletes everything it saved for it on this iPhone: the library, downloads, listening history, playback queue, artwork and lyrics. Other servers aren't affected."
                 : "FinMusic ends this session on the server and deletes the sign-in from this iPhone. The library, downloads and listening history of this server stay on this iPhone, so signing in again is quick. To delete them too, use Remove Server.")
        }
        .alert(
            "Couldn't Reach \(profile.name)",
            isPresented: isShowing($unreachableAction),
            presenting: unreachableAction
        ) { action in
            Button(action == .remove ? "Remove Anyway" : "Sign Out on This iPhone", role: .destructive) {
                Task { await perform(action, evenIfUnreachable: true) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("The session can't be ended on the server right now. It stays valid there until you delete this device in Jellyfin's dashboard.")
        }
    }

    /// Saves the choice of an address (nil: Automatic) and tries it at once. The banner says
    /// how it went; a row shows a spinner meanwhile.
    private func choose(_ aliasID: UUID?) {
        guard trying == nil else { return }
        trying = aliasID.map(AddressPick.address) ?? .automatic
        error = nil
        Task {
            defer { trying = nil }
            do {
                try await accounts.setPreferredAddress(aliasID, for: serverID)
            } catch {
                self.error = ConnectionError(error)
            }
        }
    }

    private func perform(_ action: Action, evenIfUnreachable: Bool) async {
        isWorking = true
        defer { isWorking = false }
        error = nil
        do {
            switch action {
            case .signOut:
                try await accounts.signOut(serverID: serverID, evenIfUnreachable: evenIfUnreachable)
            case .remove:
                try await accounts.remove(serverID: serverID, evenIfUnreachable: evenIfUnreachable)
                dismiss()
            }
        } catch {
            let error = ConnectionError(error)
            if !evenIfUnreachable, error != .storageFailure, error != .cancelled {
                unreachableAction = action
            } else {
                self.error = error
            }
        }
    }
}
