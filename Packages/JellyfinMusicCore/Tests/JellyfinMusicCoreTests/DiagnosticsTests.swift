import Foundation
import OSLog
import Testing
@testable import JellyfinMusicCore

@MainActor
@Suite("Diagnostics: crash-report consent and export")
struct DiagnosticsTests {
    nonisolated static let serverID = "9f2c4e6a8b0d1f3e5a7c9e1b3d5f7a9c"
    nonisolated static let binaryUUID = "1F2E3D4C-5B6A-4978-8695-A4B3C2D1E0F9"

    /// The shape of `MXDiagnosticPayload.jsonRepresentation()`, with slashes escaped like
    /// `JSONSerialization` writes them and personal data where an exception reason could hold it.
    static func payloadJSON(crashes: Int = 1, hangs: Int = 0) -> Data {
        let crash = #"""
            {"version":"1.0.0","callStackTree":{"callStackPerThread":true,"callStacks":[{"threadAttributed":true,
            "callStackRootFrames":[{"binaryUUID":"\#(binaryUUID)","offsetIntoBinaryTextSegment":123456,"sampleCount":1,
            "binaryName":"FinMusic","address":4300000000}]}]},"diagnosticMetaData":{"appBuildVersion":"7","appVersion":"1.0",
            "osVersion":"iPhone OS 18.5 (22F76)","deviceType":"iPhone16,1","signal":11,"exceptionType":1,"exceptionCode":0,
            "bundleIdentifier":"com.AC.FinMusic","objectiveCexceptionReason":{"composedMessage":
            "bad URL https:\/\/nas.tail1234.ts.net\/Items\/\#(serverID)\/Images?ApiKey=abc from 192.168.1.20 for Andy",
            "exceptionName":"NSInvalidArgumentException"}}}
            """#
        let hang = #"{"version":"1.0.0","diagnosticMetaData":{"hangDuration":"3 sec"},"callStackTree":{"callStacks":[]}}"#
        let crashes = Array(repeating: crash, count: crashes).joined(separator: ",")
        let hangs = Array(repeating: hang, count: hangs).joined(separator: ",")
        return Data(#"{"timeStampBegin":"2026-10-26 17:00:00","timeStampEnd":"2026-10-26 17:59:00","crashDiagnostics":[\#(crashes)],"hangDiagnostics":[\#(hangs)]}"#.utf8)
    }

    static func directory(_ name: String) -> URL {
        FileManager.default.temporaryDirectory.appending(path: "Diagnostics-\(name)-\(UUID().uuidString)", directoryHint: .isDirectory)
    }

    static func defaults() -> UserDefaults {
        let suite = "DiagnosticsTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    @Test func aSavedReportIsScrubbedButKeepsWhatSymbolicationNeeds() throws {
        let store = CrashReportStore(directory: Self.directory("store"))
        let url = try store.save(DiagnosticPayload(json: Self.payloadJSON(crashes: 1, hangs: 1), end: Date(timeIntervalSince1970: 1_800_000_000)))
        let text = try String(contentsOf: url, encoding: .utf8)
        for leaked in ["tail1234", Self.serverID, "ApiKey=abc", "192.168.1.20"] {
            #expect(!text.contains(leaked), "\(leaked) leaked")
        }
        #expect(text.contains(Self.binaryUUID))
        #expect(text.contains(#""offsetIntoBinaryTextSegment" : 123456"#))
        #expect(url.lastPathComponent == "Report-20270115T080000Z.json")
        #expect(CrashReportStore.summary(of: text) == "1 crash, 1 hang")
        #expect((try? JSONSerialization.jsonObject(with: Data(text.utf8))) != nil, "still valid JSON")
        #if os(iOS)
        #expect(try store.directory.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
        #endif
    }

    @Test func onlyTheNewestReportsAreKept() throws {
        let store = CrashReportStore(directory: Self.directory("cap"))
        for n in 0..<(CrashReportStore.maxReports + 2) {
            try store.save(DiagnosticPayload(json: Self.payloadJSON(), end: Date(timeIntervalSince1970: 1_800_000_000 + Double(n) * 60)))
        }
        let names = store.reports().map(\.lastPathComponent)
        #expect(names.count == CrashReportStore.maxReports)
        #expect(names.first == "Report-20270115T080200Z.json", "the two oldest went")
    }

    @Test func savingIsOffByDefaultAndKeepsOnlyReportsAfterConsent() async throws {
        let defaults = Self.defaults()
        var clock = Date(timeIntervalSince1970: 1_800_000_000)
        let store = CrashReportStore(directory: Self.directory("consent"))
        var subscribed: [Bool] = []
        let model = DiagnosticsModel(defaults: defaults, store: store, playbackLog: nil, now: { clock })
        model.onConsentChange = { subscribed.append($0) }
        #expect(!model.isSavingCrashReports)

        let before = DiagnosticPayload(json: Self.payloadJSON(), end: clock.addingTimeInterval(-60))
        #expect(await model.receive([before]) == 0, "off: nothing is saved")

        clock = clock.addingTimeInterval(10)
        await model.setSavingCrashReports(true)
        #expect(subscribed == [true])
        let after = DiagnosticPayload(json: Self.payloadJSON(), end: clock.addingTimeInterval(5))
        #expect(await model.receive([before, after]) == 1, "a report from before consent isn't taken")
        #expect(model.reportCount == 1)

        let reopened = DiagnosticsModel(defaults: defaults, store: store, playbackLog: nil)
        #expect(reopened.isSavingCrashReports && reopened.reportCount == 1, "consent and reports survive a relaunch")

        await model.setSavingCrashReports(false)
        #expect(subscribed == [true, false])
        #expect(model.reportCount == 0 && store.reports().isEmpty, "turning it off deletes saved reports")
        #expect(DiagnosticsModel(defaults: defaults, store: store, playbackLog: nil).isSavingCrashReports == false)
    }

    @Test func theExportHoldsTheChosenPartsAndNothingPersonal() async throws {
        let log = PlaybackEventLog(directory: Self.directory("log"))
        log.record("open C349DE57 transcode(startSeconds: 0.0) at 0.0 quality aac128")
        let store = CrashReportStore(directory: Self.directory("export-store"))
        let defaults = Self.defaults()
        let model = DiagnosticsModel(
            defaults: defaults, store: store, playbackLog: log, exportDirectory: Self.directory("export"),
            readAppLog: {
                [
                    "2026-10-26T17:20:00.000 [network] error GET https://nas.tail1234.ts.net/Users/Me -> 401",
                    "2026-10-26T17:20:01.000 [accounts] notice Signed in to Home Jelly as Andy (\(Self.serverID))",
                    #"2026-10-26T17:20:02.000 [network] debug Authorization: MediaBrowser Client="FinMusic", Token="abc123""#,
                ]
            }
        )
        await model.setSavingCrashReports(true)
        await model.receive([DiagnosticPayload(json: Self.payloadJSON(), end: Date().addingTimeInterval(1))])

        let personal = ["Home Jelly", "Andy", "nas.tail1234.ts.net", Self.serverID]
        let first = try await model.makeExport(personal: personal)
        let (url, text) = try await model.makeExport(personal: personal)
        #expect(!FileManager.default.fileExists(atPath: first.url.path(percentEncoded: false)) || first.url == url,
                "an earlier export is removed")
        #expect(try String(contentsOf: url, encoding: .utf8) == text)
        #expect(url.lastPathComponent.hasPrefix(DiagnosticsExport.filePrefix) && url.pathExtension == "txt")

        #expect(text.contains("open C349DE57 transcode(startSeconds: 0.0) at 0.0 quality aac128"))
        #expect(text.contains("== Crash and hang reports (1) =="))
        #expect(text.contains(": 1 crash ---"))
        #expect(text.contains("== Recent app log (this run, 3 lines) =="))
        #expect(text.contains("Signed in to <name> as <name> (<name>)"))
        for leaked in ["tail1234", "Andy", "Home Jelly", Self.serverID, "abc123", "192.168.1.20", "ApiKey=abc"] {
            #expect(!text.contains(leaked), "\(leaked) leaked")
        }
    }

    @Test func anUnreadableAppLogIsNotedNotFatal() async throws {
        struct Denied: Error {}
        let model = DiagnosticsModel(defaults: Self.defaults(), store: nil, playbackLog: nil,
                                     exportDirectory: Self.directory("denied"), readAppLog: { throw Denied() })
        let (_, text) = try await model.makeExport(personal: [])
        #expect(text.contains("== Playback log ==\n(not recorded in this build)"))
        #expect(text.contains("== Crash and hang reports (0) ==\n(none saved)"))
        #expect(text.contains("(couldn't be read: Denied())"))
    }

    @Test func theLogStoreReturnsThisProcessesFinMusicLines() throws {
        let marker = "diagnostics-test-\(UUID().uuidString.prefix(8))"
        Logger(subsystem: AppLogReader.subsystem, category: "test").notice("\(marker, privacy: .public)")
        let lines = try AppLogReader.recentLines()
        let line = try #require(lines.last { $0.contains(marker) })
        #expect(line.contains("[test] notice \(marker)"))
    }
}
