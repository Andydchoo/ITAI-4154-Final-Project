import JellyfinMusicCore
import SwiftUI

extension AboutLinks.Kind {
    var title: String {
        switch self {
        case .privacyPolicy: "Privacy Policy"
        case .terms: "Terms of Use"
        case .support: "Support"
        case .email: "Email Support"
        }
    }

    var systemImage: String {
        switch self {
        case .privacyPolicy: "hand.raised"
        case .terms: "doc.text"
        case .support: "questionmark.circle"
        case .email: "envelope"
        }
    }
}
