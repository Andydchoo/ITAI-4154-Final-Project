# Phase 37 — Adding and editing servers (R27-21, R27-23, R27-24, R27-26)

**Status of this file:** written by Claude on 2026-11-28 at Phase 32's approval, three phases ahead. **Not reviewed by the user.** It is short on purpose: the requests, the code they touch and the decisions were written for Phase 32 and are kept there word for word. This file says what moves here and what has to be checked again.

**Phase status: `PLANNED`.** It runs after Phase 39 (testing tools) and Phase 38 (autoplay), by the user's answers of 2026-11-28.

## Goal

The four requests about servers from the Phase 27 iPhone checks:

- **R27-21, a setup flow** when the app has no server: on a fresh install an intro, then the address, the sign-in and an "all set" step.
- **R27-23, `https` or `http`** chosen before the address, `https` by default.
- **R27-24, a note before iOS's Local Network prompt,** so the prompt doesn't come without a word from the app.
- **R27-26, editing an address** (the Edit half; Delete on a long press was built in Phase 27).

## Origin

- The user's words for each request are in `phases/32-feature-requests.md` › "Origin and decisions already made" (Part C, C15, 2026-11-12; the round-3 re-check RC10).
- **Split out of Phase 32 by the user on 2026-11-27** (decision 1: "Two phases (Recommended)"). Its decisions were not asked then.
- Placed after autoplay by the user on 2026-11-28.

## Where the details are

| What | Where |
|---|---|
| The state of the code for the add-server form, the app without a server, a server's addresses | `phases/32-feature-requests.md` › "State of the code" › "Adding a server and the app without one" and "Addresses of a server" (read 2026-11-15, re-checked 2026-11-27) |
| The decisions to ask, with options and recommendations | the same file › "Decisions asked at the start", **10 (the setup flow), 11 (the scheme choice), 12 (the Local Network note), 13 (editing an address)** |
| The manual steps written for them | the same file › "Manual user validation", the steps about the server screens (10 to 12 among them) |

**To check again at the start, because two phases come between:** the files and identifiers named there (`AddServerView`, `ServerAddressFields`, `ServerDetailView`, `AddAliasView`, `LibraryStateView`; `noLibraryTitle`, `openSettingsButton`, `addServerButton`, `serverAddressField`, `continueButton`, `allowInsecureToggle`), the UI tests that type whole addresses with a scheme, and whether the hosted render test `FinMusicTests/ConnectViaRenderTests.swift` still draws the server screens.

## Restrictions known now

- An address is never saved and never sent a token before it answered with this server's `ServerId`. An edited address is checked the same way before it replaces the old one.
- No relaxed TLS and no new ATS exception. `http` stays limited to local addresses with the per-address opt-in; a scheme menu doesn't widen that.
- Tokens only in the Keychain and in memory; every logged URL, header or body goes through the redactor.
- The "No Server" state, its texts and its UI test stay unless the user allows a change (decision 10).
- A fresh install on the iPhone deletes its downloads, history and queue: that check is the user's choice and comes last.
- Mock-ups of the intro, the "all set" step and the scheme control go to the user before code; simulator screenshots before any iPhone run.
- No live checks against the user's server unless asked and allowed; no writes in any case.

## Out of scope (until the user says otherwise)

- R27-28 (a quality of its own for remote addresses on Wi-Fi): not built by the user's choice, a candidate.
- Playback and the open playback findings.

## The user's answers

*(filled at the start)*
