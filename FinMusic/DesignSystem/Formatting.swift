import Foundation
import os

extension Int64 {
    /// A byte count as the Files app shows it, e.g. "1.2 GB".
    var fileSizeText: String { ByteCountFormatter.string(fromByteCount: self, countStyle: .file) }
}

extension Logger {
    /// A logger in the app's subsystem.
    static func finMusic(_ category: String) -> Logger {
        Logger(subsystem: "com.AC.FinMusic", category: category)
    }
}
