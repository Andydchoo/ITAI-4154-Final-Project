# Phase 21 — CarPlay (gated)

## Goal
A CarPlay audio app for FinMusic following the user's design in `docs/research/CARPLAY.md` § 8, built on the shared app session from Phase 20. This covers CARPLAY.md § 10 steps 1–4; Siri (step 5) is not included.

## Gate (check first; otherwise `BLOCKED`)
The phase starts only when **all three** are true:
1. The user has a **paid Apple Developer Program membership** and FinMusic's targets are signed with that team. Enrolling and the team switch are the user's steps (CARPLAY.md § 10 step 0).
2. Apple has **granted** the CarPlay Audio capability (`com.apple.developer.carplay-audio`) for FinMusic's App ID. The request and the Entitlement Addendum are the user's.
3. The user has added the capability in Xcode (Signing & Capabilities › + Capability › CarPlay), so `FinMusic/FinMusic.entitlements` contains the key.

How to check:
- Ask the user to confirm 1 and 2.
- Check 3 with a grep for the key in `FinMusic/FinMusic.entitlements`. Never read provisioning profiles or other signing files.

**If any item is missing:** set Phase 21 to `BLOCKED` in `docs/PROGRESS.md`, record which item is missing and the evidence, tell the user what they need to do, and stop. Don't add the entitlement, a CarPlay scene or `import CarPlay` before the gate is met, and don't request entitlements or change signing.

## Decisions asked at the start (with options; the user's choice)
These are open in CARPLAY.md § 8:
- the exact list orders and section titles for Recents, Playlists, Albums and Downloads;
- the error and offline alert wording, with no "pick up your phone" wording;
- whether Artists appears anywhere (it wasn't chosen as a tab);
- the SwiftUI `App` + CarPlay scene setup, if more than one approach is verified (CARPLAY.md § 9 item 5).

## Scope
- **Step 1, scene:** a CarPlay scene configuration and a `CPTemplateApplicationSceneDelegate` (`@MainActor`) that uses the Phase 20 app session. Verify whether `App.init()` runs on a CarPlay-only launch (§ 9 item 6).
- **Step 2, browse lists:** the four tabs from § 8 (Recents · Playlists · Albums · Downloads), built from the existing queries, with:
  - relevance order within `maximumItemCount` ("Most relevant first");
  - offline: everything visible, songs that aren't downloaded greyed out (`isEnabled`), and a short car-safe alert;
  - artwork from the existing cache.

  The mapping logic goes in the package with unit tests.
- **Step 3, Now Playing:** the shared `CPNowPlayingTemplate` with Up Next (a queue list; tap to jump), Shuffle (Smart Shuffle), Repeat and a heart button. Nothing auto-plays on connect (G10). No lyrics (G5), no "Go to album".
- **Step 4, locked iPhone and real car:**
  - Keychain and file protection before and after the first unlock (§ 7.6);
  - offline;
  - an unreachable server;
  - interruptions;
  - the audio session isn't activated until play.
- Update `docs/ARCHITECTURE.md`, `docs/PRODUCT_REQUIREMENTS.md` (CarPlay line) and CARPLAY.md (§ 9 items answered).

## Acceptance and actual verification
- Package tests cover the tab contents and order, the item cap, offline greying, the Up Next mapping and the button states.
- The simulator's CarPlay window (I/O › External Displays › CarPlay) shows the four tabs and Now Playing, if the granted profile allows it (§ 9 item 4); otherwise record why not.
- `scripts/test.sh`, `scripts/build.sh` and the iPhone build pass.
- Car or head-unit checks are the user's. Mark anything not run NOT VERIFIED.

## Manual user validation
- CarPlay Simulator (Device Hub) with the iPhone on USB, or a real car, wired or wireless:
  - browse each tab; play an album, a playlist and a downloaded song;
  - Up Next jump, Shuffle, Repeat, the heart;
  - the iPhone locked before and after the first unlock;
  - Airplane Mode with downloads (greyed-out songs and the alert);
  - an unreachable server;
  - a phone call or Siri interruption;
  - connect with music already paused (no auto-play).

## Out of scope
Siri, `INPlayMediaIntent`, Spotlight and App Selection (step 5, not chosen). Search, Settings, download management, diagnostics, playlist editing and lyrics in CarPlay (§ 8). Enrolling, paying, the entitlement request, team or capability changes: all the user's.
