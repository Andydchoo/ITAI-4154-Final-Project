import Foundation
import OSLog

/// FinMusic's own `os.Logger` lines from this run of the app, read with `OSLogStore` for the
/// current process (iOS keeps no other process's or earlier run's entries readable to the
/// app). The lines are returned as logged; callers scrub them (`Redactor.scrub`) before they
/// are shown or exported.
public enum AppLogReader {
    public static let subsystem = "com.AC.FinMusic"
    public static let defaultLimit = 500

    /// The newest `limit` lines, oldest first: `<UTC time> [<category>] <level> <message>`.
    public static func recentLines(limit: Int = defaultLimit) throws -> [String] {
        let store = try OSLogStore(scope: .currentProcessIdentifier)
        let entries = try store.getEntries(matching: NSPredicate(format: "subsystem == %@", subsystem))
        var lines: [String] = []
        for case let entry as OSLogEntryLog in entries {
            lines.append(format(entry))
            if lines.count > limit * 2 {
                lines.removeFirst(lines.count - limit)
            }
        }
        return Array(lines.suffix(limit))
    }

    static func format(_ entry: OSLogEntryLog) -> String {
        let time = entry.date.formatted(.iso8601.year().month().day().time(includingFractionalSeconds: true))
        return "\(time) [\(entry.category)] \(level(entry.level)) \(entry.composedMessage)"
    }

    private static func level(_ level: OSLogEntryLog.Level) -> String {
        switch level {
        case .debug: "debug"
        case .info: "info"
        case .notice: "notice"
        case .error: "error"
        case .fault: "fault"
        default: "-"
        }
    }
}
