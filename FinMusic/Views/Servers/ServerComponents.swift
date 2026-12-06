import JellyfinMusicCore
import SwiftUI

struct ServerRoute: Hashable {
    let serverID: String
}

/// One server address with an encrypted/unencrypted indicator.
struct AliasLabel: View {
    let alias: ServerAlias

    var body: some View {
        Label {
            Text(alias.url.absoluteString)
                .lineLimit(1)
                .truncationMode(.middle)
        } icon: {
            Image(systemName: alias.isEncrypted ? "lock.fill" : "lock.open.fill")
                .foregroundStyle(alias.isEncrypted ? .green : .orange)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(alias.url.absoluteString), \(alias.isEncrypted ? "encrypted" : "unencrypted")")
    }
}

/// One of a server's addresses as a choice (the "Addresses" rows of a server with two or
/// more): tapping it makes it the address to connect through and tries it at once
/// (`AccountsModel.setPreferredAddress`); the banner says how it went. A chosen address is
/// checked like any other before anything is sent to it; when it doesn't answer, another
/// address of the server stands in (`ServerAccounts.resolveAlias`).
struct AddressChoiceRow: View {
    let alias: ServerAlias
    let isChosen: Bool
    /// The connection runs through this address now.
    let isInUse: Bool
    /// Its check is running.
    let isTrying: Bool
    let choose: () -> Void

    var body: some View {
        Button(action: choose) {
            HStack(spacing: Spacing.small) {
                AddressLines(title: alias.url.absoluteString, detail: alias.rowDetail(isInUse: isInUse))
                Spacer(minLength: Spacing.small)
                ChoiceMark(isChosen: isChosen, isTrying: isTrying)
            }
            .contentShape(Rectangle())
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(alias.route.title), \(alias.url.absoluteString), \(alias.isEncrypted ? "encrypted" : "unencrypted")")
        .accessibilityValue(isInUse ? "Connected" : "")
        .accessibilityHint("Connects through this address")
        .accessibilityAddTraits(isChosen ? [.isButton, .isSelected] : .isButton)
    }
}

/// A server's only address on its screen: nothing to choose, so no button and no tick.
struct AddressRow: View {
    let alias: ServerAlias
    let isInUse: Bool

    var body: some View {
        AddressLines(title: alias.url.absoluteString, detail: alias.rowDetail(isInUse: isInUse))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(alias.route.title), \(alias.url.absoluteString), \(alias.isEncrypted ? "encrypted" : "unencrypted")")
            .accessibilityValue(isInUse ? "Connected" : "")
    }
}

/// The two lines of a row under "Addresses". No lock icon (the user's choice in Phase 27):
/// whether an address is encrypted is said when it is added, and by VoiceOver here.
private struct AddressLines: View {
    let title: String
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            // The label colour, not the button's tint: a list of choices, as in iOS Settings.
            Text(title)
                .foregroundStyle(Color(uiColor: .label))
                .lineLimit(1)
                .truncationMode(.middle)
            Text(detail)
                .font(.footnote)
                .foregroundStyle(Palette.secondaryText)
        }
    }
}

/// The tick of the chosen row, or a spinner while that choice is being tried.
private struct ChoiceMark: View {
    let isChosen: Bool
    let isTrying: Bool

    var body: some View {
        if isTrying {
            ProgressView()
        } else if isChosen {
            Image(systemName: "checkmark")
                .fontWeight(.semibold)
                .foregroundStyle(.tint)
                .accessibilityHidden(true)
        }
    }
}

/// "Automatic", the first row under "Addresses" of a server with two or more: the choice of
/// no address, and the default (Phase 27, the user's request; before that it had a section of
/// its own, "Connect Via", under the addresses).
struct AutomaticChoiceRow: View {
    let isChosen: Bool
    let isTrying: Bool
    let choose: () -> Void

