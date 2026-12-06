import Foundation
import Synchronization
import Testing
@testable import JellyfinMusicCore

/// Temporary folders of one test, removed when the test's suite instance goes away, whether
/// the test passed, failed or threw.
final class TemporaryFolders: Sendable {
    private let made = Mutex<[URL]>([])

    func make(_ name: String) -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "TestChecklist-\(name)-\(UUID().uuidString)", directoryHint: .isDirectory)
        made.withLock { $0.append(url) }
        return url
    }

    deinit {
        for url in made.withLock({ $0 }) {
            try? FileManager.default.removeItem(at: url)
        }
    }
}

/// The test checklist: its list of steps, the answers kept in a small file, the model that
/// changes them, and the section they add to the diagnostics export. Step titles and notes
/// here are invented.
@MainActor
@Suite("Test checklist: steps, answers, file, export")
final class TestChecklistTests {
    nonisolated static let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    private let folders = TemporaryFolders()

    /// A new folder name inside the temporary directory (not created); removed after the test.
    func folder(_ name: String) -> URL {
        folders.make(name)
    }

    static func titles(_ count: Int) -> [String] {
        ["Open the tulip screen", "Tap the kettle", "Swipe the lantern", "Rotate the compass", "Close the drawer"].prefix(count).map { $0 }
    }

    static func list(id: String = "run-a", steps count: Int = 3) throws -> TestChecklist {
        try TestChecklist(id: id, steps: titles(count).enumerated().map { TestChecklistStep(number: $0.offset + 1, title: $0.element) })
    }

    static func json(id: String = "run-a", steps: [(Int, String)]) -> Data {
        let items = steps.map { #"{"number":\#($0.0),"title":"\#($0.1)"}"# }.joined(separator: ",")
        return Data(#"{"id":"\#(id)","steps":[\#(items)]}"#.utf8)
    }

    static func answer(_ number: Int, _ title: String, _ result: TestChecklistResult, note: String? = nil, at time: Date = t0) -> TestChecklistAnswer {
        TestChecklistAnswer(number: number, title: title, result: result, note: note, resultAt: time)
    }

    // MARK: The list

    @Test func aListIsDecodedAndKeptSortedByNumber() throws {
        let list = try TestChecklist(json: Self.json(id: "phase-39-run-1", steps: [(3, "Third"), (1, "First"), (2, "Second")]))
        #expect(list.id == "phase-39-run-1")
        #expect(list.steps.map(\.number) == [1, 2, 3])
        #expect(list.steps.map(\.title) == ["First", "Second", "Third"])
        #expect(list.step(number: 2)?.title == "Second")
        #expect(list.step(number: 4) == nil)
        let viaDecoder = try JSONDecoder().decode(TestChecklist.self, from: Self.json(steps: [(2, "B"), (1, "A")]))
        #expect(viaDecoder.steps.map(\.number) == [1, 2])
    }

    @Test func aTitleIsKeptTrimmed() throws {
        let list = try TestChecklist(json: Self.json(steps: [(1, "  Open the tulip screen \\n")]))
        #expect(list.steps.first?.title == "Open the tulip screen")
    }

    @Test func idsOutsideTheRuleAreRejected() throws {
        let bad = ["", "Run-A", "run a", "run_a", "run.a", "run/a", "café", "run-a\n", "\nrun-a", String(repeating: "a", count: 41)]
        for id in bad {
            #expect(!TestChecklist.isValidID(id), "\(id.debugDescription) must be invalid")
            #expect(throws: TestChecklist.Invalid.badID) {
                try TestChecklist(id: id, steps: [TestChecklistStep(number: 1, title: "A")])
            }
        }
        for id in ["a", "0", "-", "phase-39-run-1", String(repeating: "z", count: 40)] {
            #expect(TestChecklist.isValidID(id), "\(id) must be valid")
            _ = try TestChecklist(id: id, steps: [TestChecklistStep(number: 1, title: "A")])
        }
        // The same through JSON (a "\n" in the JSON text is a line break in the id).
        #expect(throws: (any Error).self) { try TestChecklist(json: Data(#"{"id":"run-a\n","steps":[{"number":1,"title":"A"}]}"#.utf8)) }
        #expect(throws: (any Error).self) { try TestChecklist(json: Self.json(id: "Run-A", steps: [(1, "A")])) }
    }

    @Test func aListWithoutStepsIsRejected() {
        #expect(throws: TestChecklist.Invalid.noSteps) { try TestChecklist(id: "run-a", steps: []) }
        #expect(throws: (any Error).self) { try TestChecklist(json: Data(#"{"id":"run-a","steps":[]}"#.utf8)) }
    }

    @Test func aRepeatedOrTooLowNumberIsRejected() {
        #expect(throws: TestChecklist.Invalid.duplicateNumber(2)) {
            try TestChecklist(id: "run-a", steps: [TestChecklistStep(number: 2, title: "A"), TestChecklistStep(number: 2, title: "B")])
        }
        #expect(throws: TestChecklist.Invalid.numberBelowOne(0)) { try TestChecklist(id: "run-a", steps: [TestChecklistStep(number: 0, title: "A")]) }
        #expect(throws: TestChecklist.Invalid.numberBelowOne(-3)) { try TestChecklist(id: "run-a", steps: [TestChecklistStep(number: -3, title: "A")]) }
        #expect(throws: (any Error).self) { try TestChecklist(json: Self.json(steps: [(1, "A"), (1, "B")])) }
        #expect(throws: (any Error).self) { try TestChecklist(json: Self.json(steps: [(0, "A")])) }
        #expect(throws: (any Error).self) { try TestChecklist(json: Self.json(steps: [(-1, "A")])) }
    }

    @Test func aTitleThatIsEmptyAfterTrimmingIsRejected() {
        for title in ["", "   ", " \t ", "\n", " \u{2028} "] {
            #expect(throws: TestChecklist.Invalid.emptyTitle(1)) { try TestChecklist(id: "run-a", steps: [TestChecklistStep(number: 1, title: title)]) }
        }
        #expect(throws: (any Error).self) { try TestChecklist(json: Self.json(steps: [(1, "  ")])) }
    }

    @Test func malformedJSONIsRejected() {
        #expect(throws: (any Error).self) { try TestChecklist(json: Data("not json".utf8)) }
        #expect(throws: (any Error).self) { try TestChecklist(json: Data(#"{"id":"run-a"}"#.utf8)) }
        #expect(throws: (any Error).self) { try TestChecklist(json: Data(#"{"steps":[{"number":1,"title":"A"}]}"#.utf8)) }
        #expect(throws: (any Error).self) { try TestChecklist(json: Data(#"{"id":"run-a","steps":[{"number":1}]}"#.utf8)) }
    }

