import Foundation

/// The App Group the app and its widget extension share. Its identifier is derived from the
/// app's bundle ID (`group.<app bundle ID>`), so no extra build setting or Info.plist key is
/// needed: an extension's bundle ID is the app's plus one more component.
public enum AppGroup {
    /// `group.com.example.App` for the app `com.example.App` and for its extension
    /// `com.example.App.Widget`. Nil for an extension ID with no parent.
    public static func identifier(bundleID: String, isExtension: Bool) -> String? {
        var components = bundleID.split(separator: ".", omittingEmptySubsequences: false)
        if isExtension {
            guard components.count > 1 else { return nil }
            components.removeLast()
        }
        guard !components.isEmpty, components.allSatisfy({ !$0.isEmpty }) else { return nil }
        return "group." + components.joined(separator: ".")
    }

    /// The group of the running app or extension.
    public static func current(_ bundle: Bundle = .main) -> String? {
        guard let bundleID = bundle.bundleIdentifier else { return nil }
        return identifier(bundleID: bundleID, isExtension: bundle.bundleURL.pathExtension == "appex")
    }

    /// The shared container, or nil when the target doesn't have the App Group entitlement.
    public static func containerURL(_ bundle: Bundle = .main) -> URL? {
        guard let identifier = current(bundle) else { return nil }
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: identifier)
    }
}
