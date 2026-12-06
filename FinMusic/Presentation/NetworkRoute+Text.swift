import JellyfinMusicCore
import SwiftUI

extension NetworkRoute {
    /// "Connected via …" wording for the banner and Settings.
    var name: String {
        switch self {
        case .localNetwork: "your local network"
        case .tailscale: "Tailscale"
        case .internet: "the internet"
        }
    }

    /// The same without "your", for the banner's line about an address that stands in
    /// ("Automatically connected via local network.").
    var shortName: String {
        switch self {
        case .localNetwork: "local network"
        case .tailscale: "Tailscale"
        case .internet: "the internet"
        }
    }

    /// Title for Settings.
    var title: String {
        switch self {
        case .localNetwork: "Local network"
        case .tailscale: "Tailscale"
        case .internet: "Internet"
        }
    }

    var systemImage: String {
        switch self {
        case .localNetwork: "house.fill"
        case .tailscale: "lock.shield.fill"
        case .internet: "globe"
        }
    }
}
