import Foundation
import Observation

/// The state of the Debug test checklist: the steps, the answer of each, and the changes the
/// user makes. Every change is written to the answers file at once.
///
/// The write happens synchronously on the main actor: the file is a few kilobytes at most
/// (50 steps, notes of up to 500 characters), so it costs well under a millisecond, and a
/// plain call in order means an earlier state can never land after a later one. A failed
/// write sets `lastSaveFailed` and the answers stay on screen.
@MainActor
@Observable
public final class TestChecklistModel {
    public let checklist: TestChecklist
    /// True when the last write to the answers file failed.
    public private(set) var lastSaveFailed = false

    private var answersByNumber: [Int: TestChecklistAnswer] = [:]
    @ObservationIgnored private let store: TestChecklistStore
    @ObservationIgnored private let now: () -> Date

    /// Reads the saved answers. Those of another list (a different id) are dropped, and so are
    /// answers of step numbers the list doesn't have; the file is rewritten without them.
    public init(checklist: TestChecklist, store: TestChecklistStore, now: @escaping () -> Date = { Date() }) {
        self.checklist = checklist
        self.store = store
        self.now = now
        guard let saved = store.read() else { return }
        let sameList = saved.listID == checklist.id
        let kept = sameList ? saved.answers.filter { checklist.step(number: $0.number) != nil } : []
        answersByNumber = Dictionary(uniqueKeysWithValues: kept.map { ($0.number, $0) })
        if !sameList || kept.count != saved.answers.count || saved.stepCount != checklist.steps.count {
            persist()
        }
    }

    public var steps: [TestChecklistStep] { checklist.steps }
    public var totalCount: Int { checklist.steps.count }
    public var answeredCount: Int { answersByNumber.count }
    public var unansweredCount: Int { totalCount - answeredCount }

    /// The answer of a step; nil while it has none.
    public func answer(for number: Int) -> TestChecklistAnswer? {
        answersByNumber[number]
    }

    public func count(of result: TestChecklistResult) -> Int {
        answersByNumber.values.filter { $0.result == result }.count
    }

    /// Sets the result of a step of the list (anything else is ignored) and the time to now,
    /// also when it is the same result again ("last set"). The note stays.
    public func setResult(_ result: TestChecklistResult, for number: Int) {
        guard let step = checklist.step(number: number) else { return }
        answersByNumber[number] = TestChecklistAnswer(
            number: number, title: answersByNumber[number]?.title ?? step.title, result: result,
            note: answersByNumber[number]?.note, resultAt: now()
        )
        persist()
    }

    /// Sets the note of an answered step (trimmed, nil when empty, cut to 500 characters);
    /// does nothing for an unanswered step. The time stays.
    public func setNote(_ note: String?, for number: Int) {
        guard let current = answersByNumber[number] else { return }
        let note = TestChecklistAnswer.normalizedNote(note)
        guard note != current.note else { return }
        answersByNumber[number] = TestChecklistAnswer(
            number: number, title: current.title, result: current.result, note: note, resultAt: current.resultAt
        )
        persist()
    }

    /// The step becomes unanswered again, with its note.
    public func removeAnswer(for number: Int) {
        guard answersByNumber.removeValue(forKey: number) != nil else { return }
        persist()
    }

    public func clearAnswers() {
        answersByNumber = [:]
        persist()
    }

    private func persist() {
        let snapshot = TestChecklistSnapshot(
            listID: checklist.id, stepCount: checklist.steps.count, answers: answersByNumber.values.sorted { $0.number < $1.number }
        )
        do {
            try store.save(snapshot)
            lastSaveFailed = false
        } catch {
            lastSaveFailed = true
        }
    }
}
