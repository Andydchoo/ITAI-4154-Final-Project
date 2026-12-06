# FinMusic

A native iPhone music player for a self-hosted [Jellyfin](https://jellyfin.org) server, built with AI as the engineering collaborator across the whole software development life cycle.

| Now Playing                                            | Albums                                               | Album                                      | Lyrics                                       | Queue                                      |
| ------------------------------------------------------ | ---------------------------------------------------- | ------------------------------------------ | -------------------------------------------- | ------------------------------------------ |
| ![Now Playing](screenshots/app/app-01-now-playing.png) | ![Albums](screenshots/app/app-02-library-albums.png) | ![Album](screenshots/app/app-03-album.png) | ![Lyrics](screenshots/app/app-04-lyrics.png) | ![Queue](screenshots/app/app-05-queue.png) |

The screenshots show the bundled sample library (fictional artists and albums). More are in [`screenshots/`](screenshots/README.md).

---

## Note on the AI interaction evidence

**Please read this before the screenshots.** The assignment asks for screenshots of all prompts. For most of this project that is not possible in the literal sense, and I want to say plainly why, and what is provided in its place.

**What happened.** FinMusic was started on 2026-10-21, as a personal project, before the final project's requirements were given to the class. Its first 50 Claude Code sessions (2026-10-21 to 2026-11-11, Phases 01 to 30) ran under a Claude account that I no longer have access to, and those chat sessions no longer exist in the app. I could not have known to screenshot them at the time, and they cannot be reopened now.

**What was preserved.** On 2026-11-11, before changing accounts, I had Claude export the complete history of every session from the session files that Claude Code keeps on my Mac. That export holds every message I wrote and every reply, word for word, with timestamps. The same export was run again at the end of the project, so it covers all of it: 69 sessions, 342 of my own messages, 3,120 replies and 289 questions that the AI asked me with options.

**What is in this repository in place of original screenshots.**

| Evidence                                    | Where                                                                                                                                              | What it is                                                                                                                                                                          |
| ------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| ChatGPT planning conversation               | `screenshots/prompts/01-planning/` (files 01 to 03), and the [shared conversation](https://chatgpt.com/share/6b145cc4-91f4-83ea-a187-8a1efc3957b4) | Real captures of the chat. The original conversation is still online and can be read in full                                                                                        |
| Key Claude Code prompts across the SDLC     | `screenshots/prompts/` (files 04 to 19)                                                                                                            | Images **rendered from the exported session record**. The words, speakers and timestamps are the originals; the layout is not the app's. Every such image states this in its footer |
| Four AI mistakes and my corrections, quoted | [`docs/AI_WORKFLOW_EVIDENCE.md`](docs/AI_WORKFLOW_EVIDENCE.md)                                                                                     | My prompts word for word, with session and date                                                                                                                                     |
| The record written during development       | [`docs/PROGRESS.md`](docs/PROGRESS.md), [`docs/archive/`](docs/archive/)                                                                           | Over 4,000 lines kept phase by phase as the work happened: my approval phrases and feedback quoted with dates, exact commands, results, and what was not verified                   |
| Decisions as I made them                    | [`docs/PRODUCT_REQUIREMENTS.md`](docs/PRODUCT_REQUIREMENTS.md), [`phases/`](phases/)                                                               | Each decision with its date and my wording; each phase file with "the user's answers"                                                                                               |
| Prompts written as files                    | [`CLAUDE.md`](CLAUDE.md), [`START_HERE.md`](START_HERE.md), [`docs/HANDOFF.md`](docs/HANDOFF.md), [`phases/`](phases/)                             | This project was directed mainly through specification and handoff files, not long chat prompts. These files are the prompts, and they are here in full                             |
| Timeline                                    | [`docs/GIT_HISTORY.md`](docs/GIT_HISTORY.md)                                                                                                       | 176 dated commits and 34 approval tags from 2026-10-21 onward                                                                                                                       |

**What I am not claiming.** The rendered images are not screenshots of the chat window, and they are a selection of 19 moments, not every prompt. Five documents were written in December from the existing record and say so at the top: the personas and user stories, the non-functional requirements, the UI and UX design, the testing strategy, and the security document.

**How to check it.** Most of the prompts quoted in the rendered images and in the evidence document were also written into the project's own files when they were said, and can be found there by searching for the words: for example "KISS and best engineering principles" in `phases/23-engineering-cleanup.md`, "planner and orchestrator" in `phases/33-engine-proof.md`, "major flaw with your agent orchestration" in `phases/35-engine-everywhere.md`, and "way too huge" in `phases/32-feature-requests.md`. Those files were committed at the time; the dates are in `docs/GIT_HISTORY.md`.

---

## 1. Project Overview

**Name:** FinMusic. Earlier documents use the working name _JellyfinMusic_, and the Swift package is still called `JellyfinMusicCore`; some logs name the development folder `jellyPlayer`. They are all this project.

**About this repository.** It is a snapshot made for the course submission. The app was developed in a separate repository; that repository's commit and tag history is listed in [`docs/GIT_HISTORY.md`](docs/GIT_HISTORY.md). The full source is here. It is published for evaluation only, under the terms in [`LICENSE`](LICENSE): all rights reserved.

**Purpose.** Jellyfin lets people host their own music library, but its iPhone clients are either general media apps or lack the polish of a commercial music player. FinMusic is a music-only client with an Apple Music-style experience: fast, usable offline, and correct about playback. It runs on iOS 18.0 and later, in portrait.

**Main features** (the full list is in [`docs/RELEASE_NOTES.md`](docs/RELEASE_NOTES.md)):

- **Servers:** several servers, one account each; several addresses per server (home network, Tailscale, HTTPS) with automatic choice and failover. An address is used only after it identifies itself as the same server.
- **Library and search:** the whole library is stored on the phone and shown at once; browsing by artists, albums, songs, playlists, genres and recently added; search as you type that tolerates typos, accents and other scripts.
- **Playback:** FinMusic's own streaming engine (range requests, its own FLAC/MP3/MP4 readers, Apple's decoder) for a start within one to two seconds; gapless playback; volume normalization; recovery from network drops; background audio with Lock Screen, Bluetooth and AirPlay controls; a queue that survives restarts; Smart Shuffle; autoplay of similar songs.
- **Offline:** downloads of albums, playlists and songs that are never removed automatically, plus a Smart Cache that keeps often-played songs within a size budget.
- **Personal:** favorites, playlist editing (also offline, synced later), listening history, smart playlists, a Home screen built from listening habits.
- **Visuals and system:** artwork-derived backgrounds, synced and word-timed lyrics, Home Screen and Lock Screen widgets, themes and accent colors, accessibility and reduced-motion support, in-app diagnostics with redaction.

**Size of the work:** 39 phases, 176 commits and 34 approval tags between 2026-10-21 and 2026-12-05; about 44,000 lines of Swift outside the tests and about 1,750 test functions.

**Status:** 34 phases are approved (01–20, 22–27, 29, 30, 32–36 and 39). Phase 38 (autoplay) is implemented and waits for its iPhone run. Phase 21 (CarPlay) is blocked: it needs a paid developer membership and an entitlement Apple grants on request. Phase 37 (adding and editing servers) is planned. Phases 28 (store-material follow-ups) and 31 (the website's redesign) were built on side branches by separate sessions; their files are in this repository, but neither phase is approved or merged in the development repository.

---

## 2. Architecture Summary

The full document is [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md). It began as a target architecture and was updated only as each decision was verified.

```
FinMusic (app target, thin shell)            FinMusicWidget (extension)
  SwiftUI views · composition · intents        reads WidgetSnapshot.json only,
  AVAudioSession / MediaPlayer wiring          never a token, never the network
            │
            ▼
Packages/JellyfinMusicCore (local Swift package, tested on macOS with `swift test`)
  Jellyfin      typed URLSession API client, server identity checks, auth header
  Accounts      servers, addresses, Keychain token store
  Storage       SQLite + FTS5 metadata store, relative paths only
  Playback      coordinator (@MainActor), queue, own engine, recovery policy
  Downloads     pinned downloads, Smart Cache, eviction scoring
  Personal      favorites, playlists, history event log, Smart Shuffle, autoplay
  Lyrics · Artwork · Widgets · Privacy (redactor, diagnostics) · Mock (sample library)
```

**Technologies:** Swift 6 language mode with complete concurrency checking, SwiftUI, async/await, AVFoundation, MediaPlayer, WidgetKit, App Intents, SQLite with FTS5 through the system library, Keychain, Swift Testing and XCTest. There are no third-party dependencies.

**Design decisions and why:**

| Decision                                                                                                                                  | Reason                                                                                                                                                                                                                                                                   |
| ----------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| Logic in a local Swift package, the app target a thin shell                                                                               | Most code is tested in seconds on the Mac without a simulator, and the AI never has to hand-edit `project.pbxproj`                                                                                                                                                       |
| Own typed `URLSession` client instead of the official Jellyfin Swift SDK                                                                  | The SDK's sign-out put the token in a URL path, and the server-identity and redaction rules would have had to be wrapped around its request pipeline (Phase 02)                                                                                                          |
| SQLite + FTS5 through `libsqlite3`; no SwiftData, Core Data or GRDB                                                                       | Benchmarked on a library of about 50,000 tracks; the author declined a third-party dependency (Phase 03)                                                                                                                                                                 |
| `@MainActor` models and playback coordinator; `actor` only for services that own shared state                                             | One consistent concurrency model that the compiler checks                                                                                                                                                                                                                |
| Tokens only in the Keychain and in memory; every address verified against the server's ID before a token is sent; no global ATS exception | See [`docs/SECURITY.md`](docs/SECURITY.md)                                                                                                                                                                                                                               |
| File names from IDs, relative paths only, downloads outside `Library/Caches/`                                                             | Survives reinstalls, prevents path traversal, keeps offline music from being purged                                                                                                                                                                                      |
| An own playback engine (Phases 33–36) replacing `AVQueuePlayer`                                                                           | Apple's player read a large original whole before starting (20 s for 90 MB over a remote address); the own engine starts and seeks in one to two seconds. It also removed the undocumented API and the local proxy an earlier phase had needed for authenticated streams |
| Widgets read a small snapshot file from the App Group                                                                                     | Extensions never hold a token                                                                                                                                                                                                                                            |

---

## 3. AI Models and Tools Used

| Tool or model                                                | Role                                                                                                                                                                                                                                                                                                                                                                                                                                                                         | Where the evidence is                                                                                                                                                                                       |
| ------------------------------------------------------------ | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| **ChatGPT**                                                  | **Planning and requirements elicitation.** It interviewed the author one decision at a time (the first question was SwiftUI or React Native), then wrote the first set of specification files: the product requirements, the target architecture, the roadmap, the phase files, the workflow and the first `CLAUDE.md`. The author asked it for several Markdown files that a coding agent could work through phase by phase, with a handoff prompt at the end of each phase | [Shared conversation](https://chatgpt.com/share/6b145cc4-91f4-83ea-a187-8a1efc3957b4); the kit as delivered is the repository's first commit; [`docs/starter-kit/`](docs/starter-kit/README-starter-kit.md) |
| **Claude Code** (desktop app and CLI)                        | **Review of the spec, then all implementation, testing and documentation.** The first session did not write code: it reviewed ChatGPT's specification and a list of suggested changes, and the author decided which to adopt                                                                                                                                                                                                                                                 | `docs/PROGRESS.md`, the Git history, [`docs/AI_WORKFLOW_EVIDENCE.md`](docs/AI_WORKFLOW_EVIDENCE.md)                                                                                                         |
| Claude **Opus 5.5**                                          | The main implementation model for most phases; author and reviewer of engine pieces when run as a subagent                                                                                                                                                                                                                                                                                                                                                                   | Commit trailers; session records                                                                                                                                                                            |
| Claude **Fable 5.1 / 5.2**                                   | The hardest design work and, from Phase 36, the single orchestrating session that plans the work and assigns it to cheaper models                                                                                                                                                                                                                                                                                                                                            | `docs/HANDOFF.md`                                                                                                                                                                                           |
| Claude **Sonnet 5.5** (subagent)                             | Small implementation pieces and reviews limited to a diff                                                                                                                                                                                                                                                                                                                                                                                                                    | Session records                                                                                                                                                                                             |
| Claude **Haiku 5.5** (subagent)                              | Mechanical and read-only chores                                                                                                                                                                                                                                                                                                                                                                                                                                              | Session records                                                                                                                                                                                             |
| **Codex**                                                    | Tried once, on 2026-10-30, with a copy of the project instructions (`AGENTS.md`), and not kept: the project stayed with Claude Code                                                                                                                                                                                                                                                                                                                                          | `AGENTS.md`                                                                                                                                                                                                 |
| Xcode simulator and browser automation (through Claude Code) | Screenshots of changed screens before each iPhone run; the project website preview                                                                                                                                                                                                                                                                                                                                                                                           | `Design/Screenshots/`, `website/`                                                                                                                                                                           |

**Parallel sessions.** On 2026-11-11 two phases with no code overlap (store materials and the website) ran in their own Git worktrees and sessions while the main session continued on the app, each with its own handoff file ([`docs/HANDOFF-PHASE-28-PARALLEL.md`](docs/HANDOFF-PHASE-28-PARALLEL.md), [`docs/HANDOFF-PHASE-31-WEBSITE.md`](docs/HANDOFF-PHASE-31-WEBSITE.md)) and its own log.

**How the tools were coordinated.** ChatGPT's output was never run as it was: a second tool reviewed it first. Inside Claude Code, the models were assigned by cost and difficulty, and the rule was changed twice by the author after seeing the results (section 4). Every session starts from files, not from memory of a chat: `CLAUDE.md`, the workflow, the progress log and one phase file.

---

## 4. AI Engineering Analysis

The cases behind this section, with the author's prompts quoted word for word, are in [`docs/AI_WORKFLOW_EVIDENCE.md`](docs/AI_WORKFLOW_EVIDENCE.md).

### What AI did well

- **Reviewing another AI's plan.** Claude's review of the ChatGPT specification added the rules that shaped everything after it: secret files blocked before the first commit, a redactor for every logged URL, relative paths only, quiet build output so logs don't flood the context.
- **Checking before trusting.** Asked to evaluate the official Jellyfin SDK, it read the generated code, found that sign-out placed the token in a URL, and recommended against adopting it.
- **Research with sources.** The CarPlay, public-release, fast-start and autoplay reports in [`docs/research/`](docs/research/) separated what was verified from what was not, and the CarPlay report led to that phase being blocked instead of built on an entitlement the project doesn't have.
- **Keeping a record.** The progress log states exact commands, results, and `NOT VERIFIED` where something wasn't tested.
- **Volume.** A streaming audio engine with its own FLAC, MP3 and MP4 readers was built and verified on the iPhone in four phases.

### Where AI struggled or failed

- **The simulator is not the iPhone.** Code that passed every automated test still failed on the device: a volume bar, a mini-player, playback after the app had been suspended, downloads stopping in the background. Three whole phases (10–12) and a fourth (27) exist only to check on the iPhone what earlier phases had claimed.
- **A fix that made things worse.** A stall detector written by the AI gave up on a 90 MB song that was almost loaded, threw away what had arrived and fetched it again. Nothing was wrong with the connection. It was found from the iPhone's diagnostics export, not from a test.
- **Loops.** In Phase 18 the AI reran a 30-minute test suite three times after failures its own change hadn't caused. The author asked whether it was stuck in a loop; the rule since then is to report a flaky failure and ask before rerunning.
- **Cost blindness in orchestration.** Told to orchestrate subagents for the engine, the AI started a fresh top-tier agent for every piece and every review round. Each one re-read the project from nothing; single agents used over 900,000 tokens, and a week's allowance of the top model was gone in about a day.
- **Tests that could not fail.** One UI test written for a fix never failed on the old code, and another failed because the test was wrong, not the code. Both are recorded in the progress log.
- **Inefficient tests.** The AI was good at always making tests, but made them too long and added many unnecessary tests that were not in the current scope.
- **Platform APIs.** After the third iPhone run of Phase 34, the author adopted the rule "read the API's documentation first" for Apple APIs (asynchronous effects, threading, documented delays). The project had used Apple's built in audio engine for iPhones, but it was not sufficient at all for the music player as it would download the entire file before playing any audio. For larger files or on poor connections, this would make the audio not start playing for a few seconds and made the experience not as seemless as I'd have liked. So having AI read documentation first would give it the context and scope of what API's can do.

### Tradeoffs and challenges

- **Process overhead against control.** One phase at a time with an explicit approval phrase is slow, and the progress log is over 4,000 lines. It is also why the phases stayed coherent across more than 70 sessions and a change of account.
- **Top model against budget.** The best model gives the best plans and reviews but cannot be used for everything.
- **Build against adopt.** The own API client, the own database layer and the own playback engine each cost more work than a dependency and each removed a risk the dependency carried.
- **An undocumented API.** An early phase streamed with an undocumented `AVURLAsset` option. Phase 18 replaced it with a local proxy for a public release, the proxy caused its own problems after app suspension, and the own engine finally removed both.

### Prompting strategies that worked

- **Specification files instead of long prompts.** A short always-loaded `CLAUDE.md`, and one phase file with scope, deliverables and acceptance criteria.
- **A state machine for approval.** `AWAITING_USER_VALIDATION` then an explicit "APPROVE PHASE NN"; automated green never counts as approval.
- **A written handoff at the end of every phase**, with a ready-to-paste prompt, so each phase starts in a fresh session with a clean context.
- **Asking the AI to ask.** Product decisions come back as questions with options; the answers are recorded with their date.
- **Demanding evidence.** Exact commands and results, tests that fail first, `NOT VERIFIED` and `BLOCKED` as allowed answers.
- **Process changes after failures.** After Phase 34 the author adopted four rules: read the API's documentation first, test under hostile network conditions, ship log lines and a report script with each new piece, and judge iPhone runs from a pass-line table.
- **Screenshots first.** Simulator screenshots of changed screens are reviewed before any iPhone run.

### Prompting strategies that did not work

- **"Decide without me."** Letting the AI settle open questions by itself and log them was tried for one phase and withdrawn. The AI was great at coding and architecture, but very poor at design decisions for an unfamiliar app concept.
- **"Use the optimal agents"** with no budget. It had to be replaced by an explicit scheme: one orchestrator, named models per kind of task, reviews limited to the diff, the full test suite once per phase.
- **Open-ended verification.** Without a limit, the AI ran every test many times; naming the relevant tests works better.
- **Trusting a green simulator run** as a description of the device.
- **No Handoffs.** Using no handoffs made token usage extremely high and cause the AI to develop less efficiently as it would forget some context or hallucinate if there was too much context.

---

## 5. Engineering Reflection

1. **How would you have approached the project without AI?** I would have approached it in a similar way manually by using software engineering practices on my own like: requirements analysis, creating user stories, researching architecture, etc. I would have researched any examples I could find online and look through countless tutorials to code an MVP. Then would continuously develop, learn, and integrate changes as I went.
2. **What did AI help you accomplish more effectively?** It helped me implement my ideas and decisions, without needing to spend as much time learning, researching, and practicing to just code the project. It was able to act like all of my other team members, while I was the product owner and tech lead for the project.
3. **What did AI make more difficult or potentially worse?** I have noticed that AI tends to make things extremely complicated and advanced, to where a human overlooking it can easily get lost on the AI's techniques. In this project, the AI would automatically use the most "advanced" way to implement something that a normal human wouldn't do, so I had to spend a phase having it rewrite everything to use KISS principles and make things more organized to maintain easier.
4. **What did you learn about engineering software with AI?** AI is an unbelievably powerful tool for software engineering, especially for smaller projects. But for larger projects such as this one, it saves a lot of time and effort, but is a bit difficult to keep up with as humans can only make so many big decisions in a day, and when development is sped up so much, then that means the decision making from the human has to be accelerated as well. Even though I didn't do any of the coding myself, I was still extremely mentally fatigued everyday during development as I had to rapidly think long and hard through the decisions and direction of the project. Also for unfamiliar projects that the AI doesn't have much data on, it does not seem to know what all the best decisions are in terms of design and usability. I had to constantly direct it to do exactly what I wanted and to be as specific, technical, and correct as I could during my descriptions. Otherwise it would just make something horrendous and I'd have to waste tokens redoing it.

---

## 6. Supporting Documentation and Context Files

**Instructions given to AI agents**

| File                                                          | Purpose                                                                                                          |
| ------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------- |
| [`CLAUDE.md`](CLAUDE.md)                                      | Always-loaded rules for Claude Code: scope, concurrency, secrets, logging, storage, the end-of-phase gate        |
| [`AGENTS.md`](AGENTS.md)                                      | The same instructions for Codex                                                                                  |
| [`docs/WORKFLOW.md`](docs/WORKFLOW.md)                        | The approval state machine, the verification loop, the handoff format, the process changes adopted along the way |
| [`docs/HANDOFF.md`](docs/HANDOFF.md)                          | The current session-to-session handoff with its copy-ready prompt (earlier ones: `docs/HANDOFF-PHASE-*.md`)      |
| [`phases/`](phases/)                                          | 39 phase specifications: goal, scope, deliverables, acceptance criteria, the author's answers                    |
| [`.claude/settings.json`](.claude/settings.json)              | Deny rules that keep the AI from reading secret files                                                            |
| [`docs/starter-kit/`](docs/starter-kit/README-starter-kit.md) | The original README of the ChatGPT-written kit; [`START_HERE.md`](START_HERE.md) is its first prompt             |

**Planning and requirements**

| File                                                                         | Purpose                                                                                                                                                         |
| ---------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| [`docs/PRODUCT_REQUIREMENTS.md`](docs/PRODUCT_REQUIREMENTS.md)               | Purpose, scope, functional requirements and dated decisions                                                                                                     |
| [`docs/ROADMAP.md`](docs/ROADMAP.md)                                         | The phase order and dependencies                                                                                                                                |
| [`docs/PERSONAS_AND_USER_STORIES.md`](docs/PERSONAS_AND_USER_STORIES.md)     | Four personas and 43 user stories, written after the fact from the requirements, each traced to its requirement and phase                                       |
| [`docs/NON_FUNCTIONAL_REQUIREMENTS.md`](docs/NON_FUNCTIONAL_REQUIREMENTS.md) | Priorities and non-functional requirements (performance, reliability, resources, compatibility, accessibility, maintainability), with measures and verification |

**Design**

| File                                                                                 | Purpose                                                                                                                                                                 |
| ------------------------------------------------------------------------------------ | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md)                                       | System architecture and verified technical decisions                                                                                                                    |
| [`docs/SECURITY.md`](docs/SECURITY.md)                                               | Security and privacy: assets, threat model, 20 requirements with their source and verification, security-driven design decisions, the rules for AI agents, known limits |
| [`docs/UI_UX_DESIGN.md`](docs/UI_UX_DESIGN.md)                                       | UI and UX: references, principles, screen structure, how screens were designed, and the decisions that came from iteration                                              |
| [`docs/research/`](docs/research/)                                                   | Research reports behind the larger decisions (CarPlay, public release, fast start, engine parity, autoplay, code audit)                                                 |
| [`Design/`](Design/), [`docs/store/`](docs/store/), [`website/`](website/)           | App icon, store screenshots, store listing and the project website                                                                                                      |
| [`docs/WEBSITE.md`](docs/WEBSITE.md), [`docs/PHASE-31-LOG.md`](docs/PHASE-31-LOG.md) | The website: how to preview and publish it, and the log of its redesign with the author's review                                                                        |
| [`docs/PHASE-28-PARALLEL-LOG.md`](docs/PHASE-28-PARALLEL-LOG.md)                     | The log of the store-material follow-ups                                                                                                                                |

**Implementation and testing record**

| File                                                           | Purpose                                                                                                                                 |
| -------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------- |
| [`docs/GIT_HISTORY.md`](docs/GIT_HISTORY.md)                   | The development repository's 176 commits and 34 approval tags, oldest first                                                             |
| [`docs/PROGRESS.md`](docs/PROGRESS.md)                         | The log of every phase: changes, commands, results, decisions, open issues (phases 01–16 in [`docs/archive/`](docs/archive/))           |
| [`docs/AI_WORKFLOW_EVIDENCE.md`](docs/AI_WORKFLOW_EVIDENCE.md) | Four AI mistakes and the author's corrections, quoted from the sessions; useful results; overruled recommendations; the screenshot list |
| [`docs/TESTING_STRATEGY.md`](docs/TESTING_STRATEGY.md)         | The testing strategy: what counts as proof, the test layers, device testing, how the strategy changed, accepted gaps                    |
| [`docs/DEVICE_TEST_GUIDE.md`](docs/DEVICE_TEST_GUIDE.md)       | Manual test steps for the iPhone                                                                                                        |
| [`scripts/`](scripts/)                                         | Build and test wrappers (`build.sh`, `test-fast.sh`, `test.sh`, `test-live.sh`) and the diagnostics report script                       |
| [`docs/RELEASE_NOTES.md`](docs/RELEASE_NOTES.md)               | User-facing feature list and known limits                                                                                               |
| [`screenshots/`](screenshots/README.md)                        | The finished app, and the AI prompts and interactions; the list of prompt screenshots is in `docs/AI_WORKFLOW_EVIDENCE.md` § 3          |

## Building

Open `FinMusic.xcodeproj` in Xcode 16 or later, or run `scripts/build.sh`. The fast tests run with `scripts/test-fast.sh`. The simulator needs no signing. To run on an iPhone, choose your own team under Signing & Capabilities for the app and widget targets first (the project ships with none); a different team may also need its own bundle identifier and App Group. Launching with `-FinMusicMockLibrary sample` shows a bundled sample library, so no Jellyfin server is needed to try the app.
