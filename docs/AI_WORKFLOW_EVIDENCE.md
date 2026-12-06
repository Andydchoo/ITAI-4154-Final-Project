# FinMusic — AI Workflow Evidence

How the author worked with AI, shown by what was said. The quotations are taken word for word from the project's session records (69 Claude Code sessions, 2026-10-21 to 2026-12-06, and one ChatGPT conversation). Session numbers refer to the order of those sessions; dates are local. Typing errors in the author's messages are left as they were written.

The first 50 sessions ran under a Claude account the author no longer has access to, and those chats no longer exist in the app; the quotations come from an export of the session files made on 2026-11-11, before the account change, and repeated at the end of the project. The main README's "Note on the AI interaction evidence" explains this in full.

The four cases in § 1 are AI mistakes and the author's corrections. § 2 lists cases where the AI's result was useful or where the author overruled its recommendation. § 3 maps the screenshots in [`screenshots/prompts/`](../screenshots/README.md) to these cases.

---

## 1. Four AI mistakes and how they were corrected

### Case 1 — Rerunning a 30-minute test suite instead of reporting (testing)

**Session 33, Phase 18, 2026-11-02.**

**What the AI did.** After its change was finished, the full test suite failed for a reason that had nothing to do with the change. The AI ran it again. It failed for a second unrelated reason, and the AI started a third run. Each run takes about 30 minutes. It kept the author informed only with "Third attempt is running."

**The author's prompt:**

> this is taking a ton of time. Are you stuck in a loop or diving too deep?

**The AI's answer** admitted where the hour had gone: "the last hour went mostly to rerunning the full test suite. Each run takes about 30 minutes, and none of the three failures came from the Phase 18 code". The three causes were another app coming to the front on the shared simulator, a freshly booted simulator timing out, and a test that was already flaky before the phase.

**The correction.** The author repeated the point in the next phase (session 35, 2026-11-03):

> Do not spend too long doing unnecessary testing and running every single test. Just the ones relevant.

**What changed afterwards.** A standing rule, kept in the AI's memory notes and applied in every later phase: after one flaky or environmental failure, record it with evidence and ask before rerunning; while fixing feedback, run only the named tests for the change; the full suite runs once, at the end of a phase. A separate fast script (`scripts/test-fast.sh`) was added later.

**Why it matters.** The AI was not wrong about any single step. It optimized for a clean result and did not weigh the cost in time, and it did not stop to ask. The engineer had to notice.

---

### Case 2 — An orchestration plan with no budget (model selection and orchestration)

**Sessions 53 and 58, Phases 33–35, 2026-11-15 to 2026-11-25.**

**The original prompt (session 53, 2026-11-15):**

> I see, lets go with building our own playback engine beside the current one. I want for you to be the planner and orchestrator of agents to complete this. Use the optimal agents and their thinking efforts for the tasks.

**What the AI did.** It read "optimal" as "most capable". Every implementation piece and every review round got a fresh subagent on the top model. Each started with no context and re-read the phase file and the code; review rounds were complete new passes; agents ran fuzzers and repeated full test runs. Ten days later the session stopped with a usage-limit message.

**The author's prompt (session 58, 2026-11-25):**

> try again, but there seems to be a major flaw with your agent orchestration efficiency as you have used up my entire fable usage for the week in about 24 hours.

**The AI's accounting**, in its reply: "every agent started cold and re-read the phase file and the code. The 6a author used about 936k tokens and its reviewer about 560k; 5b's pair used about 740k and 510k. Each review round was a full fresh pass".

**The correction, in two steps.**

1. The author's answer the same day set the requirement: "when the limit resets at the end of the week and we are back to using fable again i want to make sure the orchestration is more optimal for the future fable and opus orchestrators and the right models and thinking levels are used for the appropriate cases." A lean scheme followed: the session writes small pieces itself, one author agent only for large engine work, one review per piece limited to its diff, the fast tests once per piece.
2. Two days later (session 62, 2026-11-27) the author made the roles explicit:

> lets hand off to a fable 5.2 high agent that will handle the most efficient orchestration to use the right agents for the right tasks. the fable agent will be the only fable agent, until the next session's fable agent takes over.

