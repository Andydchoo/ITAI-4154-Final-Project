# Phase 14 — CarPlay research and design (no implementation)

## Goal
Produce a verified, cited research report and design note for a possible future CarPlay audio app, so that the user can decide whether and when to pay for the Apple Developer Program for it. No code, no entitlement request, no account changes.

## Scope
- Write `docs/research/CARPLAY.md`. Cite every claim with the Apple URL and the date it was read (and the document date where Apple gives one). Clearly separate **verified**, **inferred** and **could not verify** statements.
- Topics:
  - **Entitlement:** `com.apple.developer.carplay-audio` (CarPlay framework, iOS 14+) vs the deprecated `com.apple.developer.playable-content`; whether audio and other CarPlay entitlements can be combined.
  - **Account:** whether the request at developer.apple.com/carplay (sign-in required) is possible with a free personal team, or needs a paid Apple Developer Program membership. Cover the managed-capability flow (Certificates, Identifiers & Profiles › Identifiers › Capability Requests, Account Holder role), the CarPlay Entitlement Addendum, and the review criteria Apple publishes. Also cover whether the CarPlay Simulator can run the app before the entitlement is granted (Apple: "Simulator can't display your CarPlay-enabled app unless it has the necessary entitlements").
  - **Guidelines** (CarPlay Developer Guide, October 2026 edition, and HIG for CarPlay): all flows without the iPhone; never asking the driver to pick up the phone (sign-in errors); no lyrics on the CarPlay screen; template depth (5 for audio), tab limit (4 for audio), 12-item list limit in some cars, locked-iPhone data access.
  - **Templates:** `CPTabBarTemplate`, `CPListTemplate` (with images, `showsDisclosureIndicator`, item limits), `CPGridTemplate`, `CPNowPlayingTemplate.shared` (Up Next / playback-rate / custom buttons, `allowsMiniPlayer` on iOS 27), and what is available on iOS 18.0, the deployment target.
  - **FinMusic fit (read the code, don't change it):**
    - the SwiftUI `App` + `WindowGroup` lifecycle and a `UIApplicationSceneManifest` with a CarPlay scene (`CPTemplateApplicationSceneDelegate`);
    - launching on the CarPlay screen only, without the iPhone window: how `AccountsModel`, `LibraryModel`, `PlaybackCoordinator`, `PlaybackSystem` and the queue restore would be bootstrapped outside `FinMusicApp`;
    - mapping `MPNowPlayingInfoCenter`/`MPRemoteCommandCenter` (already in `PlaybackSystem`) to the now playing template;
    - browsing from the local SQLite library (Recently Played, Playlists, Albums, Downloads) with artwork from `ArtworkPipeline`;
    - offline and "Offline · not downloaded" states without asking the driver to use the phone;
    - Keychain (`AfterFirstUnlockThisDeviceOnly`) and file protection (`completeUntilFirstUserAuthentication`) while locked; Siri / App Selection (`INPlayMediaIntent`) as a separate, optional item.
  - A proposed phased implementation plan (scene, browse lists, now playing, Up Next, testing in the CarPlay Simulator and a real car), with the GUI/account steps that would be the user's. Marked as a proposal, not approved scope.
- Ask the user about any product question that comes up (e.g. which tabs CarPlay should show). Don't decide it alone.

## Acceptance and actual verification
- `docs/research/CARPLAY.md` exists, with citations, dates and an explicit "could not verify" list. `docs/ARCHITECTURE.md` links to it; nothing in it is presented as implemented.
- No code, entitlement, Info.plist or project change. `git diff --stat` shows docs only. Tests aren't needed, but state that.

## Manual user validation
- The user reads the report and answers the open questions. Approval means the report is acceptable, not that CarPlay is approved for implementation.

## Out of scope
Any CarPlay code, an entitlement request, a paid membership, signing changes, contacting Apple.
