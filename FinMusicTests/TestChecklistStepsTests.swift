#if DEBUG
import Foundation
import JellyfinMusicCore
import Testing
@testable import FinMusic

/// The list built into Debug builds (`TestChecklistSteps`) is rewritten for every iPhone run,
/// so these checks only guard its shape, never its content.
@Suite("Built-in test checklist")
@MainActor
struct TestChecklistStepsTests {
    @Test func theBuiltInListDecodesWithNumberedSteps() throws {
        let list = try TestChecklistSteps.decoded().get()
        #expect(TestChecklist.isValidID(list.id))
        #expect(list.steps.count >= 2)
        let numbers = list.steps.map(\.number)
        #expect(numbers == Array(1...list.steps.count), "numbers run 1 to n without gaps")
        for step in list.steps {
            #expect(!step.title.isEmpty)
            #expect(step.title.count <= 80, "step \(step.number) is too long for a one-hand screen")
        }
    }
}
#endif
