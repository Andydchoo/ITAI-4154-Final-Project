import Foundation

/// The app's directories, resolved at runtime and never stored (container paths change
/// across updates and restores). Under Application Support: the library, downloads, the
/// saved queue, profiles and crash reports, kept out of backups because they are
/// device-specific or come back from the server. Under Caches: disposable artwork and lyrics.
enum AppDirectories {
    /// `<Application Support>/JellyfinMusic`.
    static func applicationSupport() throws -> URL {
        try base(.applicationSupportDirectory)
    }

    /// `<Caches>/JellyfinMusic`.
    static func caches() throws -> URL {
        try base(.cachesDirectory)
    }

    private static func base(_ directory: FileManager.SearchPathDirectory) throws -> URL {
        try FileManager.default.url(for: directory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appending(path: "JellyfinMusic", directoryHint: .isDirectory)
    }

    /// Marks a directory as not backed up. iOS may drop the flag when a folder is restored,
    /// so callers set it again at every launch.
    static func excludeFromBackup(_ directory: URL) throws {
        var url = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try url.setResourceValues(values)
    }

    /// Writes atomically with `completeUntilFirstUserAuthentication`, so a locked phone can
    /// still write (the queue saves in the background) and read (the library opens before
    /// the first unlock after a restart).
    static func writeProtected(_ data: Data, to url: URL) throws {
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    /// Resolves a stored relative path against `base`; nil for anything that could leave it:
    /// an absolute path, a backslash, NUL, or an empty, `.` or `..` component.
    static func resolve(_ relativePath: String, in base: URL) -> URL? {
        guard !relativePath.isEmpty, !relativePath.hasPrefix("/"), !relativePath.contains("\\"), !relativePath.contains("\0") else {
            return nil
        }
        let components = relativePath.split(separator: "/", omittingEmptySubsequences: false)
        guard !components.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }) else { return nil }
        return base.appending(path: relativePath)
    }
}
