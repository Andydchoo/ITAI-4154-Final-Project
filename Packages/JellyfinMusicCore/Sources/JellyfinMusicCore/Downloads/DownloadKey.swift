import Foundation

/// Stable transfer key of a job: `<partition>-<server>-<user>-<item>`, hex or hashed parts only.
enum DownloadKey {
    static func make(_ partition: DownloadPartition, _ scope: LibraryScope, trackID: String) -> String {
        [partition.rawValue, JellyfinID.pathComponent(scope.serverID), JellyfinID.pathComponent(scope.userID),
         JellyfinID.pathComponent(JellyfinID.normalize(trackID))].joined(separator: "-")
    }

    /// The start of every key of one account's partition.
    static func prefix(_ partition: DownloadPartition, _ scope: LibraryScope) -> String {
        "\(partition.rawValue)-\(JellyfinID.pathComponent(scope.serverID))-\(JellyfinID.pathComponent(scope.userID))-"
    }

    static func artworkPrefix(_ scope: LibraryScope) -> String {
        "art-\(JellyfinID.pathComponent(scope.serverID))-\(JellyfinID.pathComponent(scope.userID))-"
    }
}