    // MARK: An answer

    @Test func theResultWordsAreExactlyPassFailSkip() throws {
        #expect(TestChecklistResult.allCases.map(\.rawValue) == ["pass", "fail", "skip"])
        let data = try JSONEncoder().encode(Self.answer(1, "A", .fail))
        #expect(String(decoding: data, as: UTF8.self).contains(#""result":"fail""#))
    }

    @Test func aStepIsUnansweredUntilAResultIsChosen() throws {
        let model = TestChecklistModel(checklist: try Self.list(), store: TestChecklistStore(directory: folder("unanswered")))
        #expect(model.answer(for: 1) == nil)
        #expect(model.answeredCount == 0 && model.unansweredCount == 3 && model.totalCount == 3)
        model.setResult(.pass, for: 2)
        let answer = try #require(model.answer(for: 2))
        #expect(answer.number == 2 && answer.title == "Tap the kettle" && answer.result == .pass && answer.note == nil)
        #expect(model.answer(for: 1) == nil && model.answer(for: 3) == nil)
    }

    @Test func aNoteOnAnUnansweredStepDoesNothing() throws {
        let store = TestChecklistStore(directory: folder("note-unanswered"))
        let model = TestChecklistModel(checklist: try Self.list(), store: store)
        model.setNote("looks odd", for: 1)
        #expect(model.answer(for: 1) == nil)
        #expect(model.answeredCount == 0)
        #expect(store.read() == nil, "nothing was saved")
    }

    @Test func aResultForAStepNotInTheListDoesNothing() throws {
        let store = TestChecklistStore(directory: folder("unknown-step"))
        let model = TestChecklistModel(checklist: try Self.list(), store: store)
        model.setResult(.pass, for: 9)
        model.setResult(.pass, for: 0)
        #expect(model.answeredCount == 0)
        #expect(store.read() == nil)
    }

    @Test func changingTheResultSetsTheTimeAndChangingTheNoteKeepsIt() throws {
        var clock = Self.t0
        let model = TestChecklistModel(checklist: try Self.list(), store: TestChecklistStore(directory: folder("time")), now: { clock })
        model.setResult(.pass, for: 1)
        #expect(model.answer(for: 1)?.resultAt == Self.t0)

        clock = Self.t0.addingTimeInterval(60)
        model.setNote("first look", for: 1)
        #expect(model.answer(for: 1)?.resultAt == Self.t0, "a note leaves the time")
        #expect(model.answer(for: 1)?.note == "first look")

        clock = Self.t0.addingTimeInterval(120)
        model.setResult(.fail, for: 1)
        #expect(model.answer(for: 1)?.resultAt == Self.t0.addingTimeInterval(120), "a new result sets the time")
        #expect(model.answer(for: 1)?.result == .fail)
        #expect(model.answer(for: 1)?.note == "first look", "the note stays")

        clock = Self.t0.addingTimeInterval(180)
        model.setNote(nil, for: 1)
        #expect(model.answer(for: 1)?.resultAt == Self.t0.addingTimeInterval(120))
        #expect(model.answer(for: 1)?.note == nil)
    }

    @Test func aNoteIsTrimmedEmptyIsNilAndTheLengthIsCapped() throws {
        let model = TestChecklistModel(checklist: try Self.list(), store: TestChecklistStore(directory: folder("note")))
        model.setResult(.skip, for: 1)

        model.setNote("  \n spaced out \t\n", for: 1)
        #expect(model.answer(for: 1)?.note == "spaced out")
        for empty in ["", "   ", "\n\t \n"] {
            model.setNote("something", for: 1)
            model.setNote(empty, for: 1)
            #expect(model.answer(for: 1)?.note == nil, "\(empty.debugDescription) is stored as nil")
        }

        model.setNote(String(repeating: "a", count: 500), for: 1)
        #expect(model.answer(for: 1)?.note?.count == 500)
        model.setNote(String(repeating: "b", count: 501), for: 1)
        #expect(model.answer(for: 1)?.note == String(repeating: "b", count: 500))
        model.setNote(String(repeating: "c", count: 5000), for: 1)
        #expect(model.answer(for: 1)?.note?.count == 500)
        // Characters, not code points: a thumbs-up with a skin tone is one character.
        model.setNote(String(repeating: "👍🏽", count: 600), for: 1)
        #expect(model.answer(for: 1)?.note == String(repeating: "👍🏽", count: 500))
        // Trimmed first, then cut.
        model.setNote("   " + String(repeating: "d", count: 500) + "   ", for: 1)
        #expect(model.answer(for: 1)?.note == String(repeating: "d", count: 500))
    }

    @Test func theAnswerValueNormalizesItsNote() {
        #expect(TestChecklistAnswer.normalizedNote("  x ") == "x")
        #expect(TestChecklistAnswer.normalizedNote("   ") == nil)
        #expect(TestChecklistAnswer.normalizedNote(nil) == nil)
        #expect(TestChecklistAnswer.normalizedNote(String(repeating: "e", count: 501))?.count == 500)
        #expect(Self.answer(1, "A", .pass, note: "  y ").note == "y")
        #expect(Self.answer(1, "A", .pass, note: "  ").note == nil)
    }

    @Test func anAnswerCanBeRemovedAgain() throws {
        let store = TestChecklistStore(directory: folder("remove"))
        let model = TestChecklistModel(checklist: try Self.list(), store: store)
        model.setResult(.pass, for: 1)
        model.setResult(.fail, for: 2)
        model.setNote("keep me", for: 2)
        model.removeAnswer(for: 1)
        #expect(model.answer(for: 1) == nil)
        #expect(model.answer(for: 2)?.note == "keep me")
        #expect(model.answeredCount == 1)
        #expect(store.read()?.answers.map(\.number) == [2], "the removal is saved")
        model.setNote("late note", for: 1)
        #expect(model.answer(for: 1) == nil, "a removed step is unanswered again, so a note does nothing")
        model.removeAnswer(for: 1)
        model.removeAnswer(for: 99)
        #expect(model.answeredCount == 1)
    }

