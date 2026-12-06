import Foundation

/// Where downloaded audio and its artwork live.
///
/// - Base: `<Application Support>/JellyfinMusic`, resolved at runtime and never stored. The
///   database keeps only paths relative to it, so a container path change (app update,
///   restore, reinstall) doesn't break anything.
/// - `Pinned/` (manual downloads) and `SmartCache/` (automatic cache). Never `Caches/`, which
///   iOS may purge and defeat offline playback; Smart Cache enforces its own budget instead.
/// - Files: `<partition>/<server>/<user>/<item>.<ext>`. Every component comes from a
///   normalized ID (hex) or its SHA-256, and the extension from a fixed list that matches the
///   bytes received, so server-provided strings never shape a path. The user folder keeps
///   two accounts of one server apart.
/// - Both roots and `Staging/` are excluded from backup at creation and at every launch. Files
///   use `completeUntilFirstUserAuthentication`, so a locked phone can still play them.
public struct DownloadLocation: Sendable {
    public let baseDirectory: URL

    public init(baseDirectory: URL) {
        self.baseDirectory = baseDirectory
    }

    /// `<Application Support>/JellyfinMusic`.
    public static func applicationSupport() throws -> DownloadLocation {
        DownloadLocation(baseDirectory: try AppDirectories.applicationSupport())
    }

    public static let stagingName = "Staging"

    public func root(_ partition: DownloadPartition) -> URL {
        baseDirectory.appending(path: partition.directoryName, directoryHint: .isDirectory)
    }

    /// Unfinished transfers; same volume as the roots, so committing is an atomic rename.
    public var stagingDirectory: URL {
        baseDirectory.appending(path: Self.stagingName, directoryHint: .isDirectory)
    }

    /// Creates the roots if needed and (re)applies backup exclusion and file protection.
    /// Called at every launch: iOS may drop the exclusion flag when a folder is restored.
    public func prepareRoots() throws {
        for directory in [root(.pinned), root(.cache), stagingDirectory] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try AppDirectories.excludeFromBackup(directory)
            try Self.protect(directory)
        }
    }

    // MARK: - Paths

    /// `<partition>/<server>/<user>/<item>.<ext>`, or nil if the item ID isn't a valid
    /// Jellyfin ID or the extension isn't one we write.
    public static func relativePath(
        partition: DownloadPartition, scope: LibraryScope, itemID: String, fileExtension: String
    ) -> String? {
        guard JellyfinID.isValid(itemID), AudioFileExtension.allowed.contains(fileExtension) else { return nil }
        return "\(scopePrefix(partition, scope))/\(JellyfinID.pathComponent(JellyfinID.normalize(itemID))).\(fileExtension)"
    }

    /// Artwork stored with pinned downloads: `Pinned/<server>/<user>/Artwork/<item>.jpg`.
    public static func artworkPath(scope: LibraryScope, itemID: String) -> String? {
        guard JellyfinID.isValid(itemID) else { return nil }
        return "\(scopePrefix(.pinned, scope))/Artwork/\(JellyfinID.pathComponent(JellyfinID.normalize(itemID))).jpg"
    }

    /// The folder of one account in a partition, relative to the base.
    public static func scopePrefix(_ partition: DownloadPartition, _ scope: LibraryScope) -> String {
        "\(partition.directoryName)/\(JellyfinID.pathComponent(scope.serverID))/\(JellyfinID.pathComponent(scope.userID))"
    }

    /// Resolves a stored relative path. Nil for anything that could leave the base
    /// (`AppDirectories.resolve`) or whose first component isn't a partition root.
    public func resolve(_ relativePath: String) -> URL? {
        let components = relativePath.split(separator: "/", omittingEmptySubsequences: false)
        guard components.count >= 2, DownloadPartition.allCases.contains(where: { $0.directoryName == components[0] }) else {
            return nil
        }
        return AppDirectories.resolve(relativePath, in: baseDirectory)
    }

    /// The partition a stored relative path belongs to.
    public static func partition(of relativePath: String) -> DownloadPartition? {
        let first = relativePath.split(separator: "/").first.map(String.init)
        return DownloadPartition.allCases.first { $0.directoryName == first }
    }

    // MARK: - Files

    static func protect(_ url: URL) throws {
        #if os(iOS)
        try FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
            ofItemAtPath: url.path(percentEncoded: false)
        )
        #endif
    }

    /// Relative paths of the regular files below one account's folder of a partition.
    func files(in partition: DownloadPartition, scope: LibraryScope) -> [String] {
        let prefix = Self.scopePrefix(partition, scope)
        let directory = baseDirectory.appending(path: prefix, directoryHint: .isDirectory)
        guard let enumerator = FileManager.default.enumerator(
            at: directory, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]
        ) else { return [] }
        var result: [String] = []
        let basePath = baseDirectory.standardizedFileURL.path(percentEncoded: false)
        for case let url as URL in enumerator {
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { continue }
            let path = url.standardizedFileURL.path(percentEncoded: false)
            guard path.hasPrefix(basePath) else { continue }
            var relative = String(path.dropFirst(basePath.count))
            while relative.hasPrefix("/") { relative.removeFirst() }
            result.append(relative)
        }
        return result
    }

    static func size(of url: URL) -> Int64 {
        (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
    }

    /// Free space for important data on the volume of `url` (can take a while: call it off
    /// the main thread).
    static func availableCapacity(at url: URL) -> Int64? {
        var probe = url
        while !FileManager.default.fileExists(atPath: probe.path(percentEncoded: false)), probe.pathComponents.count > 1 {
            probe = probe.deletingLastPathComponent()
        }
        return (try? probe.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?
            .volumeAvailableCapacityForImportantUsage
    }

    /// Deletes every account's downloads of one server, in both partitions (server removed).
    public func deleteData(serverID: String) throws {
        let component = JellyfinID.pathComponent(JellyfinID.normalize(serverID))
        for partition in DownloadPartition.allCases {
            let directory = root(partition).appending(path: component, directoryHint: .isDirectory)
            if FileManager.default.fileExists(atPath: directory.path(percentEncoded: false)) {
                try FileManager.default.removeItem(at: directory)
            }
        }
    }
}

/// File extensions downloads are written with, chosen from the bytes received.
enum AudioFileExtension {
    static let allowed: Set<String> = ["flac", "mp3", "m4a", "wav", "aiff", "caf", "aac"]

    /// The extension for a sniffed file, nil for anything that isn't a format we keep.
    static func forSignature(_ signature: AudioFileSignature) -> String? {
        switch signature {
        case .mp4: "m4a"
        case .flac: "flac"
        case .mp3: "mp3"
        case .wav: "wav"
        case .aiff: "aiff"
        case .caf: "caf"
        case .adts: "aac"
        case .ogg, .hlsPlaylist, .text, .unknown: nil
        }
    }
}
