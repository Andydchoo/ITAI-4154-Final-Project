# Phase 09 — Reliability, privacy, accessibility and personal release readiness

## Goal
Document, test and stabilize the fully integrated personal-use application; prepare for optional future public distribution without publishing.

## Scope
- Re-run end-to-end regression across server aliases/auth, complete library, search, playback under interruption, queues, pinned offline music, Smart Cache, playlists, favorites, shuffle, lyrics, widgets and settings.
- Privacy review: Keychain (accessibility class, non-synchronizable), TLS/ATS scopes and the recorded ATS matrix, per-alias HTTP opt-in, redactor coverage across all log/diagnostic paths, server/account isolation, server-side logout and storage deletion on logout, file protection classes, backup exclusion, no token in widget/App Group data, no tracking.
- Optional opt-in crash report design/implementation (off by default), local exportable redacted diagnostics; select provider only after privacy review/terms/consent behavior.
- Performance testing: large libraries, animation smoothness, memory pressure, artwork eviction, download recovery and battery/network usage.
- Accessibility: VoiceOver, Dynamic Type, sufficient contrast, reduced motion, touch target sizes and error messages.
- Update architecture/requirements/roadmap/progress, release-notes draft and physical-device test guide. Check code signing. Do not publish to App Store, upload private logs, or set up commercial accounts without approval.

## Acceptance and actual verification
- Full automated suite and actual simulator build pass; device/server integration test matrix completed or gaps listed. Known high-severity failures are not concealed as 'done'.
- User performs final smoke checklist and explicitly approves Phase 09; create final report and optional future roadmap (including CarPlay entitlement research) without auto-starting it.

## Manual user validation
- Fresh install/login; online streaming then interruption/reconnect; shuffle restore; playlists; downloaded playback in airplane mode; settings; widgets; toggle crash-report consent; export redacted diagnostics and inspect them.

## Out of scope
Public App Store submission, CarPlay implementation, collecting real users' analytics.
