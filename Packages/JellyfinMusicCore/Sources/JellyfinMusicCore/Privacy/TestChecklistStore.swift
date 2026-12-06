import Foundation

/// What the answers file holds: the list it belongs to, how many steps that list had, and
/// the answers (sorted by step number when read).
public struct TestChecklistSnapshot: Sendable, Equatable {
    public let listID: String
    public let stepCount: Int
    public let answers: [TestChecklistAnswer]

    public init(listID: String, stepCount: Int, answers: [TestChecklistAnswer]) {
        self.listID = listID
        self.stepCount = stepCount
        self.answers = answers
    }
}

/// The answers of the test checklist in one small file, `<directory>/Answers.json`: a fixed
/// name, so nothing from the list or the user ever becomes a file name. Written atomically
/// with the usual file protection; the folder is kept out of backups.
///
/// The app's folder is `<Application Support>/JellyfinMusic/TestChecklist/`, a sibling of the
/// crash reports' `Diagnostics/` folder, which `CrashReportStore.deleteAll()` removes whole.
public struct TestChecklistStore: Sendable {
    public static let fileName = "Answers.json"
    static let currentVersion = 1

    public let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    /// `<Application Support>/JellyfinMusic/TestChecklist`.
    public static func applicationSupport() throws -> TestChecklistStore {
        TestChecklistStore(directory: try AppDirectories.applicationSupport().appending(path: "TestChecklist", directoryHint: .isDirectory))
    }

    public var fileURL: URL { directory.appending(path: Self.fileName) }

    private struct OnDisk: Codable {
        var version: Int
        var listID: String
        var stepCount: Int
        var answers: [TestChecklistAnswer]
    }

    /// Creates the folder if needed, keeps it out of backups (set again at every save: iOS
    /// may drop the flag on a restore), and replaces the file.
    public func save(_ snapshot: TestChecklistSnapshot) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try AppDirectories.excludeFromBackup(directory)
        let file = OnDisk(version: Self.currentVersion, listID: snapshot.listID, stepCount: snapshot.stepCount, answers: snapshot.answers)
        try AppDirectories.writeProtected(JSONEncoder().encode(file), to: fileURL)
    }

    /// The years 2000 to 2100 (UTC), as seconds since 1970: an answer dated outside is damage.
    private static let plausibleTimes: Range<Double> = 946_684_800..<4_133_980_800

    /// What is saved, or nil when the file is missing, unreadable, from a newer version or
    /// damaged (the checklist then starts with no answers). Every answer is normalized like a
    /// new one (title and note trimmed, an empty note nil, a note cut to 500 characters).
    /// Answers with a number below 1 or a time outside the years 2000 to 2100 are dropped, a
    /// repeated number keeps the later answer, and the rest is sorted by number. The step
    /// count is at least the number of answers.
    public func read() -> TestChecklistSnapshot? {
        guard let data = try? Data(contentsOf: fileURL),
              let file = try? JSONDecoder().decode(OnDisk.self, from: data),
              file.version <= Self.currentVersion,
              TestChecklist.isValidID(file.listID),
              file.stepCount >= 0
        else { return nil }
        var byNumber: [Int: TestChecklistAnswer] = [:]
        for stored in file.answers where stored.number >= 1 && Self.plausibleTimes.contains(stored.resultAt.timeIntervalSince1970) {
            byNumber[stored.number] = TestChecklistAnswer(
                number: stored.number, title: stored.title, result: stored.result, note: stored.note, resultAt: stored.resultAt
            )
        }
        let answers = byNumber.values.sorted { $0.number < $1.number }
        return TestChecklistSnapshot(listID: file.listID, stepCount: max(file.stepCount, answers.count), answers: answers)
    }
}
