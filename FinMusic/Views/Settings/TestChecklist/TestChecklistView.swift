#if DEBUG
import JellyfinMusicCore
import SwiftUI

/// Settings › Privacy & Diagnostics › Test Checklist (debug builds only): the numbered steps
/// of the current iPhone test run (`TestChecklistSteps`), each marked Pass, Fail or Skip with
/// an optional note. The answers are kept in a small file and go into the Diagnostics export.
struct TestChecklistView: View {
    @Environment(DiagnosticsModel.self) private var diagnostics
    @State private var model: TestChecklistModel?
    @State private var problem: Problem?

    private enum Problem {
        case unreadableList
        case noStore
    }

    var body: some View {
        Group {
            if let model {
                TestChecklistList(model: model)
            } else if let problem {
                switch problem {
                case .unreadableList:
                    ContentUnavailableView("Checklist Unavailable", systemImage: "list.bullet.clipboard",
                                           description: Text("The list built into this build could not be read."))
                case .noStore:
                    ContentUnavailableView("Checklist Unavailable", systemImage: "list.bullet.clipboard",
                                           description: Text("The answers can't be kept on this iPhone."))
                }
            } else {
                ProgressView()
            }
        }
        .themedBackground()
        .navigationTitle("Test Checklist")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: load)
    }

    private func load() {
        guard model == nil, problem == nil else { return }
        guard let store = diagnostics.testChecklist else {
            problem = .noStore
            return
        }
        switch TestChecklistSteps.decoded() {
        case .success(let checklist):
            model = TestChecklistModel(checklist: checklist, store: store)
        case .failure:
            problem = .unreadableList
        }
    }
}

private struct TestChecklistList: View {
    let model: TestChecklistModel
    @FocusState private var focusedNote: Int?
    @State private var isConfirmingClear = false

    var body: some View {
        List {
            Section {
                TestChecklistProgress(model: model)
                if model.lastSaveFailed {
                    Label("The last change couldn't be saved.", systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .accessibilityIdentifier("testChecklistSaveFailed")
                }
            }
            .themedRows()
            Section {
                ForEach(model.steps, id: \.number) { step in
                    TestChecklistRow(model: model, step: step, focusedNote: $focusedNote)
                }
            }
            .themedRows()
            Section {
                Button("Clear Answers", role: .destructive) { isConfirmingClear = true }
                    .disabled(model.answeredCount == 0)
                    .accessibilityIdentifier("clearTestChecklist")
            } footer: {
                Text("Notes go into the Diagnostics file as typed. Song and artist names in a note are not removed.")
                    .font(.footnote)
            }
            .themedRows()
        }
        .scrollDismissesKeyboard(.interactively)
        .accessibilityIdentifier("testChecklistList")
        .toolbar {
            // The button exists only while a note has focus: a keyboard-toolbar item with
            // no keyboard has no useful frame and the accessibility audit flags its hit area.
            ToolbarItemGroup(placement: .keyboard) {
                if focusedNote != nil {
                    Spacer()
                    Button {
                        focusedNote = nil
                    } label: {
                        Text("Done")
                            .frame(minWidth: HitTarget.minimum, minHeight: HitTarget.minimum)
                            .contentShape(Rectangle())
                    }
                    .accessibilityIdentifier("testChecklistNoteDone")
                }
            }
        }
        // Calm, sentence-case wording like the crash-report dialog; still a destructive
        // (red) button, since it deletes.
        .confirmationDialog("Clear the answers?", isPresented: $isConfirmingClear, titleVisibility: .visible) {
            Button("Clear", role: .destructive) {
                focusedNote = nil
                model.clearAnswers()
            }
            .accessibilityIdentifier("confirmClearTestChecklist")
        } message: {
            Text("All answers and notes of this list will be removed from this iPhone.")
        }
    }
}

/// "2 of 5 answered" and the list's id; the id moves below at large text sizes.
private struct TestChecklistProgress: View {
    let model: TestChecklistModel

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline) {
                progress
                Spacer(minLength: Spacing.small)
                listID
            }
            VStack(alignment: .leading, spacing: Spacing.xSmall) {
                progress
                listID
            }
        }
    }

    private var progress: some View {
        Text("\(model.answeredCount) of \(model.totalCount) answered")
            .font(.subheadline.weight(.semibold))
            .accessibilityIdentifier("testChecklistProgress")
    }

    private var listID: some View {
        Text(verbatim: model.checklist.id)
            .font(.caption.monospaced())
            .foregroundStyle(Palette.secondaryText)
            .accessibilityIdentifier("testChecklistListID")
    }
}

/// One step: number and title, the three result buttons, and, once it has an answer, a note.
private struct TestChecklistRow: View {
    let model: TestChecklistModel
    let step: TestChecklistStep
    let focusedNote: FocusState<Int?>.Binding

