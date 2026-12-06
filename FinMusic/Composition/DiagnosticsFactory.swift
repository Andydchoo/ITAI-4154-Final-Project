import Foundation
import JellyfinMusicCore
import MetricKit

/// Receives MetricKit's diagnostic payloads (crashes, hangs, CPU and disk-write exceptions),
/// usually at the launch after one happened. Subscribed only while the user allows saving
/// crash reports (Settings › Privacy & Diagnostics); `DiagnosticsModel` also keeps only the
/// payloads that end after that consent. MetricKit calls it on a queue of its own.
nonisolated final class CrashReportSubscriber: NSObject, MXMetricManagerSubscriber, Sendable {
    private let deliver: @Sendable ([DiagnosticPayload]) -> Void

    init(deliver: @escaping @Sendable ([DiagnosticPayload]) -> Void) {
        self.deliver = deliver
    }

    func didReceive(_ payloads: [MXDiagnosticPayload]) {
        deliver(payloads.map { DiagnosticPayload(json: $0.jsonRepresentation(), end: $0.timeStampEnd) })
    }
}

/// Crash-report consent and the diagnostics export. The real app saves reports under
/// Application Support; fixtures (`-FinMusicMockLibrary`, UI tests) use a temporary folder
/// and their own defaults, fresh at every launch, and never subscribe to MetricKit.
enum DiagnosticsFactory {
    static let sampleDefaultsSuite = "FinMusicSampleDiagnostics"

    static func make(options: LaunchOptions, playbackLog: PlaybackEventLog?) -> DiagnosticsModel {
        guard !options.usesSampleLibrary else {
            let defaults = UserDefaults(suiteName: sampleDefaultsSuite) ?? .standard
            defaults.removePersistentDomain(forName: sampleDefaultsSuite)
            return DiagnosticsModel(defaults: defaults, store: CrashReportStore(directory: options.sampleDirectory("Diagnostics")), playbackLog: nil,
                                    testChecklist: testChecklistStore(options: options))
        }
        let model = DiagnosticsModel(store: try? CrashReportStore.applicationSupport(), playbackLog: playbackLog,
                                     testChecklist: testChecklistStore(options: options))
        let subscriber = CrashReportSubscriber { [weak model] payloads in
            Task { @MainActor in await model?.receive(payloads) }
        }
        model.onConsentChange = { [subscriber] isOn in
            if isOn {
                MXMetricManager.shared.add(subscriber)
            } else {
                MXMetricManager.shared.remove(subscriber)
            }
        }
        if model.isSavingCrashReports {
            MXMetricManager.shared.add(subscriber)
        }
        return model
    }

    /// The answers file of the Debug test checklist; nil in Release, so a Release build has no
    /// checklist and its export never gets the section. Fixtures keep it in a temporary folder
    /// that survives a relaunch and is emptied by `-FinMusicResetPlayback`.
    private static func testChecklistStore(options: LaunchOptions) -> TestChecklistStore? {
        #if DEBUG
        if options.usesSampleLibrary {
            return TestChecklistStore(directory: options.sampleDirectory("TestChecklist", keptAcrossLaunches: true))
        }
        return try? TestChecklistStore.applicationSupport()
        #else
        return nil
        #endif
    }

    #if DEBUG
    /// Debug builds only (compiled out of Release): launched with `-FinMusicCrashForTesting`,
    /// the app crashes 3 s after start, so the crash-report path (MetricKit → Saved Reports →
    /// Diagnostics) can be checked on a device. Launch it without a debugger, e.g.
    /// `xcrun devicectl device process launch --device <UDID> com.AC.FinMusic -FinMusicCrashForTesting`.
    static func crashIfRequested(options: LaunchOptions) {
        guard options.crashesForTesting else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(3))
            fatalError("FinMusic crash test (\(LaunchOptions.crashForTestingArgument))")
        }
    }
    #endif
}
