import Foundation
import Synchronization

/// A small record of playback events on the device, for problems that can't be reproduced on
/// demand (P08-B1: a streamed song that restarted from 0:00 while the time ran on). Lines hold
/// only times, numbers and enum values: stream opens (direct/transcode, start, quality),
/// loads, seeks, failures and their recovery, player states, network changes, and the own
/// engine's and its fetchers' lines. Never a title, URL, host, token or server/user ID.
///
/// Two files of at most `maxBytes` in a fixed folder (`<Caches>/JellyfinMusic`):
/// `PlaybackLog.txt` and the previous `PlaybackLog.1.txt`. On an iPhone:
/// `xcrun devicectl device copy from --domain-type appDataContainer --domain-identifier
/// <bundle ID> --source Library/Caches/JellyfinMusic/PlaybackLog.txt --destination <file>`.
///
/// `record` can be called from any thread and returns at once: it stamps the line and hands
/// it to a serial queue, which does the file work. Lines are written in the order they were
/// recorded. A reader calls `flush()` first.
public struct PlaybackEventLog: Sendable {
    public static let fileName = "PlaybackLog.txt"
    public static let previousFileName = "PlaybackLog.1.txt"
    public static let maxBytes = 100_000

    public let directory: URL
    private let now: @Sendable () -> Date
    private let writer: Writer

    public init(directory: URL, maxBytes: Int = PlaybackEventLog.maxBytes, now: @escaping @Sendable () -> Date = { Date() }) {
        self.directory = directory
        self.now = now
        writer = Writer(directory: directory, maxBytes: maxBytes)
    }

    public var fileURL: URL { directory.appending(path: Self.fileName) }
    public var previousFileURL: URL { directory.appending(path: Self.previousFileName) }

    /// Records one line. The file is written off the caller's thread; failures are ignored:
    /// the log must never affect playback.
    public func record(_ event: String) {
        let now = now
        writer.enqueue {
            Data("\(now().formatted(.iso8601.year().month().day().time(includingFractionalSeconds: true))) \(event)\n".utf8)
        }
    }

    /// Returns once every line recorded so far is in the files.
    public func flush() {
        writer.flush()
    }

    /// The files of one log, written on one serial queue shared by the log's copies.
    private final class Writer: Sendable {
        private let directory: URL
        private let maxBytes: Int
        private let queue = DispatchQueue(label: "PlaybackEventLog", qos: .utility)
        /// Makes "take the time, queue the line" one step, so lines recorded from several
        /// threads are queued in the order of their times.
        private let order = Mutex(())

        init(directory: URL, maxBytes: Int) {
            self.directory = directory
            self.maxBytes = maxBytes
        }

        func enqueue(_ makeLine: () -> Data) {
            order.withLock { _ in
                let line = makeLine()
                queue.async { self.append(line) }
            }
        }

        func flush() {
            queue.sync {}
        }

        /// Appends one line; when the file would pass `maxBytes`, it becomes the previous
        /// file first.
        private func append(_ line: Data) {
            let fileURL = directory.appending(path: PlaybackEventLog.fileName)
            let previousFileURL = directory.appending(path: PlaybackEventLog.previousFileName)
            let fileManager = FileManager.default
            try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            let size = (try? fileManager.attributesOfItem(atPath: fileURL.path)[.size] as? Int) ?? 0
            if size > 0, size + line.count > maxBytes {
                try? fileManager.removeItem(at: previousFileURL)
                try? fileManager.moveItem(at: fileURL, to: previousFileURL)
            }
            if let handle = try? FileHandle(forWritingTo: fileURL) {
                defer { try? handle.close() }
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: line)
            } else {
                try? line.write(to: fileURL)
            }
        }
    }

    /// The local tag of a player item in the log: the start of its random ID.
    public static func tag(_ id: UUID) -> String {
        String(id.uuidString.prefix(8))
    }

    /// Whole seconds with one decimal, e.g. `50.0`.
    public static func seconds(_ value: Double) -> String {
        value.isFinite ? String(format: "%.1f", value) : "?"
    }
}
