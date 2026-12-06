import JellyfinMusicCore
import os
import UIKit

/// Builds the server accounts on the Keychain and the profile file. With
/// `-FinMusicInMemoryAccounts` (UI tests) nothing is read from or written to either.
enum AccountsFactory {
    static let inMemoryArgument = LaunchOptions.inMemoryAccountsArgument

    /// For the app tests; the app parses its options once (`LaunchOptions.current`).
    static func make(arguments: [String]) -> AccountsModel {
        make(options: LaunchOptions(arguments: arguments))
    }

    static func make(options: LaunchOptions) -> AccountsModel {
        let inMemory = options.inMemoryAccounts
        do {
            let accounts = try ServerAccounts(
                transport: URLSessionTransport(),
                secrets: inMemory ? InMemorySecretStore() : KeychainSecretStore(),
                profiles: inMemory ? InMemoryProfileStore() : try FileProfileStore.applicationSupport(),
                device: UIDevice.current.model,
                appVersion: AppInfo.version ?? "0",
                localNetwork: NetworkLocalNetworkProbe()
            )
            return AccountsModel(accounts: accounts)
        } catch {
            Logger.finMusic("accounts")
                .error("Couldn't open server storage: \(Redactor.describe(error), privacy: .public)")
            return .unavailable()
        }
    }
}
