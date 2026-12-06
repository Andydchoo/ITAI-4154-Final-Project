# Phase 08 — Widgets and operating-system integration polish

## Goal
Practical Home Screen and Lock Screen widgets without exposing private data or making unrealistic background claims.

## Scope
- WidgetKit extension(s) for supported display of current/recent track and convenient deep links; only add interactive controls if platform APIs/entitlements legitimately support them.
- **User GUI step:** add the Widget Extension target and the App Group capability in Xcode (Claude gives exact instructions). First verify that the user's signing account type supports App Groups.
- The app writes a lightweight, versioned `WidgetSnapshot.json` (a few KB: track/album/artist titles, playback state, server/account scope ID, deep-link targets, timestamp) plus a small pre-rendered artwork thumbnail to the App Group container. Writes are atomic and only happen on meaningful changes, followed by `WidgetCenter.shared.reloadTimelines(ofKind:)`. The widget **never** reads Keychain tokens, opens the main database, or makes network calls. Use placeholders while locked, stale or offline as appropriate.
- Interactive play/pause only via App Intents (e.g. `AudioPlaybackIntent`) if verified on iOS 18. An iOS 18 Control Center control is optional and needs user approval.
- Deep-link navigation for favorites, playlists or Now Playing; verify server/account scope.
- Re-check audio interruptions, Bluetooth/headset controls, AirPlay routes, remote command handling and iOS lifecycle safety across phases.
- CarPlay remains deferred, do not seek entitlement or implement UI.

## Acceptance and actual verification
- Widget target builds and runs. Unit tests for snapshot mapping/deep linking, stale state, schema-version mismatch, and an assertion that the snapshot contains no token or server URL credentials. Test on supported real iOS if possible; clearly report WidgetKit refresh limitations.

## Manual user validation
- Add widget to Home/Lock Screen, play/pause via app and observe widget update, tap to open correct location, test stale state/other server. Verify playback controls with locked phone.

## Out of scope
CarPlay, Apple Watch companion, guaranteed real-time widget refresh.