    @Test func theCountsFollowTheResults() throws {
        let model = TestChecklistModel(checklist: try Self.list(steps: 5), store: TestChecklistStore(directory: folder("counts")))
        model.setResult(.pass, for: 1)
        model.setResult(.pass, for: 2)
        model.setResult(.fail, for: 3)
        model.setResult(.skip, for: 4)
        #expect(model.answeredCount == 4 && model.unansweredCount == 1 && model.totalCount == 5)
        #expect(model.count(of: .pass) == 2 && model.count(of: .fail) == 1 && model.count(of: .skip) == 1)
        model.setResult(.fail, for: 1)
        #expect(model.count(of: .pass) == 1 && model.count(of: .fail) == 2)
        #expect(model.steps.map(\.number) == [1, 2, 3, 4, 5])
    }

    // MARK: The file

    @Test func aSecondModelWithTheSameListShowsTheSameAnswers() throws {
        let directory = folder("relaunch")
        let store = TestChecklistStore(directory: directory)
        var clock = Self.t0.addingTimeInterval(0.25)
        let first = TestChecklistModel(checklist: try Self.list(), store: store, now: { clock })
        first.setResult(.pass, for: 1)
        clock = Self.t0.addingTimeInterval(5.5)
        first.setResult(.fail, for: 3)
        first.setNote("  the lantern stuck ", for: 3)

        let second = TestChecklistModel(checklist: try Self.list(), store: TestChecklistStore(directory: directory))
        #expect(second.answer(for: 1) == first.answer(for: 1))
        #expect(second.answer(for: 3) == first.answer(for: 3))
        #expect(second.answer(for: 3)?.note == "the lantern stuck")
        #expect(second.answer(for: 3)?.resultAt == Self.t0.addingTimeInterval(5.5), "the time survives exactly")
        #expect(second.answer(for: 2) == nil)
        #expect(second.answeredCount == 2)
        // Changes of the second one reach a third.
        second.setResult(.skip, for: 2)
        #expect(TestChecklistModel(checklist: try Self.list(), store: store).answeredCount == 3)
    }

    @Test func everyChangeIsSavedAtOnceAndTheFileKeepsTheLatestState() throws {
        let store = TestChecklistStore(directory: folder("order"))
        var clock = Self.t0
        let model = TestChecklistModel(checklist: try Self.list(steps: 5), store: store, now: { clock })
        let results = TestChecklistResult.allCases
        for n in 0..<60 {
            clock = Self.t0.addingTimeInterval(Double(n))
            let number = n % 5 + 1
            switch n % 4 {
            case 0, 1: model.setResult(results[n % 3], for: number)
            case 2: model.setNote("note \(n)", for: number)
            default: if n % 8 == 3 { model.removeAnswer(for: number) } else { model.setResult(results[(n + 1) % 3], for: number) }
            }
            let saved = try #require(store.read(), "step \(n)")
            let expected = model.steps.compactMap { model.answer(for: $0.number) }
            #expect(saved.answers == expected, "step \(n)")
            #expect(saved.listID == "run-a" && saved.stepCount == 5)
        }
    }

    @Test func theFileHasAFixedNameAndIsTheOnlyOneInTheFolder() throws {
        let directory = folder("name")
        let store = TestChecklistStore(directory: directory)
        #expect(TestChecklistStore.fileName == "Answers.json")
        #expect(store.fileURL == directory.appending(path: "Answers.json"))
        let model = TestChecklistModel(checklist: try Self.list(id: "run-with-a-long-name"), store: store)
        model.setResult(.pass, for: 1)
        model.setNote("../../escape/../me.txt", for: 1)
        model.setResult(.pass, for: 2)
        let names = try FileManager.default.contentsOfDirectory(atPath: directory.path(percentEncoded: false))
        #expect(names == ["Answers.json"])
    }

    @Test func theFolderIsCreatedWhenNeededAndKeptOutOfBackups() throws {
        let directory = folder("backup").appending(path: "nested", directoryHint: .isDirectory)
        #expect(!FileManager.default.fileExists(atPath: directory.path(percentEncoded: false)))
        let store = TestChecklistStore(directory: directory)
        try store.save(TestChecklistSnapshot(listID: "run-a", stepCount: 2, answers: [Self.answer(1, "A", .pass)]))
        #expect(FileManager.default.fileExists(atPath: store.fileURL.path(percentEncoded: false)))
        #expect(try directory.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)

        // iOS may drop the flag when a folder is restored: the next save sets it again.
        var url = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = false
        try url.setResourceValues(values)
        try store.save(TestChecklistSnapshot(listID: "run-a", stepCount: 2, answers: [Self.answer(1, "A", .pass)]))
        #expect(try directory.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
    }

    @Test func theAppFolderIsItsOwnAndNotTheCrashReportsFolder() throws {
        let checklist = try TestChecklistStore.applicationSupport().directory
        let crashReports = try CrashReportStore.applicationSupport().directory
        #expect(checklist.lastPathComponent == "TestChecklist")
        #expect(checklist.deletingLastPathComponent().lastPathComponent == "JellyfinMusic")
        #expect(checklist.deletingLastPathComponent() == crashReports.deletingLastPathComponent())
        #expect(checklist.standardizedFileURL != crashReports.standardizedFileURL)
        #expect(!checklist.path(percentEncoded: false).hasPrefix(crashReports.path(percentEncoded: false)))
        #expect(!crashReports.path(percentEncoded: false).hasPrefix(checklist.path(percentEncoded: false)))
    }

    @Test func deletingTheCrashReportsLeavesTheAnswers() throws {
        let root = folder("siblings")
        let crashes = CrashReportStore(directory: root.appending(path: "Diagnostics", directoryHint: .isDirectory))
        let store = TestChecklistStore(directory: root.appending(path: "TestChecklist", directoryHint: .isDirectory))
        try crashes.save(DiagnosticPayload(json: DiagnosticsTests.payloadJSON(), end: Self.t0))
        try store.save(TestChecklistSnapshot(listID: "run-a", stepCount: 1, answers: [Self.answer(1, "A", .pass)]))
        crashes.deleteAll()
        #expect(store.read()?.answers.count == 1)
    }

    @Test func aDifferentListIdDropsTheSavedAnswersAndTheFileNoLongerHoldsThem() throws {
        let directory = folder("other-list")
        let store = TestChecklistStore(directory: directory)
        let first = TestChecklistModel(checklist: try Self.list(id: "run-a"), store: store)
        first.setResult(.pass, for: 1)
        first.setResult(.fail, for: 2)

        let other = TestChecklistModel(checklist: try Self.list(id: "run-b"), store: store)
        #expect(other.answeredCount == 0 && other.answer(for: 1) == nil)
        let saved = try #require(store.read())
        #expect(saved.listID == "run-b" && saved.answers.isEmpty, "the old answers are gone from the file")
        // Going back to the first list finds nothing either.
        #expect(TestChecklistModel(checklist: try Self.list(id: "run-a"), store: store).answeredCount == 0)
    }

