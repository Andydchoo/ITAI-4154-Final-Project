import Foundation
import JellyfinMusicCore

/// The look-and-feel preferences. UI tests with the sample library may start from the
/// defaults (`-FinMusicResetPreferences`) or from given values (`-FinMusicPreferencesJSON`).
enum PreferencesFactory {
    static let resetArgument = LaunchOptions.resetPreferencesArgument
    static let jsonArgument = LaunchOptions.preferencesJSONArgument

    static func make(options: LaunchOptions) -> PreferencesModel {
        if options.usesSampleLibrary {
            if options.resetsPreferences {
                UserDefaults.standard.removeObject(forKey: PreferencesModel.defaultsKey)
                // Autoplay of similar songs is its own value (on until switched off).
                UserDefaults.standard.removeObject(forKey: PreferencesModel.autoplayKey)
            }
            if let json = options.preferencesJSON {
                UserDefaults.standard.set(json, forKey: PreferencesModel.defaultsKey)
            }
        }
        return PreferencesModel()
    }
}
