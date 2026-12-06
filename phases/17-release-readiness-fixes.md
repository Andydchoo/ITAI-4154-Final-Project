# Phase 17 — Release-readiness fixes (repository work only)

## Goal
Fix the repository gaps that `docs/research/PUBLIC_RELEASE.md` (Phase 15) found, so the app is ready for a future public build if the user decides to publish one. This phase covers § 12 B steps 3, 4 and 6 and the error part of step 8. It submits nothing and needs no account.

## Decisions asked at the start (with options; the user's choice, roadmap 3)
Ask these before any edit. Don't decide them alone:
- **O7, disk-space reason:**
  - replace E174.1 with **85F4.1** (the current code only displays free space);
  - or add a real free-space check before downloads and declare both reasons.
- **E5, export compliance:** does the user agree to `ITSAppUsesNonExemptEncryption = NO`? The year-end self-classification question stays a legal one for the user (§ 7.5 E3).
- **O1, LRCLIB in a public build:** options a–d from § 10. The answer sets the LRCLIB wording at `SettingsView.swift:206` (N3).
- **O6, public pages and contact:** the URLs for the privacy policy, Terms of Use and support page, and the project contact. They must never be the user's personal email. If the pages don't exist yet, ask how the screen should behave without them, for example rows hidden until a URL is set or a build setting like the existing LRCLIB contact.
- **N4, unknown-server errors:** the wording and the cases to cover. Show the user the current messages first.
- **N1, app icon:** only if the user supplies original art. Claude doesn't design or generate the icon, and it must not resemble the Jellyfin logo (J2).

## Scope
- **Privacy manifest (O7):** `FinMusic/PrivacyInfo.xcprivacy`, including the manifest's comment, which describes intent rather than the code. Check that `FinMusicWidget/PrivacyInfo.xcprivacy` still matches what the widget uses: Phase 15 found it declares nothing and the widget reads no UserDefaults. If the user chooses the free-space check, it's package logic with tests and a visible behavior in Downloads.
- **Export compliance (E5):** add `ITSAppUsesNonExemptEncryption` to `Config/FinMusic-Info.plist`. This is a plist file edit, never a `project.pbxproj` edit. Check Apple's documentation on whether the widget extension (`FinMusicWidget/Info.plist`) needs the key too, and record the source.
- **LRCLIB wording (N3, after O1):** no build-setting or file names in user-facing text. If O1 is c ("no contact, no lookup"), the row explains that the lookup isn't available in this build, without developer terms.
- **About / Support / Privacy Policy / Terms screen (N2):** reached from Settings. It shows the app name, version and build, and links or rows chosen with O6. Mention Jellyfin only as interoperability ("for your Jellyfin server", `docs/research/PUBLIC_RELEASE.md` § 8.2 J1–J4), with no Jellyfin logo. Use SwiftUI `Link` or `openURL`; if the user chooses a `mailto:`, use the project contact only. Accessible labels and Dynamic Type.
- **Unknown-server errors (N4):** clearer sign-in and address errors for:
  - a public plain-HTTP server (ATS allows HTTP only on the local network, by design);
  - a server that isn't Jellyfin;
  - an unsupported or untested server version, if detectable from `/System/Info/Public`;
  - Quick Connect not supported.

  Keep the existing `ConnectionError` mapping and the redaction. No new endpoints beyond the verified ones.
- **Icon (N1):** only with user-supplied art. Adding images to `AppIcon.appiconset` is an asset-catalog file change; any Xcode GUI step is the user's.
- Update `docs/research/PUBLIC_RELEASE.md` § 9 with what changed, and keep `docs/ARCHITECTURE.md` current.

## Acceptance and actual verification
- `plutil -lint` passes on both privacy manifests and both Info.plists. The manifest declares exactly the reasons the code uses, checked with a grep for the APIs as in § 7.2.
- Package or app tests cover:
  - the error mapping for each N4 case, using mocked responses and no live server change;
  - the About screen's link rows: present only when configured, with no personal email in committed files;
  - the free-space check, if chosen.
- A UI test opens the About screen from Settings and passes the accessibility audit.
- `scripts/test.sh`, `scripts/build.sh` and the iPhone build pass. Report the exact commands and results.
- A grep of the user-facing strings finds no `FINMUSIC_PROVIDER_CONTACT`, `Local.xcconfig` or other developer terms.

## Manual user validation
- Re-sign in Xcode first: the free-team profile expires 2026-11-02.
- On the iPhone:
  - Settings › About shows the version and the chosen links; each link opens the right page, or the rows are hidden as chosen;
  - the LRCLIB row reads naturally with the current build settings;
  - adding a server with a public `http://` address, a non-Jellyfin address and a wrong port shows the new messages;
  - VoiceOver reads the About screen;
  - the largest text size fits.

## Out of scope
StoreKit and any paid tier (not chosen). App Store Connect, TestFlight, enrolling, uploads, privacy-label answers, EU trader status, hosting the public pages: all the user's. The stream header key (Phase 18). A fresh-install or VoiceOver sweep of the whole app (not chosen). Localization (N6). Changes to signing, targets or capabilities.