    var body: some View {
        Button(action: choose) {
            HStack(spacing: Spacing.small) {
                AddressLines(title: "Automatic", detail: AccountsModel.AddressChoice.automaticDetail)
                Spacer(minLength: Spacing.small)
                ChoiceMark(isChosen: isChosen, isTrying: isTrying)
            }
            .contentShape(Rectangle())
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Automatic")
        .accessibilityHint(AccountsModel.AddressChoice.automaticDetail)
        .accessibilityAddTraits(isChosen ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("connectViaAutomatic")
    }
}

enum SignInText {
    /// FinMusic signs in with a user name and password only (`POST /Users/AuthenticateByName`).
    static let methods = "Sign in with your Jellyfin user name and password. Quick Connect and single sign-on (SSO) aren't supported."
}

enum ServerAddressText {
    /// Under "Allow Unencrypted Connection" (the user's wording, Phase 27).
    static let insecureHTTPWarning = "Only allow HTTP if this is a network you trust. Your password and session are sent without encryption."
}

/// A connection error with its suggested next step.
struct ConnectionErrorRow: View {
    let error: ConnectionError

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xSmall) {
            Label(error.errorDescription ?? "Something went wrong.", systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
            if let suggestion = error.recoverySuggestion {
                Text(suggestion)
                    .font(.footnote)
                    .foregroundStyle(Palette.secondaryText)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("connectionError")
    }
}

/// The address field shared by "Add Server" and "Add Address", with the per-address
/// plain-HTTP opt-in when (and only when) the address allows one.
struct ServerAddressFields: View {
    @Binding var address: String
    @Binding var allowsInsecureHTTP: Bool
    var onSubmit: () -> Void

    private var parsedURL: URL? { try? ServerURL.parse(address) }

    var body: some View {
        TextField("Server Address", text: $address, prompt: Text("https://jellyfin.example.com"))
            .textContentType(.URL)
            .keyboardType(.URL)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .submitLabel(.continue)
            .onSubmit(onSubmit)
            .accessibilityIdentifier("serverAddressField")

        if let url = parsedURL, url.scheme == "http" {
            if TransportPolicy.canOptIntoInsecureHTTP(url) {
                Toggle("Allow Unencrypted Connection", isOn: $allowsInsecureHTTP)
                    .accessibilityIdentifier("allowInsecureToggle")
                Label(ServerAddressText.insecureHTTPWarning, systemImage: "exclamationmark.shield")
                .font(.footnote)
                .foregroundStyle(.orange)
            } else {
                Label(
                    "Unencrypted HTTP only works with local network addresses. Use HTTPS for this address.",
                    systemImage: "lock.trianglebadge.exclamationmark"
                )
                .font(.footnote)
                .foregroundStyle(Palette.secondaryText)
            }
        }
    }
}

/// The user-name and password fields of the sign-in forms.
struct CredentialFields: View {
    @Binding var username: String
    @Binding var password: String
    var onSubmit: () -> Void

    var body: some View {
        TextField("User Name", text: $username)
            .textContentType(.username)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .accessibilityIdentifier("usernameField")
        SecureField("Password", text: $password)
            .textContentType(.password)
            .submitLabel(.go)
            .onSubmit(onSubmit)
            .accessibilityIdentifier("passwordField")
    }
}

/// The sheet shared by Add Server, Sign In and Add Address: a themed form, Cancel, one
/// confirm button that spins while the work runs, the connection error as the last section,
/// and no dismissal by swipe while working.
struct ServerFormSheet<Content: View>: View {
    let title: String
    let confirmTitle: String
    var confirmIdentifier: String?
    let canConfirm: Bool
    let isWorking: Bool
    let error: ConnectionError?
    let confirm: () async -> Void
    @ViewBuilder let content: () -> Content
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    content()
                    if let error {
                        Section { ConnectionErrorRow(error: error) }
                    }
                }
                .themedRows()
            }
            .themedBackground()
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .disabled(isWorking)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    let button = Button { Task { await confirm() } } label: {
                        WorkingButtonLabel(title: confirmTitle, isWorking: isWorking)
                    }
                    .disabled(!canConfirm)
                    if let confirmIdentifier {
                        button.accessibilityIdentifier(confirmIdentifier)
                    } else {
                        button
                    }
                }
            }
        }
        .interactiveDismissDisabled(isWorking)
    }
}

/// One piece of form work at a time: the previous error is cleared, the spinner shows while
/// it runs, and a failure is kept as a `ConnectionError`.
@MainActor
func performFormWork(isWorking: Binding<Bool>, error: Binding<ConnectionError?>, _ work: () async throws -> Void) async {
    guard !isWorking.wrappedValue else { return }
    isWorking.wrappedValue = true
    defer { isWorking.wrappedValue = false }
    error.wrappedValue = nil
    do {
        try await work()
    } catch let failure {
        error.wrappedValue = ConnectionError(failure)
    }
}

/// Confirm-button content that turns into a spinner while work is in progress.
struct WorkingButtonLabel: View {
    let title: String
    let isWorking: Bool

    var body: some View {
        if isWorking {
            ProgressView()
        } else {
            Text(title)
        }
    }
}
