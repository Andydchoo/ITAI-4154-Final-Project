import Foundation

extension TestChecklistSnapshot {
    /// The checklist's section of the diagnostics export, or nil without an answer. A script
    /// outside the app reads it, so the format is fixed:
    ///
    ///     == Test checklist (<list id>, <answered> of <total> answered) ==
    ///     <time> step <n> <pass|fail|skip>: <title>
    ///     <time> step <n> <pass|fail|skip> (note <count>): <title> | <note>
    ///
    /// With no note, or a note that is empty once written, the line has no note part.
    /// One line per answer, in the snapshot's order (`TestChecklistStore.read()` sorts by
    /// step number), then a blank line. `<time>` is written like a playback log line. Title
    /// and note have every control character folded to one space, then go through `Redactor.scrub`;
    /// `<count>` is the number of Unicode scalars of the note as written on the line, which
    /// is its last part.
    func exportSection(personal: [String]) -> String? {
        guard !answers.isEmpty else { return nil }
        var out = "\n== Test checklist (\(listID), \(answers.count) of \(stepCount) answered) ==\n"
        for answer in answers {
            let time = answer.resultAt.formatted(.iso8601.year().month().day().time(includingFractionalSeconds: true))
            let title = Self.oneLineScrubbed(answer.title, personal: personal)
            out += "\(time) step \(answer.number) \(answer.result.rawValue)"
            let note = answer.note.map { Self.oneLineScrubbed($0, personal: personal) } ?? ""
            if note.isEmpty {
                out += ": \(title)\n"
            } else {
                out += " (note \(note.unicodeScalars.count)): \(title) | \(note)\n"
            }
        }
        return out
    }

    /// Every run of control characters (category Cc, tab included) and of U+2028 and U+2029
    /// becomes one space, so an answer stays one line for any way of splitting lines (Python's
    /// `splitlines()` also breaks at U+001C to U+001E); then the usual scrub; then leading and
    /// trailing spaces go.
    static func oneLineScrubbed(_ text: String, personal: [String]) -> String {
        var folded = String.UnicodeScalarView()
        var inRun = false
        for scalar in text.unicodeScalars {
            if scalar.properties.generalCategory == .control || scalar == "\u{2028}" || scalar == "\u{2029}" {
                if !inRun { folded.append(" ") }
                inRun = true
            } else {
                folded.append(scalar)
                inRun = false
            }
        }
        let scrubbed = Redactor.scrub(String(folded), personal: personal)
        return scrubbed.trimmingCharacters(in: CharacterSet(charactersIn: " "))
    }
}
