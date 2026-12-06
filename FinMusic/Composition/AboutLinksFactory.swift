import Foundation
import JellyfinMusicCore

/// The About rows come from the build settings through the Info.plist. UI tests with the
/// sample library may pass their own values (`-FinMusicAboutLinksJSON '<{"FinMusicTermsURL":
/// "…"}>'`) to check the rows that a configured build shows.
enum AboutLinksFactory {
    static let jsonArgument = LaunchOptions.aboutLinksJSONArgument

    static func make(options: LaunchOptions) -> AboutLinks {
        if options.usesSampleLibrary, let json = options.aboutLinksJSON,
           let values = try? JSONDecoder().decode([String: String].self, from: json) {
            return AboutLinks(info: values)
        }
        return AboutLinks(info: Bundle.main.infoDictionary ?? [:])
    }
}
