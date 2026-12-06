# Phase 15 — Public-release readiness research (no submission)

## Goal
Produce a cited checklist of what a possible public release of FinMusic would require, so the user can decide later. Nothing is submitted, purchased, registered or uploaded.

## Scope
- Write `docs/research/PUBLIC_RELEASE.md`. Every claim has a URL and the date it was read. Separate verified facts, inferences and open questions.
- Topics:
  - **Apple Developer Program:** what the paid membership adds over the free team (7-day profiles, TestFlight, App Store, managed capabilities such as CarPlay), individual vs organization enrollment, and the consequences for the bundle ID and App Group (`group.com.AC.FinMusic`) when moving teams. Look up the current price on Apple's site, with the date.
  - **App Review Guidelines** relevant to a Jellyfin client: apps that stream media from a user's own server, 4.2 minimum functionality, demo-account requirements for review (a reviewer needs a reachable server), 5.2 intellectual property (the "Jellyfin" name and logo, the Apple Music-inspired design), and the local-network usage text.
  - **Privacy:** the App Store privacy "nutrition label" answers based on what FinMusic actually collects (verified from the code and `PrivacyInfo.xcprivacy`), the privacy policy URL requirement, required-reason APIs already declared (CA92.1, C617.1, E174.1), MetricKit opt-in, the diagnostics export, and the export-compliance (encryption) question.
  - **Third parties:** LRCLIB terms, licensing of the lyrics it serves, attribution, rate limits, and the required contact/User-Agent. The personal `FINMUSIC_PROVIDER_CONTACT` would need a project address (the user's decision, never the user's personal email in committed files). The Jellyfin SDK license, if the SDK is used, and the Jellyfin trademark/branding guidance.
  - **Product readiness gaps:** sign-in UX for strangers' servers, onboarding, localization (English only now), support contact, crash-report wording, and the items still NOT VERIFIED.
- Read code and configuration to answer factual questions. Don't change them. Never read or print `Config/Local.xcconfig`, `.env*` or the user's email.
- Ask the user any product question with options. Don't decide alone.

## Acceptance and actual verification
- `docs/research/PUBLIC_RELEASE.md` exists with citations, dates, an ordered "if you decide to publish" checklist, and a "could not verify" list. `docs/RELEASE_NOTES.md` › "Before any public distribution" links to it.
- Docs-only change. No account, purchase, submission, TestFlight, upload or contact with a third party.

## Manual user validation
- The user reads the report and answers its open questions. Approval doesn't authorize publishing.

## Out of scope
Enrollment, App Store Connect, TestFlight, submitting, writing a final privacy policy for publication, contacting LRCLIB or Apple.
