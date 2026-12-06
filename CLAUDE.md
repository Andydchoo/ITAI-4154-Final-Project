# JellyfinMusic — always-on Claude Code project instructions

You are implementing a native SwiftUI iOS Jellyfin music client on a Mac. **Never try to implement the entire product at once.**

## Session startup

1. Read `docs/WORKFLOW.md` and `docs/PROGRESS.md` first.
2. Read `docs/ROADMAP.md` and the **current** `phases/NN-*.md` file; consult `docs/PRODUCT_REQUIREMENTS.md` and `docs/ARCHITECTURE.md` for details.
3. Inspect the actual code, Git status, installed Xcode and relevant toolchain before editing.
4. Resolve apparent conflicts in documents before proceeding; the user-approved product requirements take precedence over speculative implementation notes.

## Scope and engineering

- Implement **only the current phase**; finish narrowly scoped increments and verify them.
- Use Swift, SwiftUI, async/await, Apple frameworks, and testable boundaries. Keep code simple; don't invent Jellyfin endpoints, SDK interfaces, build results, or platform entitlements.
- Validate the installed official Jellyfin Swift SDK and server capabilities before relying on undocumented methods. Keep an adapter boundary so SDK choices can change.
- Protect secrets with Keychain, never hardcode tokens, avoid global ATS exceptions, verify alternate endpoints belong to the configured server.
- Do not make destructive changes to the real Jellyfin library or homelab configuration without specific user approval.
- Use realistic mocks for automation and a test account for non-read-only live integration checks when available.
- When a task is blocked, record **BLOCKED** and the evidence; never silently skip acceptance requirements.

## Mandatory engineering rules (details in `docs/ARCHITECTURE.md` and `docs/WORKFLOW.md`)

- **Project files:** the app target uses Xcode synchronized folders; put logic in the local package `Packages/JellyfinMusicCore`. Never hand-edit `project.pbxproj`. Target, capability or package-reference changes are a GUI step for the user. Give exact instructions.
- **Concurrency:** Swift 6 language mode. `@MainActor` for UI models and the playback coordinator. `actor` only for services that own shared mutable state. `Sendable` structs for stateless clients. Re-check state after every `await` inside an actor.
- **Secrets:** never read, print or commit `.env*`, `*.local.xcconfig`, `Config/Local.xcconfig`, signing files or tokens. Live test credentials come only from environment variables (`TEST_RUNNER_`-prefixed for `xcodebuild`). Tests skip when they are missing. Never ask the user to paste credentials into chat.
- **Logging:** every logged URL, header or request body goes through the shared redactor from Phase 02 onward. Never log tokens, passwords or `api_key` values.
- **Build output:** run `xcodebuild` with `-quiet` (or `| xcbeautify` with `set -o pipefail`), preferably through `scripts/*.sh`. Don't dump full build logs into the session.
- **Storage:** persist only paths relative to a known base directory. Never build file names from server-provided strings.
- **Approval checkpoint:** when a phase becomes `APPROVED`, commit the PROGRESS/HANDOFF updates and create the annotated tag `phase-NN-approved`. Never push without asking.

## End-of-phase gate (mandatory)

- Run the relevant build and tests; report the **exact commands, actual results, or why unavailable**.
- Update `docs/PROGRESS.md` with changed files, evidence, decisions, remaining issues, and manual validation steps.
- Mark `AWAITING_USER_VALIDATION`, then **stop and ask for approval**. Automated green does not mean user approval.
- After the user explicitly approves: mark `APPROVED`, inspect the next phase, and generate a self-contained copy-ready next-session prompt in `docs/HANDOFF.md` and your final reply. **Do not execute that next phase.**
- Keep `docs/ARCHITECTURE.md` current as decisions become verified.
- Never overwrite evidence or pretend a skipped manual test passed.

Read `docs/WORKFLOW.md` for the full approval state machine and handoff format.