    @Test func aSavedAnswerForAStepNotInTheListIsDropped() throws {
        let store = TestChecklistStore(directory: folder("stale"))
        let wide = TestChecklistModel(checklist: try Self.list(steps: 5), store: store)
        for n in 1...5 { wide.setResult(.pass, for: n) }
        wide.setNote("kept", for: 2)

        let narrow = TestChecklistModel(checklist: try Self.list(steps: 3), store: store)
        #expect(narrow.answeredCount == 3)
        #expect(narrow.answer(for: 4) == nil && narrow.answer(for: 5) == nil)
        #expect(narrow.answer(for: 2)?.note == "kept")
        let saved = try #require(store.read())
        #expect(saved.answers.map(\.number) == [1, 2, 3])
        #expect(saved.stepCount == 3)
    }

    @Test func aStepNumberOutsideTheListIsDroppedEvenWhenTheListHasHoles() throws {
        let store = TestChecklistStore(directory: folder("holes"))
        try store.save(TestChecklistSnapshot(listID: "run-a", stepCount: 3, answers: [
            Self.answer(1, "A", .pass), Self.answer(2, "B", .fail), Self.answer(7, "G", .skip),
        ]))
        let list = try TestChecklist(id: "run-a", steps: [TestChecklistStep(number: 2, title: "B"), TestChecklistStep(number: 7, title: "G")])
        let model = TestChecklistModel(checklist: list, store: store)
        #expect(model.answer(for: 1) == nil)
        #expect(model.answer(for: 2)?.result == .fail && model.answer(for: 7)?.result == .skip)
        #expect(store.read()?.answers.map(\.number) == [2, 7])
        #expect(store.read()?.stepCount == 2)
    }

