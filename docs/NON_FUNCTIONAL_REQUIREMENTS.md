# FinMusic — Non-Functional Requirements

**Written 2026-12-06, after the fact.** The functional requirements are in [`PRODUCT_REQUIREMENTS.md`](PRODUCT_REQUIREMENTS.md). The qualities below were applied throughout the project but were spread across the architecture document, the security document and individual phases. This file gathers them in one list. The priorities and the "expected" items come from an interview with the author on 2026-12-06 (the questions and answers are at the end); each requirement also names where it was already recorded and what the record says about verification.

---

## 1. Priorities

Asked which quality came first when two pulled against each other, the author answered **speed and feel**. That choice explains the project's largest decision: Apple's player was correct but read a large file whole before starting, so four phases (33–36) replaced it with an own engine to reach a start within one to two seconds.

In order:

1. **Speed and feel** — the app responds at once.
2. **Reliability** — downloads always play, playback recovers by itself, state survives.
3. **Resource limits** — storage, cellular data and battery stay under the user's control.
4. **Security and privacy** — fixed rules that are never traded away ([`SECURITY.md`](SECURITY.md)).
5. **Maintainability** — code the author can follow.

Security is fourth as a matter of emphasis, not of strength: its rules are constraints that hold in every phase, while the first three were the goals that work was aimed at.

## 2. Performance

| ID | Requirement | Measure | Source | Verification on record |
|---|---|---|---|---|
| NFR-P1 | A song starts within 1 to 2 seconds of a tap, and again after a scrub, also for a large lossless file over a remote address | Seconds from tap to sound, read from the iPhone's diagnostics export by `scripts/pass_lines.py` | The author, 2026-11-15; Phases 33–36 | Checked on the iPhone, Phases 33–36 |
| NFR-P2 | The library is on screen at launch, from the phone's own copy; no loading screen | No network request before first display | Requirements › Library; Phase 03 | Checked on the iPhone |
| NFR-P3 | Search answers as the user types | Per keystroke on a 50,000-track library: median 0.4 ms, 95th percentile 13.5 ms (iPhone 15 Pro) | Phase 03 benchmark | Measured on the iPhone, 2026-10-21 |
| NFR-P4 | Long lists and grids scroll smoothly, also with a large library | A page of 100 songs in under 1 ms at any offset; artwork sized to the cell, bounded memory cache | Phase 03 benchmark; Phase 07 | Benchmark measured; scrolling judged by the author on the iPhone |
| NFR-P5 | The interface stays responsive while network tasks run or fail | No blocking work on the main actor; sync writes on a background writer | Architecture › Concurrency; invariant 4 | Enforced by Swift 6 concurrency checking; tests |
| NFR-P6 | A library sync does not make the user wait | Initial sync of 57,000 items in 1.9 s; an unchanged re-sync in 0.15 s (iPhone 15 Pro) | Phase 03 benchmark | Measured on the iPhone |

## 3. Reliability

| ID | Requirement | Source | Verification on record |
|---|---|---|---|
| NFR-R1 | Anything the user downloaded plays with no connection, and is never removed without the user's action | Requirements › Downloads; invariant 1 | Checked on the iPhone, Phases 05 and 10 |
| NFR-R2 | A dropped connection is retried, then other verified addresses are tried, and playback resumes near where it stopped | Requirements › Playback | Checked on the iPhone; tested under slow and broken network modes from Phase 35 |
| NFR-R3 | The queue, the position and offline edits survive closing the app and restarting the phone | Invariant 3 | Checked on the iPhone, Phase 04 |
| NFR-R4 | A song that cannot play is never skipped silently; playback pauses and says why | Requirements › Playback | Tests; checked on the iPhone |
| NFR-R5 | A problem is shown in words the user can act on; every feature has an error state | Invariant 5 | Tests; UI tests with a forced failure |
| NFR-R6 | No claim of "gapless", "offline-ready" or "background-safe" without a test of the case | Invariant 7 | The release notes list what was and was not verified |

**Known shortfalls**, from the release notes: on the home-network address, downloads stop while the app is in the background (F27-2); one streamed song once restarted its audio mid-song and could not be reproduced (P08-B1).

## 4. Resource limits

