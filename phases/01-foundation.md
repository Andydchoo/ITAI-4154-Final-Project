# Phase 01 — Native app foundation

## Goal
Create a working, buildable SwiftUI project and test harness, without real Jellyfin credentials or playback code.

## Scope
- Verify macOS, Xcode/iOS runtimes, Swift and Git; if missing, provide steps and mark `BLOCKED` rather than fabricate test results.
- Confirm `.gitignore` and `.claude/settings.json` deny rules exist **before** the first code commit (see `docs/WORKFLOW.md` → Git discipline).
- **User GUI step (Claude gives exact instructions, then waits):** create the project in Xcode → File › New › Project › iOS App. Product name `JellyfinMusic`, Interface SwiftUI, Language Swift, Testing System Swift Testing (with XCTest UI tests), Storage None, saved with the repo root as the save location and **"Create Git repository on my Mac" unchecked** (the repo already exists, and a nested repo must not be created). Xcode creates a `JellyfinMusic/` wrapper folder. Claude may move its contents up to the repo root (project paths are relative), then verifies with `xcodebuild -list`. Synchronized folders are the default. Claude never hand-edits `project.pbxproj`.
- Create the local package `Packages/JellyfinMusicCore` (one library + one test target, Swift 6 mode). **User GUI step:** add it to the app via File › Add Package Dependencies › Add Local, and link the library to the app target.
- Set deployment target iOS 18.0 via `Config/Shared.xcconfig` (user assigns the xcconfig to the project configurations in the GUI if needed). Per-developer team ID goes in gitignored `Config/Local.xcconfig`.
- Apply the concurrency model in `docs/ARCHITECTURE.md` (Swift 6 mode, default MainActor isolation in the app target).
- Create `scripts/build.sh` and `scripts/test.sh` (destination resolution, `-quiet`/`pipefail`, result bundle under `build/`). Create a `scripts/test-live.sh` stub that skips cleanly without env vars.
- Try to install an iOS 18.x (ideally 18.5) simulator runtime through Xcode › Settings › Components to match the test iPhone. If it isn't available for the installed Xcode, record that and use any installed runtime ≥ 18.0.
- Record the Apple developer account type (free personal team or paid program) and verify that the installed Xcode can deploy to the iOS 18.5 iPhone.
- Create `JellyfinMusic` iOS app, deployment iOS 18.0, proper bundle placeholder, system appearance, four tabs Home/Library/Downloads/Search and navigation placeholders. Start with Apple-native controls and accessible labels.
- Create minimal SwiftUI design primitives (colors/spacing) and a sample mock library preview, not hardcoded real server data.
- Establish simple models/protocol for Jellyfin client, mocks, dependency injection and initial tests without unnecessary abstractions.
- Evaluate current official Jellyfin Swift SDK compatibility and record the decision, but reserve live auth/server management for Phase 02.
- The Git repo and `.gitignore` already exist; extend `.gitignore` only if new generated artifacts appear. Keep `CLAUDE.md` and docs. Do not erase preexisting work.

## Acceptance and actual verification
- `xcodebuild -list` / valid project inspection; simulator build succeeds with actual destination. Use exact available SDK/simulator name, not a guessed device ID.
- Unit tests for mock service and model decoding pass (`swift test` for the package and `xcodebuild test` for the app, both via `scripts/test.sh`).
- Simulator launches with four functional tabs; switching tabs doesn't crash (covered by an XCUITest); basic VoiceOver labels present. Simulator screenshots (`xcrun simctl io booted screenshot`) may be used for Claude's own visual check.
- `git status` shows no build products, `xcuserdata`, `.DS_Store` or local config files.
- App does not ask for live credentials yet; no unimplemented audio/download features advertised as working.

## Manual user validation
- Open the project, run in a compatible Simulator, tap each tab, rotate/relaunch as applicable; confirm mock content and visual polish basics.
- When available, verify signing to the iPhone is feasible (not required for code-only phase approval if explicitly marked unverified).

## Out of scope
Real login, server switching, full music library sync, audio, downloads, widgets.
