import Foundation

/// The text of an exported diagnostics file: the playback event log, saved crash and hang
/// reports, and FinMusic's recent log lines. Every part is
/// scrubbed with `Redactor.scrub`, including the personal strings the app knows (server and
/// user names, alias hosts, IDs). The file is only ever handed to the share sheet by the user.
struct DiagnosticsExport: Sendable {
    static let filePrefix = "FinMusic-Diagnostics-"

    /// What goes into the file; each part is optional.
    struct Parts: Sendable {
        var playbackLog: PlaybackEventLog?
        var crashReports: CrashReportStore?
        /// FinMusic's log lines from this run, or why they couldn't be read.
        var appLog: Result<[String], AppLogError>?
        /// The answers of the test checklist; a section appears only when one is saved.
        var checklist: TestChecklistStore?

        init(playbackLog: PlaybackEventLog? = nil, crashReports: CrashReportStore? = nil,
                    appLog: Result<[String], AppLogError>? = nil, checklist: TestChecklistStore? = nil) {
            self.playbackLog = playbackLog
            self.crashReports = crashReports
            self.appLog = appLog
            self.checklist = checklist
        }
    }

    struct AppLogError: Error, Sendable {
        let description: String

        init(_ error: any Error) {
            description = Redactor.describe(error)
        }
    }

    let text: String

    init(_ parts: Parts, personal: [String], at date: Date) {
        func scrub(_ text: String) -> String { Redactor.scrub(text, personal: personal) }
        var out = """
            FinMusic diagnostics
            Exported \(date.formatted(.iso8601)) (times are UTC)
            Addresses, IDs, names, file paths and tokens are replaced by <url>, <ip>, <host>, <id>, <name>, <path> and REDACTED.

            """

        if let section = parts.checklist?.read()?.exportSection(personal: personal) {
            out += section
        }

        out += "\n== Playback log ==\n"
        if let log = parts.playbackLog {
            log.flush()
            let previous = (try? String(contentsOf: log.previousFileURL, encoding: .utf8)) ?? ""
            let current = (try? String(contentsOf: log.fileURL, encoding: .utf8)) ?? ""
            let combined = previous + current
            out += combined.isEmpty ? "(empty)\n" : scrub(combined)
        } else {
            out += "(not recorded in this build)\n"
        }

        let reports = parts.crashReports?.reports() ?? []
        out += "\n== Crash and hang reports (\(reports.count)) ==\n"
        if reports.isEmpty {
            out += "(none saved)\n"
        }
        for url in reports {
            let json = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
            out += "--- \(url.lastPathComponent): \(CrashReportStore.summary(of: json)) ---\n"
            out += scrub(json) + "\n"
        }

        switch parts.appLog {
        case .success(let lines):
            out += "\n== Recent app log (this run, \(lines.count) \(lines.count == 1 ? "line" : "lines")) ==\n"
            out += lines.isEmpty ? "(empty)\n" : lines.map(scrub).joined(separator: "\n") + "\n"
        case .failure(let error):
            out += "\n== Recent app log ==\n(couldn't be read: \(scrub(error.description)))\n"
        case nil:
            break
        }
        text = out
    }

    /// Writes the text to `<directory>/FinMusic-Diagnostics-<time>.txt` and removes earlier
    /// exports there, so old copies don't pile up.
    func write(to directory: URL, at date: Date) throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let old = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        for url in old where url.lastPathComponent.hasPrefix(Self.filePrefix) {
            try? FileManager.default.removeItem(at: url)
        }
        let url = directory.appending(path: "\(Self.filePrefix)\(CrashReportStore.stamp(date)).txt")
        try AppDirectories.writeProtected(Data(text.utf8), to: url)
        return url
    }
}

extension ServerRegistry {
    /// Strings in this registry that identify the user or their server: server and user
    /// names, alias hosts, server and user IDs. The diagnostics export replaces them.
    public var personalStrings: [String] {
        profiles.flatMap { profile in
            [profile.name, profile.id] + profile.aliases.compactMap { $0.url.host() }
                + [profile.user?.name, profile.user?.id].compactMap { $0 }
        }
    }
}