    var body: some View {
        let answer = model.answer(for: step.number)
        VStack(alignment: .leading, spacing: Spacing.small) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.small) {
                Text("\(step.number)")
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .foregroundStyle(Palette.secondaryText)
                    .frame(minWidth: 18, alignment: .leading)
                    .accessibilityHidden(true)
                // The title stays a plain text that also says its number. A combined
                // element of its own (one line is 18 pt high) is flagged by the
                // accessibility audit as a tap area that is too small.
                Text(verbatim: step.title)
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityLabel("Step \(step.number), \(step.title)")
                    .accessibilityIdentifier("testChecklistStepTitle-\(step.number)")
            }
            TestChecklistResultButtons(model: model, number: step.number, selected: answer?.result)
            if answer != nil {
                TestChecklistNoteField(model: model, number: step.number, focusedNote: focusedNote)
            }
        }
        .padding(.vertical, Spacing.xSmall)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("testChecklistStep-\(step.number)")
    }
}

/// Pass, Fail and Skip side by side; stacked at accessibility text sizes, and whenever the
/// three do not fit in a row.
private struct TestChecklistResultButtons: View {
    let model: TestChecklistModel
    let number: Int
    let selected: TestChecklistResult?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if typeSize.isAccessibilitySize {
            stacked
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Spacing.small) { buttons }
                stacked
            }
        }
    }

    private var stacked: some View {
        VStack(spacing: Spacing.small) { buttons }
    }

    private var buttons: some View {
        ForEach(TestChecklistResult.allCases, id: \.self) { result in
            ResultButton(result: result, number: number, isSelected: selected == result) {
                // The same result again changes nothing.
                guard selected != result else { return }
                model.setResult(result, for: number)
            }
        }
    }
}

private struct ResultButton: View {
    let result: TestChecklistResult
    let number: Int
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: Spacing.xSmall) {
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.caption.weight(.bold))
                        .accessibilityHidden(true)
                }
                Text(Self.title(result))
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(ResultButtonStyle(isSelected: isSelected))
        .accessibilityLabel("\(Self.title(result)), step \(number)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("testChecklistResult-\(number)-\(result.rawValue)")
    }

    private static func title(_ result: TestChecklistResult) -> String {
        switch result {
        case .pass: "Pass"
        case .fail: "Fail"
        case .skip: "Skip"
        }
    }
}

/// A capsule about 35 pt high with a tap area of at least 44 pt (like Home's pills). The
/// chosen result is filled with a checkmark; the others are outlined.
private struct ResultButtonStyle: ButtonStyle {
    let isSelected: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(isSelected ? AnyShapeStyle(.white) : AnyShapeStyle(.tint))
            .padding(.horizontal, Spacing.medium)
            .padding(.vertical, 7)
            .frame(minHeight: 35)
            .background {
                if isSelected {
                    Capsule().fill(.tint)
                } else {
                    Capsule().strokeBorder(.tint, lineWidth: 1.5)
                }
            }
            .opacity(configuration.isPressed ? 0.6 : 1)
            .frame(minHeight: HitTarget.minimum)
            .contentShape(Rectangle())
    }
}

/// The note of an answered step. The text is a draft: it is saved (one file write) when
/// editing ends, not at every keystroke, and then shows what the model stored (trimmed, cut at
/// 500 characters). It exists only while the step has an answer, so a cleared step starts
/// with an empty draft.
private struct TestChecklistNoteField: View {
    let model: TestChecklistModel
    let number: Int
    let focusedNote: FocusState<Int?>.Binding
    @State private var draft: String
    @Environment(\.scenePhase) private var scenePhase

    init(model: TestChecklistModel, number: Int, focusedNote: FocusState<Int?>.Binding) {
        self.model = model
        self.number = number
        self.focusedNote = focusedNote
        _draft = State(initialValue: model.answer(for: number)?.note ?? "")
    }

    var body: some View {
        // The box is at least 44 pt high. The frame around the field has no content shape of
        // its own: a tap beside the text line must fall through to the box behind it.
        TextField("Note (optional)", text: $draft, axis: .vertical)
            .lineLimit(1...4)
            .font(.subheadline)
            .focused(focusedNote, equals: number)
            .submitLabel(.done)
            .onSubmit { focusedNote.wrappedValue = nil }
            .frame(minHeight: HitTarget.minimum, alignment: .leading)
            // On the field only: placed after the background, the box behind it would
            // carry the same identifier as a second element.
            .accessibilityIdentifier("testChecklistNote-\(number)")
            .padding(.horizontal, Spacing.small)
            .background {
                // The text line is only about 20 pt high inside the 44 pt box, and a tap on
                // the rest of the box does not reach the field. The tap is caught here, in
                // the box behind the field, so a tap anywhere in it focuses the note; the
                // text line itself stays the field's own (cursor, selection). Hidden from
                // VoiceOver: the field stays the only element, with no button trait.
                RoundedRectangle(cornerRadius: CornerRadius.artworkLarge, style: .continuous)
                    .fill(Palette.background)
                    .onTapGesture { focusedNote.wrappedValue = number }
                    .accessibilityHidden(true)
            }
            .onChange(of: focusedNote.wrappedValue == number) { _, isFocused in
                if !isFocused { save() }
            }
            .onChange(of: scenePhase) { _, phase in
                // Only written: the user may still be typing, so the draft is left as it is.
                if phase != .active { model.setNote(draft, for: number) }
            }
            .onDisappear(perform: save)
    }

    /// Writes the draft and shows what the model stored (trimmed, cut at 500).
    private func save() {
        model.setNote(draft, for: number)
        let stored = model.answer(for: number)?.note ?? ""
        if draft != stored { draft = stored }
    }
}
#endif
