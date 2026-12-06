# Phase 20 — CarPlay prep: a shared app session

## Goal
Make FinMusic start its work without the iPhone window, so that a later CarPlay scene (Phase 21) finds a connected account, an open library and a restored queue. This is `docs/research/CARPLAY.md` § 7.2 and the start-up part of § 10 step 1. It works on the free personal team and changes nothing the user sees.

## Where start-up lives today (code read 2026-10-30 at `phase-16-approved`; CARPLAY.md § 7.2 has the older line numbers)
- The models and their wiring are created in `FinMusicApp.init()` (`FinMusic/FinMusicApp.swift:19`). Widget buttons are connected in `WidgetFactory.connectPlaybackButtons` (`:213`, called at `:46`).
- `accounts.start()`: `.task` on `RootView` inside the `WindowGroup` (`FinMusicApp.swift:126`).
- Saving the queue on backgrounding: `.onChange(of: scenePhase)` on the `WindowGroup` (`FinMusicApp.swift:133`).
- `player.activate(scope:)` (`RootView.swift:122`, and `:191` on a scope change), `library.activate()` (`:127`).
- `downloads.setConnected` / `personal.setConnected` (`RootView.swift:132–133`, `:138–139`).
- Lyrics loading (`RootView.swift:111`) stays tied to the iPhone UI; CarPlay shows no lyrics (G5).

## Decisions asked at the start (with options; the user's choice, roadmap 3)
- **The shape:** one `@MainActor` app-session object owned by the `App`, or a start-up function on the existing models. Present a short code preview of each.
- **The background save trigger:** a window's `scenePhase` doesn't fire for a CarPlay-only launch. Options include app-level lifecycle notifications or a save from each scene. Verify the chosen API in Apple's documentation first.
- Ask any other behavior question that comes up, for example an order change visible on the iPhone.

## Scope
- Move the start-up sequence out of `RootView` into the session:
  - `accounts.start()`;
  - library and player activation per scope, including scope changes and `serverAddressChanged()`;
  - `setConnected` for downloads and personal;
  - saving on backgrounding.
- Calls are **idempotent**: a second scene or a repeated call does no work twice. The existing guards stay: `PlaybackCoordinator.activate(scope:)` waits when called twice for the same scope, and `LibraryModel.activate()` reopens only on a scope change.
- `RootView` keeps only UI state: sheets, settings, lyrics loading.
- Testable logic goes in `Packages/JellyfinMusicCore` where it doesn't need the app target. Swift 6 concurrency rules apply; no new actor is needed (CARPLAY.md § 7.2).
- **No** CarPlay entitlement, scene configuration, `import CarPlay`, Info.plist scene manifest or capability change.
- Update `docs/ARCHITECTURE.md` (app lifecycle) and CARPLAY.md § 7.2 (what is now done).

## Acceptance and actual verification
- Tests, with no window, cover:
  - a start opens the library and restores the saved queue (paused, never auto-playing);
  - the account connects;
  - downloads and personal get the connection state;
  - a second start call is a no-op;
  - a scope change re-activates once;
  - backgrounding saves the queue.
- Existing tests unchanged and passing. The widget intents still work after a background launch (existing tests, plus a check that they don't depend on `RootView`).
- `scripts/test.sh`, `scripts/build.sh` and the iPhone build pass.

## Manual user validation
- On the iPhone (re-sign first if the profile expired), all the same as before:
  - cold launch, offline launch (Airplane Mode), and a launch with the server unreachable;
  - the saved queue is restored and paused after the app is force-quit;
  - switching servers or accounts;
  - widget play/pause with the app not running;
  - background, then return.

## Out of scope
Everything CarPlay-specific (Phase 21). Changes to what the iPhone UI shows. Siri.