**What changed afterwards.** Every later handoff prompt opens with the rule: one orchestrator on the top model; subagents on Opus 5.5 (engine work and its reviews), Sonnet 5.5 (small pieces and their reviews) or Haiku 5.5 (mechanical chores); short self-contained briefs; fixes go back to the same author; reviews read the diff only. The first review under the narrower brief cost about a third of the earlier ones and still found a real race condition.

**Why it matters.** The first prompt was the author's own and was too open: "optimal" with no cost constraint. The prompt was improved twice, and the improvement is visible in the handoff files ([`HANDOFF.md`](HANDOFF.md)).

---

### Case 3 — A feature that looked right and was not (misleading output)

**Session 35, Phase 19 (karaoke-style lyrics), 2026-11-02 and 2026-11-03.**

**What the AI built.** The request was for lyrics that light up as the words are sung. The lyrics on the server carry a time for each line, not for each word. The AI filled each line at an even pace from its start to the next line's start, which looks like word-by-word sync without being it. It passed its tests and was presented for approval.

**The author's prompt after trying it on the iPhone:**

> the lyrics dont seem to sync with the words of each line. It just looks like a steady pace going through each line. Some songs and some parts of songs the next line will start too early/late and make the rest of the song out of sync. i want the feature to be the exact same for reduce motion and not reduce motion(unless there is some literal limitation with reduce motion that doesnt allow for the proper syncing).

**What followed.** The AI then stated the limit plainly: "The fill can't follow the words inside a line without per-word timings, and your server has none." The author asked whether another source could supply word timings. The AI sampled the open lyrics service the app already supports: none of 40 synced songs were marked as word-synced. With that evidence the author chose the option "Whole lines again": a line lights up whole, and only lyrics that really carry word timings sweep word by word.

**What changed afterwards.** The decision and the measurement are recorded in the requirements ("not realistic for this library"). The even sweep was removed.

**Why it matters.** This is the case closest to misleading output: an approximation shipped as the feature, with tests that checked the animation ran, not that it matched the singing. Only listening on a real device showed it. The data limit should have been raised before building, not after.

---

### Case 4 — Code that had grown complicated across many sessions (code quality)

**Session 39, 2026-11-08, leading to Phases 23 and 26.**

**The author's prompt:**

> I want you to look through this app and use KISS and best engineering principles to refactor it. This code has gone through many chats and AI models and i want to see if it is messy and can be improved.

**What the audit found** ([`research/CODE_AUDIT.md`](research/CODE_AUDIT.md)), all in code the AI had written in earlier phases:

- **Three real defects.** The library store deleted and rebuilt its database on any error when opening, not only on corruption, and that database also held downloads, history and offline edits. A change observer was installed without re-checking state after an `await`, against the project's own concurrency rule. One playback path re-implemented a reset and left out three fields.
- **Duplication:** six copies of one storage routine, five copies of a form block, seven copies of an HTTP response header, five identical error-handling blocks.
- **Structure:** one actor of 878 lines with 37 methods and about eight responsibilities.
- **Hygiene:** about 25 unused members, and 116 of 254 public types used by nothing outside their package.

The audit also listed what looked messy but was justified, so that it would not be touched.

**The author's decision:**

> Tiers 0, 1 and 3

That is: the defects, the low-risk consolidation and the hygiene first, as one phase with its own specification and tests; the structural items later, one at a time (Phase 26).

**Why it matters.** No single session had made a visible mistake, and every phase had passed its tests. The problems came from many sessions each adding code without seeing the whole. The first defect could have destroyed a user's downloads and history. It was found because the author asked for a review that no phase required.

---

## 2. Useful results, and recommendations the author overruled

### Where the AI's result was useful

| What | Where | Result |
|---|---|---|
| Review of the ChatGPT-written specification before any code | Session 1, 2026-10-21 | Added the rules for secrets, log redaction, relative paths and quiet builds; asked how the Xcode project should be created instead of assuming |
| Evaluation of the official Jellyfin Swift SDK | Session 2–3, Phase 02 | Read the SDK's generated code, found that sign-out put the token in a URL path, recommended an own client |
| Data-store benchmark | Session 4, Phase 03 | Measured candidates on 50,000 synthetic tracks before choosing |
| CarPlay research | Phase 14 | Found that the required entitlement needs a paid membership and Apple's approval; the phase was blocked instead of built |
| Its own cost accounting | Session 58 | When challenged (Case 2), it gave token counts per agent and the causes, which made a precise new rule possible |
| The narrow review after Case 2 | Session 58 | At a third of the cost, it reproduced a timing race that could silently skip the rest of a song |

