# Screenshots

Evidence for the FinMusic final project: the finished app, and the AI prompts and interactions that built it.

## `app/` — the finished application

Taken on the iPhone 18 Pro Max simulator with the bundled sample library (fictional artists, albums and lyrics; no server connected). These are copies of the App Store screenshots in `Design/Screenshots/`, where the capture method is described.

| File | Screen | Appearance |
|---|---|---|
| `app-01-now-playing.png` | Now Playing: cover, title, progress, controls | Dark |
| `app-02-library-albums.png` | Library › Albums grid | Light |
| `app-03-album.png` | An album: cover, Play and Shuffle, song list | Light |
| `app-04-lyrics.png` | Synced lyrics on Now Playing, the current line highlighted | Dark |
| `app-05-queue.png` | Now Playing with the queue open (Now Playing and Up Next) | Dark |
| `app-06-home-screen-icon-light.png` | The app icon on the Home Screen | Light |
| `app-07-home-screen-icon-dark.png` | The app icon on the Home Screen | Dark |
| `app-08-home-screen-icon-tinted.png` | The app icon on the Home Screen | Tinted |

## `prompts/` — AI prompts and interactions

One folder per stage; the file number is the row number in the list of prompt screenshots in [`docs/AI_WORKFLOW_EVIDENCE.md`](../docs/AI_WORKFLOW_EVIDENCE.md) § 3, which says which case each one belongs to.

Why most of these are not captures of the chat window is explained in the main README, under "Note on the AI interaction evidence": the project's first 50 sessions ran under an account that is no longer accessible, before the assignment was given.

Two kinds of image are in these folders:

- **Captures** of the ChatGPT conversation, taken from its shared page in a browser (files 01 to 03).
- **Rendered passages** of the Claude Code sessions (files 04 to 19). They were laid out by a script from the project's session record, not captured from the chat window, and each says so in its footer. The words are unchanged; tool calls are left out, and one private identifier is replaced by a placeholder in angle brackets. The sessions before 2026-11-12 ran under an earlier account and can no longer be opened in the app at all.

| File | Kind | Shows |
|---|---|---|
| `01-planning/01-chatgpt-opening-prompt-and-plan.jpg` | Capture | The author's first message to ChatGPT, and ChatGPT's plan to decide "one decision at a time" (2026-10-20) |
| `01-planning/02a-chatgpt-first-question-framework.jpg` | Capture | ChatGPT's first question: SwiftUI or React Native, with its recommendation |
| `01-planning/02b-chatgpt-framework-choice.jpg` | Capture | The author's choice of Swift and SwiftUI |
| `01-planning/03-chatgpt-request-for-phase-files-and-handoffs.jpg` | Capture | The author's request for several Markdown files, phases, and a handoff prompt after each phase |
| `01-planning/04-claude-review-of-the-spec-prompt.png` | Rendered | The first Claude prompt: review the ChatGPT-written specification and the suggested changes before any code (session 1, 2026-10-21) |
| `01-planning/05-claude-questions-and-the-authors-answers.png` | Rendered | Claude's two questions with options; the author chooses the Xcode wizard over the recommended XcodeGen (session 1) |
| `02-requirements/06-product-questions-with-the-authors-answers.png` | Rendered | Product questions with options at the start of a phase, and the author's answers (session 65, 2026-11-27) |
| `02-requirements/07-playback-target-one-to-two-seconds.png` | Rendered | The author's target for playback: a start within one to two seconds (session 52, 2026-11-15) |
| `03-design/08-own-engine-decision-and-orchestration-instruction.png` | Rendered | The decision to build an own playback engine, and the instruction to orchestrate agents (session 53, 2026-11-15) |
| `03-design/09-kiss-review-prompt-and-audit-summary.png` | Rendered | The KISS review prompt and the audit's summary (session 39, 2026-11-08) |
| `03-design/10-refactor-scope-tiers-0-1-3.png` | Rendered | The recommended scope and the author's decision, "Tiers 0, 1 and 3" (session 39) |
| `04-implementation/11-handoff-prompt-opening-a-new-session.png` | Rendered | A handoff prompt opening a new session: the first four of its eight points (session 61, 2026-11-26) |
| `04-implementation/12-lyrics-report-from-the-iphone.png` | Rendered | The lyrics report from the iPhone, with "Just the ones relevant", and the AI's question (session 35, 2026-11-03). Covers rows 12 and 16 |
| `04-implementation/13-ui-feedback-after-an-iphone-run.png` | Rendered | UI feedback after an iPhone run: "way too huge" (session 65, 2026-11-28) |
| `05-testing/14-are-you-stuck-in-a-loop.png` | Rendered | "Are you stuck in a loop or diving too deep?" and the AI's answer (session 33, 2026-11-02) |
| `05-testing/15-iphone-test-report-step-by-step.png` | Rendered | An iPhone test report from the author, step by step (session 13, 2026-10-26) |
| `06-documentation/19-the-request-that-started-the-submission-docs.png` | Rendered | The request that started this submission's documentation (session 69, 2026-12-05) |
| `07-orchestration/17-fable-usage-and-the-ais-accounting.png` | Rendered | "used up my entire fable usage for the week in about 24 hours", the AI's questions, the author's answer and the AI's accounting (session 58, 2026-11-25) |
| `07-orchestration/18-the-only-fable-agent.png` | Rendered | "the fable agent will be the only fable agent" (session 62, 2026-11-27) |