| ID | Requirement | Source | Verification on record |
|---|---|---|---|
| NFR-U1 | Automatic caching has a size limit the user sets (2 GB by default); the user can see what is stored and free it | Requirements › Smart Cache; Phase 29 | Checked on the iPhone |
| NFR-U2 | The artwork cache is separate and limited (500 MB by default) | Requirements › Downloads | Tests |
| NFR-U3 | Cellular data is spared by default: lower quality on cellular (AAC 128 kbps), automatic downloads on Wi-Fi only | Requirements › Audio quality | Checked on the iPhone, Phase 05 |
| NFR-U4 | Background playback should not use noticeably more battery than other music apps | The author, interview 2026-12-06 | **Not verified.** Only short samples were taken (Phase 13); no comparison with another app was made |
| NFR-U5 | No periodic or background library scans; the library syncs at launch and on pull-to-refresh | Requirements › Library | By design |

## 5. Security and privacy

The full list is in [`SECURITY.md`](SECURITY.md) (S-01 to S-20). In short: tokens only in the Keychain, no token before the server has identified itself, HTTPS by default, one redactor for everything logged or exported, no tracking and no third-party SDK.

## 6. Compatibility and platform

| ID | Requirement | Source |
|---|---|---|
| NFR-C1 | iPhone, iOS 18.0 or later, portrait only | Requirements › Vision; author's decision 2026-10-21 |
| NFR-C2 | Jellyfin server 10.9 or later; older servers are refused with an "update Jellyfin" message | Phase 02 |
| NFR-C3 | Any API newer than iOS 18 is guarded, because the simulator runs a newer system than the test iPhone | Architecture › Project layout |
| NFR-C4 | Works on a free personal developer team; nothing may depend on a paid entitlement (which is why CarPlay is blocked) | Phases 14, 20, 21 |

## 7. Accessibility and usability

| ID | Requirement | Source | Verification on record |
|---|---|---|---|
| NFR-A1 | Text meets WCAG AA contrast in light and dark | Phase 09 | Xcode accessibility audit on seven screens; checked on the iPhone |
| NFR-A2 | Layouts hold at larger text sizes, up to documented limits (the mini-player stops growing at the largest standard size) | Phase 09 | Audit; release notes |
| NFR-A3 | Reduce Motion is respected; cover-colored backgrounds can be turned off | Phases 07, 09 | Checked on the iPhone, Phase 12 |
| NFR-A4 | Controls have VoiceOver labels | Phase 09 | Audit; one label was not checked with VoiceOver on the iPhone |

## 8. Maintainability

| ID | Requirement | Source | Verification on record |
|---|---|---|---|
| NFR-M1 | Logic lives in a local Swift package that is tested on the Mac in seconds; the app target is a thin shell | Architecture › Project layout | Code audit, 2026-11-08: "the app target is a thin shell" |
| NFR-M2 | Swift 6 language mode with complete concurrency checking; no unchecked escapes without a recorded reason | Architecture › Concurrency | Compiler; code audit found none unrecorded |
| NFR-M3 | No third-party dependencies | Phases 02, 03 | `Package.swift` |
| NFR-M4 | Simple over clever (KISS): duplicated and unused code is removed, large types are split | The author, 2026-11-08; Phases 23, 26 | Code audit and two cleanup phases |
| NFR-M5 | Every boundary to the outside (server, storage, player) is a protocol with a test double | Architecture › Platform and layers | Code audit: all 19 protocols have one |

---

## The interview (2026-12-06)

Asked by Claude with fixed options; the author's selections are given as chosen.

| Question | Answer |
|---|---|
| When two qualities pulled against each other, which one did you put first? | Speed and feel |
| Besides a start within 1 to 2 seconds, which speed expectations did you hold? | Library there at launch; search as I type; smooth scrolling |
| What did you expect when the network is bad or missing? | Downloads always play; recover by itself; state survives |
| Which limits on the phone's resources mattered to you? | Storage under my control; cellular data; battery |

Two notes on reading the answers against the record:

- **"Never skip silently" was offered and not selected**, although it is a written requirement (NFR-R4) and is implemented. It is kept here because the record and the code have it; the answer shows it was not among the expectations the author held most strongly.
- **Battery was selected but never measured against a target** (NFR-U4). It is listed as a requirement that is not verified, not as one that was met.