### Where the author overruled or changed what the AI proposed or built

| AI's recommendation | Author's decision | Where |
|---|---|---|
| Generate the Xcode project with XcodeGen | "Xcode wizard once + local package": create it once by hand, keep logic in a package | Session 1 |
| Asked whether GRDB, a third-party database library, should be a benchmark candidate | Declined: no third-party dependency; SQLite through the system library | Session 4, Phase 03 |
| "Check LRCLIB first", then "Whole lines again" | Asked for other sources first; accepted whole lines only after the measurement | Session 35 (Case 3) |
| Do all tiers of the refactor in an order of its choosing | "Tiers 0, 1 and 3" | Session 39 (Case 4) |
| Home buttons and tiles as first built | "way too huge"; the smaller size tried next was "a bit *too* small now"; settled on 2.5 tiles across after two iPhone runs | Session 65, Phase 32 |
| "Lean" agent scheme at once | Keep the current way until the limit resets, then a stricter scheme | Session 58 (Case 2) |
| Let the AI settle open questions and log them (the author's own earlier instruction) | Withdrawn: "when you have questions, you can ask me from now on. the automatic decision making was just a temporary thing." | Session 13, Phase 08 |

---

## 3. Screenshots

The project has 342 author messages across 69 sessions; most are test reports ("1 pass, 2 pass, …") and approvals. The screenshots below are the prompts that show planning, direction and correction. Files are in `screenshots/prompts/`, in one folder per stage. Rows 1 to 3 are captures of the ChatGPT shared page. Rows 4 to 19 are passages of the Claude Code sessions rendered from the session record, not captures of the chat window; each says so in its footer (row 16 is in the same image as row 12). The file list is in [`screenshots/README.md`](../screenshots/README.md).

| # | Stage | What to show | Source |
|---|---|---|---|
| 1 | Planning | The opening of the ChatGPT conversation: the author's first message and ChatGPT's plan to decide "one decision at a time" | ChatGPT shared conversation |
| 2 | Planning | ChatGPT's first question (SwiftUI or React Native) with the author's choice | ChatGPT |
| 3 | Planning | The author's request for several Markdown files, phases and a handoff prompt after each phase | ChatGPT |
| 4 | Planning | The first Claude prompt: review the specification and the suggested changes before any code | Session 1 |
| 5 | Planning | Claude's two questions with options and the author's answers (Xcode wizard; baseline commit with ignore and deny rules) | Session 1 |
| 6 | Requirements | A set of product questions with the author's answers at the start of a phase | Session 65 (Phase 32) |
| 7 | Requirements | The author's target for playback: start within one to two seconds | Session 52 |
| 8 | Design | The decision to build an own playback engine, and the instruction to orchestrate agents | Session 53 (Case 2) |
| 9 | Design | The KISS review prompt and the audit's summary | Session 39 (Case 4) |
| 10 | Design | "Tiers 0, 1 and 3" | Session 39 (Case 4) |
| 11 | Implementation | A handoff prompt opening a new session: role, model rules, what to read, where to stop | Session 61 or 65 |
| 12 | Implementation | The lyrics report from the iPhone and the AI's question with options | Session 35 (Case 3) |
| 13 | Implementation | UI feedback after an iPhone run: "way too huge" | Session 65 |
| 14 | Testing | "Are you stuck in a loop or diving too deep?" and the AI's answer | Session 33 (Case 1) |
| 15 | Testing | An iPhone test report from the author, step by step, with the approval phrase | Session 13 (Phase 08) |
| 16 | Testing | "Just the ones relevant" | Session 35 (Case 1) |
| 17 | Orchestration | "used up my entire fable usage for the week in about 24 hours" and the AI's accounting | Session 58 (Case 2) |
| 18 | Orchestration | "the fable agent will be the only fable agent" | Session 62 (Case 2) |
| 19 | Documentation | The request that started this submission's documentation, and the interview for the requirements, design and testing documents | Session 69 |
