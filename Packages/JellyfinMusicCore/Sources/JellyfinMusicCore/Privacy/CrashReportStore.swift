import Foundation

/// One diagnostic payload from MetricKit (crashes, hangs, CPU or disk-write exceptions): its
/// JSON and the end of the period it covers.
public struct DiagnosticPayload: Sendable {
    public let json: Data
    public let end: Date

    public init(json: Data, end: Date) {
        self.json = json
        self.end = end
    }
}

/// Crash and hang reports, saved only while the user has turned saving on. Each payload is
/// stored scrubbed (`Redactor.scrub`) as pretty-printed JSON in
/// `<Application Support>/JellyfinMusic/Diagnostics/`, named by its end time (never by
/// anything from a server), excluded from backups. At most `maxReports`; the oldest go
/// first. Nothing here is sent anywhere: the user can only export it themselves.
public struct CrashReportStore: Sendable {
    public static let maxReports = 20
    static let prefix = "Report-"

    public let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    /// `<Application Support>/JellyfinMusic/Diagnostics`.
    public static func applicationSupport() throws -> CrashReportStore {
        CrashReportStore(directory: try AppDirectories.applicationSupport().appending(path: "Diagnostics", directoryHint: .isDirectory))
    }

    /// Saves one payload, scrubbed, and drops the oldest reports beyond `maxReports`.
    @discardableResult
    public func save(_ payload: DiagnosticPayload) throws -> URL {
        try prepare()
        let text = Redactor.scrub(Self.normalized(payload.json))
        let stamp = Self.stamp(payload.end)
        var url = directory.appending(path: "\(Self.prefix)\(stamp).json")
        var index = 1
        while FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) {
            index += 1
            url = directory.appending(path: "\(Self.prefix)\(stamp)-\(index).json")
        }
        try AppDirectories.writeProtected(Data(text.utf8), to: url)
        for old in reports().dropLast(Self.maxReports) {
            try? FileManager.default.removeItem(at: old)
        }
        return url
    }

    /// The saved reports, oldest first.
    public func reports() -> [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return files
            .filter { $0.lastPathComponent.hasPrefix(Self.prefix) && $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// Deletes every saved report (the user turned saving off).
    public func deleteAll() {
        try? FileManager.default.removeItem(at: directory)
    }

    /// What a report holds, for the export: e.g. "1 crash, 0 hangs".
    public static func summary(of json: String) -> String {
        guard let object = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any] else {
            return "unreadable report"
        }
        let kinds: [(key: String, name: String)] = [
            ("crashDiagnostics", "crash"), ("hangDiagnostics", "hang"),
            ("cpuExceptionDiagnostics", "CPU exception"), ("diskWriteExceptionDiagnostics", "disk-write exception"),
            ("appLaunchDiagnostics", "slow launch"),
        ]
        let parts = kinds.compactMap { kind -> String? in
            guard let items = object[kind.key] as? [Any], !items.isEmpty else { return nil }
            return "\(items.count) \(kind.name)\(items.count == 1 ? "" : "s")"
        }
        return parts.isEmpty ? "no diagnostics" : parts.joined(separator: ", ")
    }

    private func prepare() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try AppDirectories.excludeFromBackup(directory)
    }

    /// Pretty-printed with unescaped slashes, so the scrubber sees URLs and paths as they are
    /// (`JSONSerialization` writes `/` as `\/` by default). Not JSON: the text as it is.
    static func normalized(_ json: Data) -> String {
        guard let object = try? JSONSerialization.jsonObject(with: json),
              let data = try? JSONSerialization.data(
                  withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
              )
        else { return String(decoding: json, as: UTF8.self) }
        return String(decoding: data, as: UTF8.self)
    }

    /// `20261026T171711Z`: sorts like the time it names.
    static func stamp(_ date: Date) -> String {
        date.formatted(.iso8601.year().month().day().dateSeparator(.omitted)
            .time(includingFractionalSeconds: false).timeSeparator(.omitted).timeZone(separator: .omitted))
    }
}
