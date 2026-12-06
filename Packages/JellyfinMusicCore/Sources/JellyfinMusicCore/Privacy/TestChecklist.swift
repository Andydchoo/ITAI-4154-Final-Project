import Foundation

/// What the user marks on one step of the test checklist.
public enum TestChecklistResult: String, Codable, Sendable, CaseIterable {
    case pass, fail, skip
}

public struct TestChecklistStep: Sendable, Equatable, Codable {
    public let number: Int
    public let title: String

    public init(number: Int, title: String) {
        self.number = number
        self.title = title
    }
}

/// The numbered steps of one test run, read from a JSON file the developer prepares:
/// `{ "id": "phase-39-run-1", "steps": [ { "number": 1, "title": "…" } ] }`.
/// The id names the run (lower-case letters, digits and hyphens, 1 to 40 characters);
/// answers saved for another id are dropped. Steps are kept sorted by number.
public struct TestChecklist: Sendable, Equatable, Decodable {
    public enum Invalid: Error, Equatable, Sendable {
        case badID
        case noSteps
        case numberBelowOne(Int)
        case duplicateNumber(Int)
        case emptyTitle(Int)
    }

    public let id: String
    /// Sorted by number; titles trimmed.
    public let steps: [TestChecklistStep]

    /// Throws `Invalid` for an id outside `^[a-z0-9-]{1,40}$`, no steps, a number below 1 or
    /// repeated, or a title that is empty after trimming.
    public init(id: String, steps: [TestChecklistStep]) throws {
        guard Self.isValidID(id) else { throw Invalid.badID }
        guard !steps.isEmpty else { throw Invalid.noSteps }
        var seen = Set<Int>()
        var kept: [TestChecklistStep] = []
        for step in steps {
            guard step.number >= 1 else { throw Invalid.numberBelowOne(step.number) }
            guard seen.insert(step.number).inserted else { throw Invalid.duplicateNumber(step.number) }
            let title = step.title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { throw Invalid.emptyTitle(step.number) }
            kept.append(TestChecklistStep(number: step.number, title: title))
        }
        self.id = id
        self.steps = kept.sorted { $0.number < $1.number }
    }

    /// Decodes the JSON file's bytes; throws on bad JSON or any `Invalid` reason.
    public init(json: Data) throws {
        self = try JSONDecoder().decode(TestChecklist.self, from: json)
    }

    public init(from decoder: any Decoder) throws {
        struct Raw: Decodable {
            let id: String
            let steps: [TestChecklistStep]
        }
        let raw = try Raw(from: decoder)
        try self.init(id: raw.id, steps: raw.steps)
    }

    /// `^[a-z0-9-]{1,40}$`, checked by hand: a regular expression's `$` also matches before
    /// a final line break.
    public static func isValidID(_ id: String) -> Bool {
        let bytes = id.utf8
        return (1...40).contains(bytes.count) && bytes.allSatisfy {
            ($0 >= UInt8(ascii: "a") && $0 <= UInt8(ascii: "z")) || ($0 >= UInt8(ascii: "0") && $0 <= UInt8(ascii: "9")) || $0 == UInt8(ascii: "-")
        }
    }

    public func step(number: Int) -> TestChecklistStep? {
        steps.first { $0.number == number }
    }
}

/// One answered step. It exists only once a result is chosen; the title is copied from the
/// step when it is answered, so the export reads on its own.
public struct TestChecklistAnswer: Sendable, Codable, Equatable {
    public static let maxNoteLength = 500

    public let number: Int
    /// Trimmed.
    public let title: String
    public let result: TestChecklistResult
    /// Trimmed, never empty, at most `maxNoteLength` characters.
    public let note: String?
    /// When the result was last set (a change of the note leaves it).
    public let resultAt: Date

    public init(number: Int, title: String, result: TestChecklistResult, note: String? = nil, resultAt: Date) {
        self.number = number
        self.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        self.result = result
        self.note = Self.normalizedNote(note)
        self.resultAt = resultAt
    }

    /// Trimmed; nil when empty; cut to `maxNoteLength` characters.
    public static func normalizedNote(_ note: String?) -> String? {
        guard let note else { return nil }
        let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return String(trimmed.prefix(maxNoteLength))
    }
}
