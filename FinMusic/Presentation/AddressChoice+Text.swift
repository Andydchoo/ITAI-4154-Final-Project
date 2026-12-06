import Foundation
import JellyfinMusicCore

/// Words for the user's choice of an address (Settings, the server's screen, the banner).
extension AccountsModel.AddressChoice {
    /// "Connected Via" in Settings: the kind of address in use, marked when the user chose it.
    func routeTitle(for alias: ServerAlias) -> String {
        self == .chosen ? "\(alias.route.title) · chosen" : alias.route.title
    }

    /// The first line of both warnings while another address stands in for the chosen one.
    static let notReachable = "Chosen address not reachable."

    /// The second line under "Connected Via" in Settings, after the green dot.
    static func connectedAutomatically(inUse alias: ServerAlias) -> String {
        "Connected automatically via \(alias.route.name)."
    }

    /// Both lines under "Connected Via" in Settings, as VoiceOver reads them.
    static func fallbackNote(inUse alias: ServerAlias) -> String {
        "\(notReachable) \(connectedAutomatically(inUse: alias))"
    }

    /// Under the "Addresses" rows of a server. `inUse` is the address in use when that
    /// server is the connected one.
    static func footer(for profile: ServerProfile, inUse: ServerAlias?) -> String {
        let identity = "Before your password or session is sent anywhere, the address must identify itself as this server."
        guard profile.aliases.count > 1 else { return identity }
        var text = "Tap an address to always connect through it."
        if let chosen = profile.preferredAlias, let inUse, inUse.id != chosen.id {
            text += " The chosen address isn't reachable right now. FinMusic is connected via \(inUse.route.name) until it answers again."
        }
        return "\(text) \(identity)"
    }

    /// The line under "Automatic", the first row of a server's addresses.
    static let automaticDetail = "Uses the best address that answers"
}

extension ServerAlias {
    /// The line under an address on a server's screen: its kind, and "Connected" for the one in use.
    func rowDetail(isInUse: Bool) -> String {
        isInUse ? "\(route.title) · Connected" : route.title
    }
}

extension ServerProfile {
    /// The message of "Delete This Address?".
    func deleteAddressMessage(for alias: ServerAlias) -> String {
        let text = "FinMusic will no longer connect to \(name) through \(alias.url.absoluteString). You can add it again later."
        return preferredAlias?.id == alias.id ? "\(text) It is your chosen address, so FinMusic goes back to Automatic." : text
    }
}

extension AccountsModel.AddressChange {
    /// The banner's lines after the connection moved to another address.
    var bannerText: String {
        isFallback ? "\(AccountsModel.AddressChoice.notReachable)\n\(standInLine)" : "Connected via \(alias.route.name)"
    }

    /// The banner's second line when another address stands in, after the green dot.
    var standInLine: String {
        "Automatically connected via \(alias.route.shortName)."
    }

    /// The same for VoiceOver's announcement.
    var announcement: String {
        bannerText.replacingOccurrences(of: "\n", with: " ")
    }
}
