#if DEBUG
import Foundation
import JellyfinMusicCore

/// The list of the current iPhone test run (Debug builds only). Edit the JSON below for each
/// run: a new `id` per run (lower-case letters, digits and hyphens, at most 40), steps
/// numbered from 1. Answers saved for another id are dropped when the screen opens.
enum TestChecklistSteps {
    static let json = """
    {
      "id": "phase-39-run-1",
      "steps": [
        { "number": 1, "title": "The checklist opens and lists these steps" },
        { "number": 2, "title": "A tap near the edge of the grey note box brings up the keyboard" },
        { "number": 3, "title": "A note stays when Fail is changed to Pass" },
        { "number": 4, "title": "Answers are still there after closing and reopening FinMusic" },
        { "number": 5, "title": "Diagnostics shows the Test checklist section at the top" },
        { "number": 6, "title": "Share the Diagnostics file as before" },
        { "number": 7, "title": "VoiceOver reads a button as Pass, step 2, and says when it is selected" }
      ]
    }
    """

    /// The decoded list, or the reason it could not be read.
    static func decoded() -> Result<TestChecklist, any Error> {
        Result { try TestChecklist(json: Data(json.utf8)) }
    }
}
#endif
