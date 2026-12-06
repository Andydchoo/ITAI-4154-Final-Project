# JellyfinMusic — Claude Code Development Kit

This is a **planning/documentation starter kit**, not an Xcode application. Install Xcode on the M1 Mac first, then use Claude Code from the project root to create and test the app.

## Quick start

1. Extract the ZIP and open Terminal on the Mac.
2. Put the extracted contents in a folder named `JellyfinMusic`. If a project already exists, **review changes and merge carefully rather than overwriting existing files**.
3. Run `cd /path/to/JellyfinMusic` and then `claude`.
4. Paste the text in `START_HERE.md`. Claude Code reads `CLAUDE.md` automatically from the project root, and the startup prompt asks it to read the relevant other documents.
5. Review build/test results and perform the manual acceptance checks at the end of each phase. Reply with explicit approval or describe failures.
6. After your approval, Claude updates `docs/PROGRESS.md`, writes `docs/HANDOFF.md`, and prints a **copy-ready prompt** for a new Claude Code session. Start a new session in the same directory, paste that prompt, and repeat.

**Do not mark a phase approved merely because automated tests passed.** A successful simulator build does not prove iPhone background playback, remote connectivity, downloads, or UI behavior work.

## File map

| Path | Purpose |
|---|---|
| `CLAUDE.md` | Short, always-applicable operating rules loaded by Claude Code |
| `START_HERE.md` | Initial prompt to paste once into Claude Code |
| `docs/PRODUCT_REQUIREMENTS.md` | All agreed product decisions and defaults |
| `docs/ARCHITECTURE.md` | Target architecture and technical evaluation questions |
| `docs/ROADMAP.md` | Ordered phase schedule and dependency boundaries |
| `docs/WORKFLOW.md` | Verification → human review → approval → handoff state machine |
| `docs/PROGRESS.md` | Single source of truth for implementation/approval state |
| `docs/HANDOFF.md` | Handoff template; Claude replaces with actual next-session instructions |
| `phases/01-*.md` ... `09-*.md` | Precise scope, deliverables, checks, and acceptance criteria |
| `.gitignore` | Blocks secrets, local xcconfig, signing files, build output and Xcode user state |
| `.claude/settings.json` | Denies Claude Code read access to secret-bearing files |

## Important guardrails

- Never commit passwords, access tokens, personal server addresses, or diagnostic logs containing them.
- Never claim a test ran if it was not actually executed.
- Work on **one phase at a time**; do not automatically start the next one.
- A local `CLAUDE.md` does not substitute for an audited test or the user's approval.
- The later phase plans are intentionally implementation-agnostic. Claude should validate the installed Jellyfin API/Swift SDK and Apple platform capabilities at implementation time; update decisions if verified evidence requires it.
