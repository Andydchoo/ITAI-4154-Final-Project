import Foundation
import JellyfinMusicCore

/// The line under the Smart Cache songs on the Downloads tab: the rule and the limit, in two
/// lines at most (the user's choice in Phase 27). The numbers are the policy's own.
extension DownloadSettings {
    func smartCacheFooter(policy: SmartCachePolicy = SmartCachePolicy()) -> String {
        guard smartCacheEnabled else {
            return "Smart Cache is off in Settings. Cached songs stay until space is needed."
        }
        return "Keeps songs you listen to in full \(policy.minimumListens) times in \(Self.period(policy.window)) (once for favorites), up to \(smartCacheLimit.fileSizeText)."
    }

    /// "2 weeks" for whole weeks, days otherwise.
    static func period(_ window: TimeInterval) -> String {
        let days = Int(window / 86_400)
        let weeks = days / 7
        if days % 7 == 0, weeks > 0 { return weeks == 1 ? "1 week" : "\(weeks) weeks" }
        return days == 1 ? "1 day" : "\(days) days"
    }
}
