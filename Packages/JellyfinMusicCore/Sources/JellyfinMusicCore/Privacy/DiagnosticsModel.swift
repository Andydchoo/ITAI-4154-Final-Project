import Foundation
import Observation

/// Crash-report consent and the diagnostics export, for Settings › Privacy.
///
/// Consent: off by default. Turning it on records the moment;
/// only payloads that end after it are saved. Turning it off deletes every saved report at
/// once. The app subscribes to MetricKit only while it's on (`onConsentChange`).
@MainActor
@Observable
public final class DiagnosticsModel {
    public static let consentKey = "crashReportConsentSince"

    /// When the user turned saving on; nil while it's off.
    public private(set) var consentSince: Date?
    public private(set) var reportCount = 0
    public var isSavingCrashReports: Bool { consentSince != nil }

    /// The Debug test checklist's answers file; nil when this build or launch has none (a
    /// Release build passes nothing, so its export never gets the section). The screen reads it
    /// from here.
    public let testChecklist: TestChecklistStore?

    /// Called with the new consent: the app adds or removes its MetricKit subscriber.
    @ObservationIgnored public var onConsentChange: ((Bool) -> Void)?

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let store: CrashReportStore?
    @ObservationIgnored private let playbackLog: PlaybackEventLog?
    @ObservationIgnored private let exportDirectory: URL
    @ObservationIgnored private let readAppLog: @Sendable () throws -> [String]
    @ObservationIgnored private let now: () -> Date

    public init(defaults: UserDefaults = .standard, store: CrashReportStore?, playbackLog: PlaybackEventLog?,
                testChecklist: TestChecklistStore? = nil,
                exportDirectory: URL = FileManager.default.temporaryDirectory.appending(path: "Diagnostics", directoryHint: .isDirectory),
                readAppLog: @escaping @Sendable () throws -> [String] = { try AppLogReader.recentLines() },
                now: @escaping () -> Date = { Date() }) {
        self.defaults = defaults
        self.store = store
        self.playbackLog = playbackLog
        self.testChecklist = testChecklist
        self.exportDirectory = exportDirectory
        self.readAppLog = readAppLog
        self.now = now
        consentSince = defaults.object(forKey: Self.consentKey) as? Date
        reportCount = store?.reports().count ?? 0
    }

    public func setSavingCrashReports(_ on: Bool) async {
        guard on != isSavingCrashReports else { return }
        if on {
            let since = now()
            consentSince = since
            defaults.set(since, forKey: Self.consentKey)
        } else {
            consentSince = nil
            defaults.removeObject(forKey: Self.consentKey)
            if let store {
                await Self.deleteAll(store)
            }
            // Consent may have been given again while the files were deleted.
            reportCount = isSavingCrashReports ? store?.reports().count ?? 0 : 0
        }
        onConsentChange?(isSavingCrashReports)
    }

    /// Saves the payloads MetricKit delivered, if saving is on and each ends after consent.
    /// Returns how many were saved.
    @discardableResult
    public func receive(_ payloads: [DiagnosticPayload]) async -> Int {
        guard let store, let since = consentSince else { return 0 }
        let accepted = payloads.filter { $0.end >= since }
        guard !accepted.isEmpty else { return 0 }
        let saved = await Self.save(accepted, to: store)
        // Turned off (and maybe on again) while saving: that consent was withdrawn, so
        // everything saved under it goes, including what was just written.
        guard consentSince == since else {
            await Self.deleteAll(store)
            reportCount = 0
            return 0
        }
        reportCount = store.reports().count
        return saved
    }

    /// Builds the export (off the main actor; reading the log store can take a moment) and
    /// writes it to a temporary file for the share sheet.
    public func makeExport(personal: [String]) async throws -> (url: URL, text: String) {
        let parts = DiagnosticsExport.Parts(playbackLog: playbackLog, crashReports: store, appLog: nil, checklist: testChecklist)
        return try await Self.export(parts, readAppLog: readAppLog, personal: personal, at: now(), to: exportDirectory)
    }

    @concurrent
    private static func save(_ payloads: [DiagnosticPayload], to store: CrashReportStore) async -> Int {
        payloads.reduce(0) { count, payload in (try? store.save(payload)) == nil ? count : count + 1 }
    }

    @concurrent
    private static func deleteAll(_ store: CrashReportStore) async {
        store.deleteAll()
    }

    @concurrent
    private static func export(_ parts: DiagnosticsExport.Parts, readAppLog: @Sendable () throws -> [String],
                               personal: [String], at date: Date, to directory: URL) async throws -> (url: URL, text: String) {
        var parts = parts
        do {
            parts.appLog = .success(try readAppLog())
        } catch {
            parts.appLog = .failure(DiagnosticsExport.AppLogError(error))
        }
        let export = DiagnosticsExport(parts, personal: personal, at: date)
        return (try export.write(to: directory, at: date), export.text)
    }
}
