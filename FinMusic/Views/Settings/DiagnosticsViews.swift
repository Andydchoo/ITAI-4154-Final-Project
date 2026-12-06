import JellyfinMusicCore
import SwiftUI

/// Settings › Privacy & Diagnostics: crash-report consent (off by default) and the
/// diagnostics file the user can read and share themselves. Nothing is sent anywhere.
struct PrivacySection: View {
    @Environment(DiagnosticsModel.self) private var diagnostics
    @State private var isConfirmingOff = false

    var body: some View {
        Section {
            Toggle("Save Crash Reports", isOn: Binding(
                get: { diagnostics.isSavingCrashReports },
                set: { isOn in
                    if !isOn, diagnostics.reportCount > 0 {
                        isConfirmingOff = true
                    } else {
                        Task { await diagnostics.setSavingCrashReports(isOn) }
                    }
                }
            ))
            .accessibilityIdentifier("crashReportsToggle")
            if diagnostics.isSavingCrashReports {
                LabeledContent("Saved Reports", value: "\(diagnostics.reportCount)")
                    .accessibilityIdentifier("crashReportCount")
            }
            NavigationLink("Diagnostics") { DiagnosticsView() }
                .accessibilityIdentifier("diagnosticsLink")
            #if DEBUG
            NavigationLink("Engine Proof") { EngineProofView() }
                .accessibilityIdentifier("engineProofLink")
            if diagnostics.testChecklist != nil {
                NavigationLink("Test Checklist") { TestChecklistView() }
                    .accessibilityIdentifier("testChecklistLink")
            }
            #endif
        } header: {
            Text("Privacy & Diagnostics")
        } footer: {
            Text("Reports stay on this iPhone. No tracking.")
        }
        // Calm, sentence-case wording (the title-case version read as stressful). Still a
        // destructive (red) button, since it deletes.
        .confirmationDialog("Turn off crash reports?", isPresented: $isConfirmingOff, titleVisibility: .visible) {
            Button("Turn off", role: .destructive) {
                Task { await diagnostics.setSavingCrashReports(false) }
            }
            .accessibilityIdentifier("confirmCrashReportsOff")
        } message: {
            Text(diagnostics.reportCount == 1
                 ? "The 1 saved report on this iPhone will be deleted."
                 : "The \(diagnostics.reportCount) saved reports on this iPhone will be deleted.")
        }
    }
}

/// The diagnostics file, built when the screen opens, shown line by line so the user can
/// check it, and shared only through the share sheet.
struct DiagnosticsView: View {
    @Environment(DiagnosticsModel.self) private var diagnostics
    @Environment(AccountsModel.self) private var accounts
    @State private var export: Export?
    @State private var failure: String?

    private struct Export {
        let url: URL
        let lines: [String]
    }

    var body: some View {
        Group {
            if let export {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        Text("This file stays on your iPhone unless you share it. Read it before you send it to anyone.")
                            .font(.footnote)
                            .foregroundStyle(Palette.secondaryText)
                            .padding(.bottom, 8)
                        ForEach(Array(export.lines.enumerated()), id: \.offset) { _, line in
                            Text(line.isEmpty ? " " : line)
                                .font(.caption.monospaced())
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .textSelection(.enabled)
                    .padding()
                }
                .accessibilityIdentifier("diagnosticsText")
            } else if let failure {
                ContentUnavailableView("Couldn't Prepare Diagnostics", systemImage: "exclamationmark.triangle",
                                       description: Text(failure))
            } else {
                ProgressView("Preparing Diagnostics…")
            }
        }
        .themedBackground()
        .navigationTitle("Diagnostics")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let export {
                ToolbarItem(placement: .primaryAction) {
                    ShareLink(item: export.url, preview: SharePreview("FinMusic Diagnostics")) {
                        Label("Share Diagnostics", systemImage: "square.and.arrow.up")
                    }
                    .accessibilityIdentifier("shareDiagnostics")
                }
            }
        }
        .task {
            do {
                let (url, text) = try await diagnostics.makeExport(personal: accounts.registry.personalStrings)
                export = Export(url: url, lines: text.components(separatedBy: "\n"))
            } catch {
                failure = Redactor.describe(error)
            }
        }
    }
}