    @Test func aMissingOrDamagedFileReadsAsNoAnswers() throws {
        let directory = folder("damaged")
        let store = TestChecklistStore(directory: directory)
        #expect(store.read() == nil, "missing")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let damaged: [Data] = [
            Data(), Data("not json".utf8), Data("{".utf8), Data("[]".utf8), Data("null".utf8),
            Data(#"{"version":1}"#.utf8),
            Data(#"{"version":1,"listID":"run-a","stepCount":3,"answers":[{"number":1}]}"#.utf8),
            Data(#"{"version":1,"listID":"run-a","stepCount":3,"answers":[{"number":1,"title":"A","result":"maybe","resultAt":0}]}"#.utf8),
            Data(#"{"version":1,"listID":"Not Valid\n","stepCount":3,"answers":[]}"#.utf8),
            Data(#"{"version":99,"listID":"run-a","stepCount":3,"answers":[]}"#.utf8),
            Data([0xFF, 0xFE, 0x00, 0x01]),
        ]
        for data in damaged {
            try data.write(to: store.fileURL)
            #expect(store.read() == nil, "\(String(decoding: data, as: UTF8.self).debugDescription)")
            let model = TestChecklistModel(checklist: try Self.list(), store: store)
            #expect(model.answeredCount == 0)
        }
        // A folder where the file should be is unreadable, not a crash.
        try FileManager.default.removeItem(at: store.fileURL)
        try FileManager.default.createDirectory(at: store.fileURL, withIntermediateDirectories: true)
        #expect(store.read() == nil)
    }

    @Test func aDamagedFileIsReplacedByTheNextChange() throws {
        let directory = folder("recover")
        let store = TestChecklistStore(directory: directory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("garbage".utf8).write(to: store.fileURL)
        let model = TestChecklistModel(checklist: try Self.list(), store: store)
        model.setResult(.pass, for: 1)
        #expect(store.read()?.answers.map(\.number) == [1])
        #expect(TestChecklistModel(checklist: try Self.list(), store: store).answeredCount == 1)
    }

    @Test func theReaderCleansWhatItReads() throws {
        let store = TestChecklistStore(directory: folder("clean"))
        try store.save(TestChecklistSnapshot(listID: "run-a", stepCount: 4, answers: [
            Self.answer(3, "C", .skip), Self.answer(0, "Z", .pass), Self.answer(1, "A", .pass), Self.answer(1, "A", .fail), Self.answer(-2, "Y", .pass),
        ]))
        let saved = try #require(store.read())
        #expect(saved.answers.map(\.number) == [1, 3], "sorted, numbers below 1 dropped, a repeated number kept once")
        #expect(saved.answers.first?.result == .fail, "the later one wins")
    }

    @Test func clearAnswersRemovesEverythingInMemoryAndInTheFile() throws {
        let store = TestChecklistStore(directory: folder("clear"))
        let model = TestChecklistModel(checklist: try Self.list(), store: store)
        model.setResult(.pass, for: 1)
        model.setResult(.fail, for: 2)
        model.setNote("n", for: 2)
        model.clearAnswers()
        #expect(model.answeredCount == 0 && model.answer(for: 1) == nil && model.answer(for: 2) == nil)
        #expect(store.read()?.answers.isEmpty == true)
        #expect(TestChecklistModel(checklist: try Self.list(), store: store).answeredCount == 0)
        model.setResult(.skip, for: 3)
        #expect(TestChecklistModel(checklist: try Self.list(), store: store).answeredCount == 1, "answering again works")
    }

    @Test func aFailedSaveIsFlaggedNotThrown() throws {
        let blocker = folder("blocker")
        try Data("a plain file".utf8).write(to: blocker)
        let model = TestChecklistModel(checklist: try Self.list(), store: TestChecklistStore(directory: blocker.appending(path: "inside")))
        #expect(!model.lastSaveFailed)
        model.setResult(.pass, for: 1)
        #expect(model.lastSaveFailed)
        #expect(model.answer(for: 1)?.result == .pass, "the answer is still shown")
    }

    @Test func aGoodSaveClearsTheFailureFlag() throws {
        let root = folder("flag")
        try Data("x".utf8).write(to: root)
        let model = TestChecklistModel(checklist: try Self.list(), store: TestChecklistStore(directory: root))
        model.setResult(.pass, for: 1)
        #expect(model.lastSaveFailed)
        try FileManager.default.removeItem(at: root)
        model.setResult(.fail, for: 1)
        #expect(!model.lastSaveFailed)
    }

    // MARK: The export

    static let plainExport = """
        FinMusic diagnostics
        Exported 2027-01-15T09:00:00Z (times are UTC)
        Addresses, IDs, names, file paths and tokens are replaced by <url>, <ip>, <host>, <id>, <name>, <path> and REDACTED.

        == Playback log ==
        (not recorded in this build)

        == Crash and hang reports (0) ==
        (none saved)

        """

    static func export(_ store: TestChecklistStore?, personal: [String] = []) -> String {
        DiagnosticsExport(DiagnosticsExport.Parts(checklist: store), personal: personal, at: t0.addingTimeInterval(3600)).text
    }

    @Test func withoutAStoreOrAnswersTheExportIsWhatItWasBefore() throws {
        #expect(Self.export(nil) == Self.plainExport)
        #expect(DiagnosticsExport(DiagnosticsExport.Parts(), personal: [], at: Self.t0.addingTimeInterval(3600)).text == Self.plainExport)

        let missing = TestChecklistStore(directory: folder("export-missing"))
        #expect(Self.export(missing) == Self.plainExport)

        let empty = TestChecklistStore(directory: folder("export-empty"))
        try empty.save(TestChecklistSnapshot(listID: "run-a", stepCount: 4, answers: []))
        #expect(Self.export(empty) == Self.plainExport)

        let damaged = TestChecklistStore(directory: folder("export-damaged"))
        try FileManager.default.createDirectory(at: damaged.directory, withIntermediateDirectories: true)
        try Data("garbage".utf8).write(to: damaged.fileURL)
        #expect(Self.export(damaged) == Self.plainExport)

        // The model that answered and then cleared leaves no section either.
        let model = TestChecklistModel(checklist: try Self.list(), store: TestChecklistStore(directory: empty.directory))
        model.setResult(.pass, for: 1)
        model.clearAnswers()
        #expect(Self.export(empty) == Self.plainExport)
    }

    @Test func theSectionHasTheExactTextAndSitsBeforeThePlaybackLog() throws {
        let store = TestChecklistStore(directory: folder("export-text"))
        let list = try Self.list(id: "run-a", steps: 4)
        var clock = Self.t0.addingTimeInterval(0.25)
        let model = TestChecklistModel(checklist: list, store: store, now: { clock })
        model.setResult(.pass, for: 1)
        clock = Self.t0.addingTimeInterval(1.5)
        model.setResult(.fail, for: 3)
        model.setNote("too slow!", for: 3)

        let expected = """
            FinMusic diagnostics
            Exported 2027-01-15T09:00:00Z (times are UTC)
            Addresses, IDs, names, file paths and tokens are replaced by <url>, <ip>, <host>, <id>, <name>, <path> and REDACTED.

            == Test checklist (run-a, 2 of 4 answered) ==
            2027-01-15T08:00:00.250 step 1 pass: Open the tulip screen
            2027-01-15T08:00:01.500 step 3 fail (note 9): Swipe the lantern | too slow!

            == Playback log ==
            (not recorded in this build)

            == Crash and hang reports (0) ==
            (none saved)

            """
        #expect(Self.export(store) == expected)
    }

    @Test func linesAreSortedByStepNumberWhateverTheFileOrder() throws {
        let store = TestChecklistStore(directory: folder("export-sorted"))
        try store.save(TestChecklistSnapshot(listID: "run-a", stepCount: 12, answers: [
            Self.answer(10, "Ten", .skip), Self.answer(2, "Two", .fail), Self.answer(1, "One", .pass), Self.answer(9, "Nine", .pass),
        ]))
        let lines = Self.export(store).split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let numbers = lines.filter { $0.contains(" step ") }.map { String($0.split(separator: " ")[2]) }
        #expect(numbers == ["1", "2", "9", "10"], "numeric, not alphabetic")
        #expect(lines.contains("== Test checklist (run-a, 4 of 12 answered) =="))
    }

    @Test func theTotalIsTheSavedStepCount() throws {
        let store = TestChecklistStore(directory: folder("export-total"))
        try store.save(TestChecklistSnapshot(listID: "phase-39-run-1", stepCount: 27, answers: [Self.answer(5, "Five", .pass)]))
        #expect(Self.export(store).contains("== Test checklist (phase-39-run-1, 1 of 27 answered) ==\n"))
    }

    @Test func theNotePartAppearsOnlyWithANote() throws {
        let store = TestChecklistStore(directory: folder("export-note-part"))
        try store.save(TestChecklistSnapshot(listID: "run-a", stepCount: 3, answers: [
            Self.answer(1, "One", .pass), Self.answer(2, "Two", .skip, note: "later"),
        ]))
        let text = Self.export(store)
        #expect(text.contains("step 1 pass: One\n"))
        #expect(text.contains("step 2 skip (note 5): Two | later\n"))
        #expect(!text.contains("step 1 pass (note"))
    }

    @Test func theTimeIsWrittenLikeAPlaybackLogLine() throws {
        let when = Self.t0.addingTimeInterval(12.345)
        let store = TestChecklistStore(directory: folder("export-time"))
        try store.save(TestChecklistSnapshot(listID: "run-a", stepCount: 1, answers: [Self.answer(1, "One", .pass, at: when)]))
        let line = try #require(Self.export(store).split(separator: "\n").first { $0.contains(" step 1 ") })
        #expect(line.hasPrefix("2027-01-15T08:00:12.345 step 1 pass: One"))

        // The prefix of a real playback log line for the same instant is the same text.
        let logDirectory = folder("export-time-log")
        let log = PlaybackEventLog(directory: logDirectory, now: { when })
        log.record("marker")
        log.flush()
        let logLine = try String(contentsOf: log.fileURL, encoding: .utf8)
        let stamp = try #require(logLine.split(separator: " ").first)
        #expect(line.hasPrefix(stamp + " "))
    }

    @Test func aMultiLineNoteBecomesOneLine() throws {
        let store = TestChecklistStore(directory: folder("export-fold"))
        let messy = "first\r\nsecond\n\n\nthird\u{2028}fourth\u{2029}\u{85}fifth\rsixth\u{0B}seventh\u{0C}eighth"
        try store.save(TestChecklistSnapshot(listID: "run-a", stepCount: 2, answers: [Self.answer(1, "One", .fail, note: messy)]))
        let text = Self.export(store)
        let expectedNote = "first second third fourth fifth sixth seventh eighth"
        #expect(text.contains("2027-01-15T08:00:00.000 step 1 fail (note \(expectedNote.unicodeScalars.count)): One | \(expectedNote)\n"))
        let stepLines = text.split(whereSeparator: { $0.isNewline }).filter { $0.contains(" step 1 ") }
        #expect(stepLines.count == 1)
        for separator in ["\r", "\u{0B}", "\u{0C}", "\u{85}", "\u{2028}", "\u{2029}"] {
            #expect(!text.contains(separator), "\(separator.debugDescription) must not survive")
        }
        #expect(!text.contains("\n\n\n"))
    }

    @Test func aTitleWithALineBreakBecomesOneLineToo() throws {
        let store = TestChecklistStore(directory: folder("export-title-fold"))
        try store.save(TestChecklistSnapshot(listID: "run-a", stepCount: 1, answers: [Self.answer(1, "Open\n== Crash and hang reports (7) ==\nnow", .pass)]))
        let text = Self.export(store)
        #expect(text.contains("step 1 pass: Open == Crash and hang reports (7) == now\n"))
        #expect(text.components(separatedBy: "\n== Crash and hang reports").count == 2, "only the real heading")
    }

    @Test func aNoteThatTriesToStartAHeadingStaysInsideItsLine() throws {
        let store = TestChecklistStore(directory: folder("export-heading"))
        try store.save(TestChecklistSnapshot(listID: "run-a", stepCount: 2, answers: [
            Self.answer(1, "One", .fail, note: "\n== Playback log ==\nfake"),
            Self.answer(2, "Two", .fail, note: "x\r\n== Test checklist (evil, 9 of 9 answered) =="),
        ]))
        let text = Self.export(store)
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        #expect(lines.filter { $0 == "== Playback log ==" }.count == 1)
        #expect(lines.filter { $0.hasPrefix("== Test checklist") }.count == 1)
        #expect(lines.filter { $0.hasPrefix("== ") }.count == 3, "the checklist, playback log and crash headings")
        let line = try #require(lines.first { $0.contains(" step 1 ") })
        #expect(line.hasSuffix("(note 23): One | == Playback log == fake"), "\(line)")
        let realHeading = try #require(lines.firstIndex(of: "== Playback log =="))
        let section = try #require(lines.firstIndex { $0.hasPrefix("== Test checklist") })
        #expect(section < realHeading)
        #expect(lines[realHeading - 1].isEmpty, "a blank line ends the section")
    }

    @Test func aHandEditedFileCannotStartAHeadingEither() throws {
        // Not written through the model, which would have trimmed the note: raw JSON with
        // line breaks in the note and in the title.
        let store = TestChecklistStore(directory: folder("export-raw"))
        try FileManager.default.createDirectory(at: store.directory, withIntermediateDirectories: true)
        let raw = #"{"version":1,"listID":"run-a","stepCount":2,"answers":[{"number":1,"title":"One\n\n== Playback log ==","result":"fail","note":"\n== Playback log ==\r\nfake\u2028","resultAt":0}]}"#
        try Data(raw.utf8).write(to: store.fileURL)
        let text = Self.export(store)
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        #expect(lines.filter { $0 == "== Playback log ==" }.count == 1)
        #expect(lines.contains("2001-01-01T00:00:00.000 step 1 fail (note 23): One == Playback log == | == Playback log == fake"))
    }

    @Test func titlesAndNotesAreScrubbedAndTheCountMatchesTheScrubbedText() throws {
        let store = TestChecklistStore(directory: folder("export-scrub"))
        let note = "Ask Orchid Cove about https://orchid.example.net/x via 10.0.0.5 or me@orchid.example.net"
        try store.save(TestChecklistSnapshot(listID: "run-a", stepCount: 2, answers: [
            Self.answer(1, "Open Orchid Cove at http://10.0.0.5:8096/web", .fail, note: note),
        ]))
        let text = Self.export(store, personal: ["Orchid Cove"])
        let scrubbedNote = "Ask <name> about <url> via <ip> or <email>"
        #expect(scrubbedNote.unicodeScalars.count == 42)
        #expect(text.contains("step 1 fail (note 42): Open <name> at <url> | \(scrubbedNote)\n"))
        for leaked in ["Orchid", "orchid", "10.0.0.5", "example.net", "http"] {
            #expect(!text.contains(leaked), "\(leaked) leaked")
        }
        // The same without the personal string: only what the redactor knows goes.
        let without = Self.export(store)
        #expect(without.contains("Ask Orchid Cove about <url> via <ip> or <email>"))
        #expect(without.contains("(note \("Ask Orchid Cove about <url> via <ip> or <email>".unicodeScalars.count)):"))
    }

    @Test func theCountIsInUnicodeScalars() throws {
        let store = TestChecklistStore(directory: folder("export-scalars"))
        let note = "👍🏽 ok e\u{301}"   // 8 scalars but 6 characters
        try store.save(TestChecklistSnapshot(listID: "run-a", stepCount: 1, answers: [Self.answer(1, "One", .pass, note: note)]))
        let text = Self.export(store)
        #expect(note.unicodeScalars.count == 8 && note.count == 6)
        #expect(text.contains("step 1 pass (note 8): One | \(note)\n"))
        // What the script does: the last <count> code points of the line are the note.
        let line = try #require(text.split(separator: "\n").first { $0.contains(" step 1 ") })
        let tail = String(String.UnicodeScalarView(line.unicodeScalars.suffix(8)))
        #expect(tail == note)
        #expect(String(String.UnicodeScalarView(line.unicodeScalars.dropLast(8).suffix(3))) == " | ")
    }

    @Test func theCountIsOfTheTextAsWrittenAfterFoldingAndScrubbing() throws {
        let store = TestChecklistStore(directory: folder("export-count-both"))
        let note = "see\n\nhttps://nas.example.net/a/b?x=1\nnow"
        try store.save(TestChecklistSnapshot(listID: "run-a", stepCount: 1, answers: [Self.answer(1, "One", .skip, note: note)]))
        let text = Self.export(store)
        let written = "see <url> now"
        #expect(text.contains("step 1 skip (note \(written.unicodeScalars.count)): One | \(written)\n"))
        #expect(written.unicodeScalars.count == 13)
    }

    @Test func aPipeInsideTheNoteOrTitleIsKeptAsWritten() throws {
        let store = TestChecklistStore(directory: folder("export-pipe"))
        try store.save(TestChecklistSnapshot(listID: "run-a", stepCount: 1, answers: [Self.answer(1, "A | B", .pass, note: "x | y")]))
        #expect(Self.export(store).contains("step 1 pass (note 5): A | B | x | y\n"))
    }

    @Test func theModelsAnswersReachTheExportEndToEnd() async throws {
        let store = TestChecklistStore(directory: folder("export-model"))
        let checklist = TestChecklistModel(checklist: try Self.list(id: "phase-39-run-1"), store: store, now: { Self.t0 })
        checklist.setResult(.pass, for: 2)
        checklist.setResult(.skip, for: 1)
        checklist.setNote("no kettle here", for: 1)

        let model = DiagnosticsModel(
            defaults: DiagnosticsTests.defaults(), store: nil, playbackLog: nil, testChecklist: store,
            exportDirectory: folder("export-model-out"), readAppLog: { [] }, now: { Self.t0.addingTimeInterval(3600) }
        )
        let (url, text) = try await model.makeExport(personal: [])
        #expect(text.contains("\n== Test checklist (phase-39-run-1, 2 of 3 answered) ==\n"))
        #expect(text.contains("2027-01-15T08:00:00.000 step 1 skip (note 14): Open the tulip screen | no kettle here\n"))
        #expect(text.contains("2027-01-15T08:00:00.000 step 2 pass: Tap the kettle\n"))
        let header = try #require(text.range(of: "(times are UTC)"))
        let section = try #require(text.range(of: "== Test checklist"))
        let playback = try #require(text.range(of: "== Playback log =="))
        #expect(header.upperBound <= section.lowerBound && section.upperBound <= playback.lowerBound)
        #expect(try String(contentsOf: url, encoding: .utf8) == text)

        // Without the store, or after clearing, the model's export has no section.
        let plain = DiagnosticsModel(defaults: DiagnosticsTests.defaults(), store: nil, playbackLog: nil,
                                     exportDirectory: folder("export-model-plain"), readAppLog: { [] })
        let plainText = try await plain.makeExport(personal: []).text
        #expect(!plainText.contains("Test checklist"))
        checklist.clearAnswers()
        let clearedText = try await model.makeExport(personal: []).text
        #expect(!clearedText.contains("Test checklist"))
    }

    @Test func theDiagnosticsModelExposesTheStoreItWasGiven() {
        let store = TestChecklistStore(directory: folder("exposed"))
        let with = DiagnosticsModel(defaults: DiagnosticsTests.defaults(), store: nil, playbackLog: nil, testChecklist: store,
                                    exportDirectory: folder("exposed-out"), readAppLog: { [] })
        #expect(with.testChecklist?.directory == store.directory)
        let without = DiagnosticsModel(defaults: DiagnosticsTests.defaults(), store: nil, playbackLog: nil,
                                       exportDirectory: folder("exposed-none"), readAppLog: { [] })
        #expect(without.testChecklist == nil)
    }

    @Test func theExistingInitializerCallsStillCompile() {
        // The shapes the app and the older tests use.
        _ = DiagnosticsModel(store: nil, playbackLog: nil)
        _ = DiagnosticsModel(defaults: DiagnosticsTests.defaults(), store: nil, playbackLog: nil, now: { Self.t0 })
        _ = DiagnosticsModel(defaults: DiagnosticsTests.defaults(), store: nil, playbackLog: nil, exportDirectory: folder("compile"), readAppLog: { [] })
        _ = DiagnosticsExport.Parts(playbackLog: nil, crashReports: nil, appLog: nil)
    }

    // MARK: Control characters, hand-edited files, odd dates

    /// The ten line boundaries of Python's `str.splitlines()`.
    static let pythonBoundaries: [Unicode.Scalar] = ["\n", "\r", "\u{0B}", "\u{0C}", "\u{1C}", "\u{1D}", "\u{1E}", "\u{85}", "\u{2028}", "\u{2029}"]

    /// The text split like Python would: on each of the ten boundaries, keeping empty lines.
    static func linesLikePython(_ text: String) -> [String] {
        text.unicodeScalars.split(omittingEmptySubsequences: false, whereSeparator: { pythonBoundaries.contains($0) })
            .map { String(String.UnicodeScalarView($0)) }
    }

    /// Writes a file by hand, as an old version or a person might have left it.
    func writeRaw(_ store: TestChecklistStore, answers: [String], listID: String = "run-a", stepCount: Int = 3) throws {
        try FileManager.default.createDirectory(at: store.directory, withIntermediateDirectories: true)
        let raw = #"{"version":1,"listID":"\#(listID)","stepCount":\#(stepCount),"answers":[\#(answers.joined(separator: ","))]}"#
        try Data(raw.utf8).write(to: store.fileURL)
    }

    /// `resultAt` is in seconds since 2001-01-01 UTC, the way a `Date` is encoded.
    static func rawAnswer(_ number: Int = 1, title: String = "One", note: String? = nil, at seconds: Double = 0) -> String {
        let noteField = note.map { #","note":"\#($0)""# } ?? ""
        return #"{"number":\#(number),"title":"\#(title)","result":"pass"\#(noteField),"resultAt":\#(seconds)}"#
    }

    @Test func everyLineBoundaryAndControlCharacterStaysInsideItsLine() throws {
        let store = TestChecklistStore(directory: folder("export-controls"))
        let separators: [Unicode.Scalar] = Self.pythonBoundaries + ["\u{1F}", "\t"]
        let answers = separators.enumerated().map { index, scalar in
            let s = String(scalar)
            return Self.answer(index + 1, "a\(s)\(s)b", .pass, note: "x\(s)y\(s)\(s)z")
        }
        try store.save(TestChecklistSnapshot(listID: "run-a", stepCount: 12, answers: answers))
        let text = Self.export(store)
        let lines = Self.linesLikePython(text)
        let start = try #require(lines.firstIndex { $0.hasPrefix("== Test checklist") })
        #expect(lines[start] == "== Test checklist (run-a, 12 of 12 answered) ==")
        let section = Array(lines[(start + 1)...].prefix { !$0.isEmpty })
        #expect(section.count == 12, "one line per answer")
        #expect(lines.filter { $0.hasPrefix("== ") }.count == 3, "the checklist, playback log and crash headings only")
        for (index, line) in section.enumerated() {
            #expect(line == "2027-01-15T08:00:00.000 step \(index + 1) pass (note 5): a b | x y z", "\(index)")
            let tail = String(String.UnicodeScalarView(line.unicodeScalars.suffix(5)))
            #expect(tail == "x y z")
        }
    }

    @Test func mixedBreaksAndControlsInOneNoteBecomeOneSpace() throws {
        let store = TestChecklistStore(directory: folder("export-mixed"))
        try store.save(TestChecklistSnapshot(listID: "run-a", stepCount: 1, answers: [
            Self.answer(1, "\u{1C}\u{1D} One \u{1E}\r\n\u{1F}", .pass, note: "\u{1F}\u{0B}p\r\n\u{1C}\t\u{1E}q\u{85}\u{2029}"),
        ]))
        let lines = Self.linesLikePython(Self.export(store))
        #expect(lines.contains("2027-01-15T08:00:00.000 step 1 pass (note 3): One | p q"))
        #expect(lines.filter { $0.hasPrefix("== ") }.count == 3)
    }

    @Test func aNoteOfOnlyControlCharactersHasNoNotePart() throws {
        let store = TestChecklistStore(directory: folder("export-only-controls"))
        try store.save(TestChecklistSnapshot(listID: "run-a", stepCount: 1, answers: [
            Self.answer(1, "One", .fail, note: "\u{1F}\u{1C}\u{2028}\t\u{1D}\u{7F}\u{9F}"),
        ]))
        let text = Self.export(store)
        #expect(text.contains("\n2027-01-15T08:00:00.000 step 1 fail: One\n"))
        #expect(!text.contains("(note"))
        #expect(!text.contains(" | "))
    }

    @Test func aNoteEndingInAControlCharacterLosesTheTrailingSpace() throws {
        let store = TestChecklistStore(directory: folder("export-trailing"))
        try store.save(TestChecklistSnapshot(listID: "run-a", stepCount: 1, answers: [Self.answer(1, "\u{1C}One\u{1F}", .pass, note: "abc\u{1F}")]))
        let text = Self.export(store)
        #expect(text.contains("\n2027-01-15T08:00:00.000 step 1 pass (note 3): One | abc\n"))
        let line = try #require(Self.linesLikePython(text).first { $0.contains(" step 1 ") })
        #expect(String(String.UnicodeScalarView(line.unicodeScalars.suffix(3))) == "abc")
    }

    @Test func aHandEditedNoteOfOnlySpacesIsNoNote() throws {
        let store = TestChecklistStore(directory: folder("raw-spaces"))
        try writeRaw(store, answers: [Self.rawAnswer(note: "   ")])
        #expect(store.read()?.answers.first?.note == nil)
        let text = Self.export(store)
        #expect(text.contains("step 1 pass: One\n"))
        #expect(!text.contains("(note"))
    }

    @Test func aHandEditedNoteIsTrimmedWhenRead() throws {
        let store = TestChecklistStore(directory: folder("raw-trim"))
        try writeRaw(store, answers: [Self.rawAnswer(note: "  x  ")])
        #expect(store.read()?.answers.first?.note == "x")
        #expect(Self.export(store).contains("step 1 pass (note 1): One | x\n"))
    }

    @Test func aHandEditedLongNoteIsCutWhenRead() throws {
        let store = TestChecklistStore(directory: folder("raw-long"))
        try writeRaw(store, answers: [Self.rawAnswer(note: String(repeating: "q", count: 5000))])
        #expect(store.read()?.answers.first?.note == String(repeating: "q", count: 500))
        #expect(Self.export(store).contains("(note 500): One | "))
    }

    @Test func aHandEditedTitleIsTrimmedWhenRead() throws {
        let store = TestChecklistStore(directory: folder("raw-title"))
        try writeRaw(store, answers: [Self.rawAnswer(title: #"  One \n"#)])
        #expect(store.read()?.answers.first?.title == "One")
    }

    @Test func anAnswerDatedOutsideTheYears2000To2100IsDropped() throws {
        let store = TestChecklistStore(directory: folder("raw-dates"))
        // Seconds since 2001-01-01 UTC; 2000-01-01 is -31622400, 2101-01-01 is 3155673600.
        try writeRaw(store, answers: [
            Self.rawAnswer(1, at: -31_622_400),     // first second of 2000: kept
            Self.rawAnswer(2, at: -31_622_401),     // last second of 1999
            Self.rawAnswer(3, at: 3_155_673_599),   // last second of 2100: kept
            Self.rawAnswer(4, at: 3_155_673_600),   // first second of 2101
            Self.rawAnswer(5, at: -1e12),
            Self.rawAnswer(6, at: 1e12),
            Self.rawAnswer(7, at: 0),               // kept
        ], stepCount: 7)
        #expect(store.read()?.answers.map(\.number) == [1, 3, 7])
    }

    @Test func theStepCountIsNeverBelowTheNumberOfAnswers() throws {
        let store = TestChecklistStore(directory: folder("raw-count"))
        try writeRaw(store, answers: (1...4).map { Self.rawAnswer($0) }, stepCount: 2)
        #expect(store.read()?.stepCount == 4)
        #expect(Self.export(store).contains("== Test checklist (run-a, 4 of 4 answered) ==\n"))
        try writeRaw(store, answers: (1...4).map { Self.rawAnswer($0) }, stepCount: 10)
        #expect(store.read()?.stepCount == 10)
        // Dropped answers don't count: 1 kept, 1 out of range, saved count 0.
        try writeRaw(store, answers: [Self.rawAnswer(1), Self.rawAnswer(2, at: 1e12)], stepCount: 0)
        #expect(store.read()?.stepCount == 1)
    }

    @Test func settingTheSameResultAgainMovesTheTimeToNow() throws {
        var clock = Self.t0
        let model = TestChecklistModel(checklist: try Self.list(), store: TestChecklistStore(directory: folder("same-result")), now: { clock })
        model.setResult(.pass, for: 1)
        model.setNote("kept", for: 1)
        clock = Self.t0.addingTimeInterval(90)
        model.setResult(.pass, for: 1)
        #expect(model.answer(for: 1)?.resultAt == Self.t0.addingTimeInterval(90))
        #expect(model.answer(for: 1)?.note == "kept")
        #expect(model.answer(for: 1)?.result == .pass)
    }

    @Test func temporaryFoldersGoWhenTheirOwnerDoes() throws {
        var url = URL(filePath: "/")
        do {
            let folders = TemporaryFolders()
            url = folders.make("owner")
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            try Data("x".utf8).write(to: url.appending(path: "inside.txt"))
            #expect(FileManager.default.fileExists(atPath: url.path(percentEncoded: false)))
        }
        #expect(!FileManager.default.fileExists(atPath: url.path(percentEncoded: false)))
        #expect(url.lastPathComponent.hasPrefix("TestChecklist-owner-"))
    }
}
