import Foundation

/// The app's version and build from the bundle (nil in a bundle without them).
enum AppInfo {
    static let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
    static let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String
}
