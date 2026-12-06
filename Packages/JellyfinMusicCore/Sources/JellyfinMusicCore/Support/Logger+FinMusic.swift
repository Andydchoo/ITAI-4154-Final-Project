import os

extension Logger {
    /// A logger in the app's subsystem (`AppLogReader.subsystem`, which Diagnostics reads back).
    static func finMusic(_ category: String) -> Logger {
        Logger(subsystem: AppLogReader.subsystem, category: category)
    }
}
