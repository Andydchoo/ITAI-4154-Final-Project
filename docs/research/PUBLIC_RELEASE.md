# FinMusic public release: readiness research and checklist (Phase 15)

**Status:** research only. Nothing in this document has been done. No enrollment, purchase, App Store Connect record, TestFlight build, submission, upload or registration exists. No code, project, Info.plist, privacy manifest, entitlement or signing setting was changed.
**Written:** 2026-10-29 (Phase 15), from the sources in § 1 and from reading FinMusic's code and configuration at `phase-14-approved` (`d96d169`). The author didn't sign in to any account, and didn't contact Apple, LRCLIB, the Jellyfin project or anyone else. The only network use was reading public web pages.
**Purpose:** to help the user decide whether, when and how to publish FinMusic. **This report doesn't authorize publishing.**

## Labels used for each statement

- **[V] verified:** read in the cited source on the date given, or observed directly in FinMusic's code or configuration (file and line given).
- **[I] inferred:** follows from verified statements or from the code, but no source says it in so many words.
- **[O] open:** a decision that belongs to the user. § 10 collects them.
- **[C] could not verify:** no source was found, or checking would need something this phase doesn't allow (signing in, contacting someone, changing the project). § 11 collects them.

## Contents

1. Sources
2. Summary for the decision
3. The user's answers (2026-10-29)
4. Apple Developer Program
5. App Review Guidelines for a Jellyfin client
6. Subscriptions, and what a paid tier could contain
7. Privacy: nutrition label, manifest, policy, diagnostics, encryption
8. Third parties: LRCLIB and Jellyfin
9. Product readiness gaps
10. Open questions for the user
11. Could not verify
12. If you decide to publish: ordered checklist

---

## 1. Sources

All were read on **2026-10-29**, about 21:45–22:25 UTC. Apple documentation pages drawn by JavaScript were read through their public JSON (`https://developer.apple.com/tutorials/data/documentation/<path>.json`), which holds the same text. Other pages were downloaded with `curl` into the session scratchpad (never the repository) and searched. Pages marked "(fetch tool)" were read through a fetch tool that returns a quoted summary, not the raw page. "No date" means the page shows no document date. Apple pages carry only a "© 2026" footer.

**Apple: membership and accounts**

| ID | Source | URL | Document date |
|---|---|---|---|
| A1 | Apple Developer Program: What you need to enroll (fetch tool) | https://developer.apple.com/programs/enroll/ | No date |
| A2 | Apple Developer Program overview (fetch tool) | https://developer.apple.com/programs/ | No date |
| A3 | Developer Account Help: Developer account overview (target of `/support/compare-memberships/`) (fetch tool, and `curl`) | https://developer.apple.com/help/account/basics/about-your-developer-account | No date |
| A4 | Developer Account Help: Program enrollment | https://developer.apple.com/help/account/membership/program-enrollment | No date |
| A5 | Developer Account Help: Register an App ID | https://developer.apple.com/help/account/identifiers/register-an-app-id | No date |
| A6 | Developer Account Help: Register an app group | https://developer.apple.com/help/account/identifiers/register-an-app-group | No date |
| A7 | FinMusic's CarPlay report, § 4 (statements A4–A7 and sources S6, S8, S9 there, read 2026-10-29) | `docs/research/CARPLAY.md` | 2026-10-29 |

**Apple: review, App Store Connect, distribution**

| ID | Source | URL | Document date |
|---|---|---|---|
| R1 | **App Review Guidelines** | https://developer.apple.com/app-store/review/guidelines/ | **"Last Updated: October 16, 2026"** |
| R2 | App Store Connect Help: Platform version information (Support URL, Copyright, App Review sign-in) | https://developer.apple.com/help/app-store-connect/reference/app-information/platform-version-information | No date |
| R3 | App Store Connect Help: App information (Privacy Policy URL, Age Rating) | https://developer.apple.com/help/app-store-connect/reference/app-information/app-information | No date |
| R4 | App Store Connect Help: Age ratings values and definitions | https://developer.apple.com/help/app-store-connect/reference/app-information/age-ratings-values-and-definitions | No date |
| R5 | Upcoming requirements | https://developer.apple.com/news/upcoming-requirements/ | Entries "Since April 28, 2026", "Since January 31, 2026" |
| R6 | App Store Connect Help: TestFlight overview | https://developer.apple.com/help/app-store-connect/test-a-beta-version/testflight-overview | No date |
| R7 | TestFlight page | https://developer.apple.com/testflight/ | No date |
| R8 | App Store Connect Help: EU Digital Services Act trader requirements | https://developer.apple.com/help/app-store-connect/manage-compliance-information/manage-european-union-digital-services-act-trader-requirements | No date |
| R9 | App Store Connect Help: Sign and update agreements (Paid Apps Agreement) | https://developer.apple.com/help/app-store-connect/manage-agreements/sign-and-update-agreements | No date |
| R10 | Auto-renewable subscriptions (App Store page) | https://developer.apple.com/app-store/subscriptions/ | No date |
| R11 | App Store Small Business Program | https://developer.apple.com/app-store/small-business-program/ | No date |

**Apple: privacy, encryption, local network**

| ID | Source | URL | Document date |
|---|---|---|---|
| P1 | App privacy details on the App Store | https://developer.apple.com/app-store/app-privacy-details/ | No date |
| P2 | Describing use of required reason API | https://developer.apple.com/documentation/bundleresources/describing-use-of-required-reason-api | No date |
| P3 | `NSPrivacyAccessedAPIType` (the categories, their APIs and reason codes; read as structured term lists, so each code is paired with its own text) | https://developer.apple.com/documentation/bundleresources/app-privacy-configuration/nsprivacyaccessedapitypes/nsprivacyaccessedapitype | No date |
| P4 | Complying with encryption export regulations | https://developer.apple.com/documentation/security/complying-with-encryption-export-regulations | No date |
| P5 | `ITSAppUsesNonExemptEncryption` | https://developer.apple.com/documentation/bundleresources/information-property-list/itsappusesnonexemptencryption | No date |
| P6 | App Store Connect Help: Overview of export compliance | https://developer.apple.com/help/app-store-connect/manage-app-information/overview-of-export-compliance | No date |
| P7 | `NSLocalNetworkUsageDescription` | https://developer.apple.com/documentation/bundleresources/information-property-list/nslocalnetworkusagedescription | No date |
| P8 | TN3179: Understanding local network privacy | https://developer.apple.com/documentation/technotes/tn3179-understanding-local-network-privacy | No date |

**Third parties**

| ID | Source | URL | Document date |
|---|---|---|---|
| T1 | **LRCLIB API documentation** (Markdown, and `llms.txt` index) | https://lrclib.net/docs.md and https://lrclib.net/llms.txt | HTTP `Last-Modified` **2026-10-29 03:17 UTC** (changed the same day; see § 8.1) |
| T2 | LRCLIB `/terms`, `/privacy`, `/developers`, `/db-dumps` | https://lrclib.net/terms (and the others) | Observed: each returns only the 1 KB JavaScript app shell. The app bundle contains the API docs but no terms text |
| T3 | LRCLIB server repository | https://github.com/tranxuanthang/lrclib | Repository license shown: MIT |
| T4 | **Jellyfin branding guidelines** | https://jellyfin.org/docs/general/contributing/branding/ | No date. Site content "licensed CC-BY-ND-4.0" |
| T5 | Jellyfin server repository | https://github.com/jellyfin/jellyfin | License shown: GPL-2.0 |
| T6 | Jellyfin UX assets repository | https://github.com/jellyfin/jellyfin-ux | License shown: CC-BY-SA-4.0 |
| T7 | Jellyfin clients page | https://jellyfin.org/downloads/clients/ | No date |

**Comparable apps on the App Store** (fetch tool; listings change, so these show only what the listing said that day)

| ID | App | URL | What was read |
|---|---|---|---|
| M1 | Finamp | https://apps.apple.com/us/app/finamp/id1574922594 | Subtitle "Jellyfin Music Player"; seller an individual's name; "The developer does not collect any data from this app." |
| M2 | Swiftfin (official Jellyfin app) | https://apps.apple.com/us/app/swiftfin/id1604098728 | Seller an individual's name; "does not collect any data"; "To use the app, you must have a Jellyfin server set up and running." |
| M3 | Manet Music | https://apps.apple.com/us/app/-/id6470928235 | Subtitle "Your music player for Jellyfin"; seller an organization; one IAP "Manet+ $9.99", "an optional subscription to unlock custom app icons and support development"; CarPlay and offline described as standard features; privacy: diagnostics (crash, performance, other) not linked to the user |
| M4 | Infuse | https://apps.apple.com/us/app/infuse-video-player/id1136220934 | Infuse Pro monthly $1.99, yearly $16.99, lifetime $99.99; Pro adds formats, Dolby/DTS audio, cloud services, sync between devices; connecting to Jellyfin is free |
| M5 | Plexamp | https://apps.apple.com/us/app/plexamp/id1500797510 | Plex Pass monthly $6.99, yearly $69.99, lifetime $979.00 |

**Local, observed** (read, not changed): `FinMusic/PrivacyInfo.xcprivacy`, `FinMusicWidget/PrivacyInfo.xcprivacy`, `Config/FinMusic-Info.plist`, `Config/Shared.xcconfig`, `FinMusic/FinMusic.entitlements`, `FinMusicWidgetExtension.entitlements`, `Packages/JellyfinMusicCore/Package.swift`, `FinMusic/Assets.xcassets/AppIcon.appiconset/`, the build settings in `project.pbxproj` (read with `grep`; team ID redacted in the output), and the Swift sources named in each statement. `Config/Local.xcconfig`, `.env*` and signing files were **not** read.

---

## 2. Summary for the decision

1. **Account:** publishing needs the paid Apple Developer Program, **US$99 per membership year** (A1, A2, read 2026-10-29). As an individual, **your legal name is shown as the seller** (A1, A4). The free team can't use App Store Connect or TestFlight (A3).
2. **Review:** no guideline forbids a client for the user's own media server, and comparable Jellyfin clients are on the App Store (M1–M3). The main review risks for FinMusic are:
   - a reviewer needs a **working demo account on a reachable server** (2.1). You chose a separate small server;
   - the **Apple Music-inspired look** (5.2.5);
   - **third-party lyrics** from LRCLIB (5.2.1, 5.2.2);
   - one **undocumented AVFoundation key** used for stream authentication (2.5.1).
3. **Subscriptions** (your goal) add the Paid Apps Agreement, banking and tax, a subscription screen with prescribed details, Terms of Use and privacy links, and "ongoing value" (3.1.2(a)). Earning money also points toward **EU "trader" status**. For an individual trader, Apple publishes an address (or P.O. box), phone and email on the EU product pages (R8).
4. **Privacy:** FinMusic sends nothing to its developer. A "Data Not Collected" label is plausible, and two comparable clients show it (M1, M2). Two items need your decision: LRCLIB lookups, and any support process that receives diagnostics files.
5. **Privacy manifest finding:** the declared disk-space reason **E174.1** doesn't match what the code does. FinMusic only **displays** free space ("Available on iPhone"), which is reason **85F4.1** (§ 7.2). Apple rejects uploads with undeclared reasons (P2), so fix this before any upload. It wasn't changed in this phase.
6. **Missing before any submission:**
   - an **app icon image** (*done in Phase 22, 2026-11-09: `Design/AppIcon/`, `FinMusic/Assets.xcassets/AppIcon.appiconset/`*);
   - an in-app **privacy policy link**, a **support** contact and a **Terms of Use** link;
   - public web pages for them;
   - a StoreKit subscription;
   - the reviewer server;
   - a decision on LRCLIB.
7. **Branding:** don't use Jellyfin's name or logo in the app name or icon. "a Jellyfin client" in a subtitle or description is what Jellyfin recommends (T4). You chose to keep "FinMusic".

---

## 3. The user's answers (asked with options, 2026-10-29)

| Question | Answer |
|---|---|
| Distribution goal the checklist is ordered for | **"Free app store app with in-app subscriptions"** (typed by the user) |
| Enrollment type | **"Individual"** |
| LRCLIB contact for a public build | **"Decide later"** (§ 10, O1) |
| App name, given Jellyfin's branding guidance | **"Keep FinMusic"** |
| What the subscription would unlock | **"Future CarPlay support"**, and: *"Help me decide what is a reasonable feature to include in the paid tier that wont anger or annoy customers that it isnt just included for free."* (§ 6.3 answers this; the choice stays open, O2) |
| Reviewer server approach | **"Separate small server"** |

These answers shape the report. **None of them authorizes enrolling, paying, building or submitting anything.**

---

## 4. Apple Developer Program

| # | Statement | Label | Source |
|---|---|---|---|
| D1 | **Price:** "The Apple Developer Program is 99 USD per membership year. Prices may vary by region and are listed in local currency during the enrollment process." The overview page says "$99 annual membership". | V (2026-10-29) | A1, A2 |
| D2 | "If you're enrolling using the Apple Developer app, membership is provided on an annual basis as an auto-renewable subscription that renews until cancelled." On the web, an individual paying by credit card "must use your own credit card", or enrollment is delayed and a government photo ID is requested. | V | A4 |
| D3 | **Free team limits:** "You can register up to 10 App IDs, which expire after 7 days", up to 3 devices (7 days), and up to 3 apps per device. "Provisioning profiles … will expire 7 days from issuance." | V | A3 |
| D4 | **What paid adds:** "Once you're enrolled, you'll be able to access additional resources, like Certificates, Identifiers & Profiles and App Store Connect — a suite of tools that allows you to submit and manage your apps for beta testing and distribution". The overview lists "Invite testers and manage beta builds with TestFlight" and "Distribute your apps … on Apple platforms". | V | A3, A2 |
| D5 | Managed capabilities such as **CarPlay audio** need the Account Holder in Certificates, Identifiers & Profiles, so a free account can't request them. Siri is paid-only. App Groups and Background Modes also work on the free tier. | V / I as recorded there | A7 (CarPlay report A4–A7) |
| D6 | **Individual:** "your personal legal name will be listed as the seller on the App Store". Requirements: an Apple Account with two-factor authentication, the legal age of majority, and your legal name (no alias or company name). "P.O. boxes are not accepted" for the enrollment address. | V | A4, A1 |
| D7 | **Organization:** needs a legal entity (no DBAs or trade names), a **D-U-N-S Number** ("free in most jurisdictions"), legal binding authority, a work email on the organization's domain, and a public, functional website. The entity's name is the seller. | V | A4, A1 |
| D8 | Fee waivers exist only for nonprofits, accredited educational institutions and government entities. | V | A1 |
| D9 | Your choice "Individual" meets everything FinMusic would need, CarPlay included (the Account Holder is the member). | I | D5, D6 |
| D10 | **Moving FinMusic to the paid team:** registering an App ID or app group needs the Account Holder or Admin, in Certificates, Identifiers & Profiles or from Xcode ("Alternatively, you can create app groups when you enable app groups in Xcode"). Neither page says whether an identifier first used by a free personal team can be registered by a new paid team. | V (steps), C (transfer) | A5, A6 |
| D11 | Free-team App IDs expire after 7 days (D3), so `com.AC.FinMusic`, `com.AC.FinMusic.FinMusicWidget` and `group.com.AC.FinMusic` will probably be free to register under the paid team. If Xcode refuses one, change the bundle ID prefix and the group (the app derives the group from a build setting; see `docs/PROGRESS.md` › Known risks). Nothing is published yet, so a new identifier affects no users. The catch: existing local data on your iPhone sits in the old container, so a reinstall under a new ID starts empty. | I | D3, code |
| D12 | **Current signing (observed):** automatic signing, a personal team, bundle IDs `com.AC.FinMusic` and `com.AC.FinMusic.FinMusicWidget`. Both targets have only the App Group entitlement. iPhone only (`TARGETED_DEVICE_FAMILY = 1`), portrait only, version 1.0 (1). | V | `project.pbxproj`, entitlements |
| D13 | **Small Business Program:** developers new to the App Store, or with up to US$1 million in proceeds the prior year, can qualify for a **15 %** commission on paid apps and In-App Purchases. It needs enrollment in that program, listing all associated developer accounts. | V | R11 |

---

## 5. App Review Guidelines for a Jellyfin client

The guidelines were read in full on 2026-10-29 (R1, "Last Updated: October 16, 2026"). Quotes are exact.

| # | Topic and guideline | What it says | What it means for FinMusic | Label |
|---|---|---|---|---|
| G1 | **Streaming from the user's own server** | No guideline mentions media servers, personal libraries or self-hosting (the downloaded text was searched for "media server", "self-host", "personal media", "your own server", "own library", "Jellyfin", "Plex", "NAS": no matches except "com*plex*"). **5.2.3**: apps shouldn't "save, convert, or download media from third-party sources (such as Apple Music, YouTube, SoundCloud, Vimeo, etc.) without explicit authorization from those sources." | FinMusic plays and downloads only from a server the user signs in to with their own account. That is the user's own source, not a third-party service like those named. The official Jellyfin app and third-party Jellyfin music clients are on the App Store (T7, M1–M3). Explain this in the review notes | V (text), I (application) |
| G2 | **4.2 Minimum functionality** | "Your app should include features, content, and UI that elevate it beyond a repackaged website." **4.2.3(i)**: "Your app should work on its own without requiring installation of another app to function." | FinMusic is a full native app (library, offline, widgets, lyrics). It needs a server, not another app on the iPhone. Low risk; same pattern as M1–M3 | V (text), I |
| G3 | **2.1(a) Demo account** | "include demo account info (and turn on your back-end service!) if your app includes a login. If you are unable to provide a demo account due to legal or security obligations, you may include a built-in demo mode in lieu of a demo account with prior approval by Apple." App Store Connect: the demo account "is used during the App Review process and **must not expire**." | Reviewers can't reach a home network. **Your choice: a separate small server** with a reviewer account, reachable over public HTTPS with a valid certificate, holding only music you have the rights to (royalty-free or your own). It has to stay up for every review, updates included | V (R1, R2), I |
| G4 | **2.1 placeholder text** | "placeholder text, empty websites, and other temporary content should be scrubbed before submission." | Settings shows developer text when the LRCLIB contact is empty: "…needs a contact address in this build (FINMUSIC_PROVIDER_CONTACT in Config/Local.xcconfig)…" (`FinMusic/Views/SettingsView.swift:206`). A public build needs user-facing wording, or no row at all | V (code), I |
| G5 | **5.2.1 Intellectual property** | "Don't use protected third-party material such as trademarks … without permission, and don't include misleading … names, or metadata". **4.1(c)**: "You cannot use another developer's icon, brand, or product name in your app's icon or name, without approval from the developer." | Don't put "Jellyfin" or the Jellyfin logo in FinMusic's name or icon (also § 8.2). Mentioning it in the description is how comparable apps work (M1 subtitle "Jellyfin Music Player", M3 "Your music player for Jellyfin") | V, I |
| G6 | **5.2.5 Apple products** | "Don't create an app that appears confusingly similar to an existing Apple product, interface (such as Finder), app (such as the App Store, iTunes Store, or Messages) or advertising theme." | FinMusic's design is inspired by Apple Music (product requirements). Using standard SwiftUI controls is expected. The risk is an overall look a reviewer finds "confusingly similar". Mitigate: an original icon, FinMusic's own accent and naming, no Apple Music wording or imagery, and screenshots that don't imitate Apple Music's marketing. Only App Review can judge this | V (text), I, C |
| G7 | **2.3.9 Screenshots** | "You are responsible for securing the rights to use all materials in your app icons, screenshots, and previews, and you should display fictional account information instead of data from a real person." **2.3.8**: metadata must suit a 4+ audience. | Real album covers and song names in screenshots are third-party copyrighted works. Use the bundled sample library (`-FinMusicMockLibrary sample`, generated placeholder art) and a fictional server name | V (text), I |
| G8 | **2.5.1 Public APIs** | "Apps may only use public APIs". | Streams authenticate with the `"AVURLAssetHTTPHeaderFieldsKey"` asset option (`AVQueuePlayerEngine.swift:80`), which isn't in the public SDK headers (`docs/ARCHITECTURE.md`, Phase 04). Whether App Review detects or rejects it is unknown. The public alternative is an `AVAssetResourceLoaderDelegate` (same section). Decide before submission (O8) | V (text, code), C (enforcement) |
| G9 | **2.5.4 Background services** | "Multitasking apps may only use background services for their intended purposes: VoIP, audio playback, …" | `UIBackgroundModes` = `audio`, used for music playback (`Config/FinMusic-Info.plist`) | V |
| G10 | **4.8 Login services** | Another login option isn't needed if "Your app is a client for a specific third-party service and users are required to sign in to their mail, social media, or other third-party account directly to access their content." | FinMusic signs in to the user's own Jellyfin account, with no third-party or social login. Sign in with Apple isn't required | V (text), I |
| G11 | **5.1.1(v) Account sign-in and deletion** | "If your app supports account creation, you must also offer account deletion within the app." | FinMusic creates no accounts (it signs in to existing Jellyfin accounts). In-app account deletion doesn't apply. Remove Server already deletes the local data | V (text), I |
| G12 | **1.5 Developer information**; App Store Connect Support URL | "Make sure your app and its Support URL include an easy way to contact you". The Support URL "must lead to actual contact information (legal address, email address, telephone number), as may be required by local law". | A public support page with a project contact (never your personal email in committed files) is needed. FinMusic has no support or About screen today (§ 9) | V, I |
| G13 | **5.1.1(i) Privacy policy** | "All apps must include a link to their privacy policy in the App Store Connect metadata field and within the app in an easily accessible manner." App Store Connect: Privacy Policy URL "Required for iOS and macOS apps." | FinMusic has no privacy-policy link in the app (§ 9). A public page is needed (§ 7.4) | V (R1, R3), V (code search) |
| G14 | **5.1.1(ii) Purpose strings**; local network | "Ensure your purpose strings clearly and completely describe your use of the data." `NSLocalNetworkUsageDescription`: "Any app that uses the local network, directly or indirectly, should include this description." Outgoing TCP connections to local hosts need permission, for every API including `URLSession`. | FinMusic's text: **"FinMusic connects to your Jellyfin server on your local network."** (`Config/FinMusic-Info.plist`). It states the purpose. FinMusic doesn't browse Bonjour or use multicast (no `NWBrowser`, `NetService` or multicast in the sources), so it needs neither `NSBonjourServices` nor the multicast entitlement | V (R1, P7, P8, code), I |
| G15 | **5.1.2(i) Data sharing** | "You must clearly disclose where personal data will be shared with third parties … and obtain explicit permission before doing so." | LRCLIB is off by default. When it's on, it sends title, artist, album and length, and the Settings footer discloses this (`SettingsView.swift:204`). **Phase 17 (user decision):** the footer was shortened to "Asks LRCLIB (lrclib.net) when your server has none, sending only song details." It no longer lists the four fields; recheck against this guideline before a build with a contact is submitted. **Phase 27 (user decision, 2026-11-11):** shortened again to "Asks lrclib.net, sending only song details." (one line; the switch above it is still "Find Missing Lyrics on LRCLIB"). The user first asked to remove it and, told that it is the app's only disclosure for this lookup, chose to keep this line. The recheck before a build with a contact still stands. Whether song metadata counts as "personal data" isn't settled | V (text, code), I |
| G16 | **2.2 Beta testing** | "Any app submitted for beta distribution via TestFlight should be intended for public distribution and should comply with the App Review Guidelines." | TestFlight is a step toward the App Store, not a private distribution channel | V |
| G17 | **5.6.2 Developer identity** | "Your representation of yourself, your business, and your offerings … must be accurate." | Matches D6: the seller is your legal name | V |
| G18 | **SDK minimum** | "Since April 28, 2026 Apps uploaded to App Store Connect must be built with Xcode 26 or later using an SDK for iOS 26". | The installed Xcode 27.1 (27A9275) meets this. The deployment target can stay iOS 18.0 | V (R5, `xcodebuild -version`) |
| G19 | **Age rating** | Required for every app (R3). The new age-rating questions have applied since January 31, 2026 (R5). The questions include "Unrestricted Web Access", "User-Generated Content" and "Profanity or Crude Humor" (R4). | FinMusic has no web browsing, social or chat features. Music, artwork and lyrics come from the user's own server, or from LRCLIB when it's on, and may contain explicit lyrics. How to answer for third-party lyrics is an open item (O9) | V (R3–R5), I |

---

## 6. Subscriptions, and what a paid tier could contain

### 6.1 Rules (verified)

| # | Statement | Source |
|---|---|---|
| S1 | **3.1.1:** "If you want to unlock features or functionality within your app, (by way of example: subscriptions, …, access to premium content, or unlocking a full version), you must use in-app purchase." License keys and other unlock mechanisms aren't allowed. "you should make sure you have a restore mechanism for any restorable in-app purchases." | R1 |
| S2 | **3.1.2(a):** "If you offer an auto-renewable subscription, you must provide ongoing value to the customer, and the subscription period must last at least seven days and be available across all of the user's devices." Examples include "apps that offer consistent, substantive updates" and "software as a service". | R1 |
| S3 | **3.1.2(c):** "Before asking a customer to subscribe, you should clearly describe what the user will get for the price." The sign-up screen must show: "Subscription name and duration, and the content or services provided", the "Full renewal price, shown clearly and prominently, and localized", and "A way for current subscribers to sign in or restore purchases". "your app and App Store metadata must include links to your Terms of Use and Privacy Policy." | R1, R10 |
| S4 | **Paid Apps Agreement:** "To sell your apps on the App Store or offer In-App Purchases, the Account Holder must sign the Paid Apps Agreement." Once accepted, "you can't undo this action". Banking and tax information are separate App Store Connect sections. | R9 |
| S5 | **EU trader:** Apple's listed factors include "Whether you make revenue as a result of your app, for example if your app includes In-App Purchases". "if you're a hobbyist and you developed your app with no intention of commercializing it, you may not be considered a trader." **Individual traders** enter, for display on EU product pages: "Address or P.O. Box", "Phone number", "Email address". Everyone must declare a status, even without EU distribution. "If you're not a trader, consumers in the EU will be informed that consumer rights … won't apply". Apple: "Apple can't determine whether you're a trader" (informational, not legal advice). | R8 |
| S6 | FinMusic has no StoreKit code, paywall or entitlement check today (no `import StoreKit` in the sources). | code |

### 6.2 What the rules imply (inferred)

- **I1:** With subscriptions, FinMusic earns revenue, so by Apple's factors (S5) you would probably be a **trader**. As an individual, that means an address (a P.O. box is allowed) and a phone number and email address are **shown publicly** on EU product pages. The alternative is to leave the EU storefronts out. Either way, a status must be declared (O4).
- **I2:** "Ongoing value" (S2) is easiest to argue for features that keep receiving substantive updates. A tier that unlocks a fixed feature set may face questions. A **one-time "lifetime" unlock** (a non-consumable IAP, as Infuse and Plexamp also offer, M4, M5) isn't a subscription, so 3.1.2(a) doesn't apply to it. You can offer both.
- **I3:** StoreKit 2 can check purchases on the device, so FinMusic still needs no server of its own. Apple's privacy page: "You are not responsible for disclosing data collected by Apple" (P1). If no server of yours receives purchase data, purchases needn't appear on the privacy label (§ 7.1).
- **I4:** Never put the **LRCLIB lyrics lookup** in a paid tier. **5.2.2** requires permission "If your app uses, accesses, **monetizes access to**, or displays content from a third-party service" (R1). No LRCLIB terms granting that were found (§ 8.1).
- **I5:** A CarPlay feature behind a paywall depends on Apple granting the entitlement first. The CarPlay Entitlement Addendum isn't public, so whether it restricts paid gating couldn't be checked (§ 11; CarPlay report § 9).

### 6.3 What would feel fair: options for your decision (proposal, not a decision)

You asked which paid features won't annoy people who expect them to be free. The comparables (read 2026-10-29) show the pattern:
- free Jellyfin clients keep playback, offline and CarPlay free: Manet lists CarPlay and offline as standard, and its Manet+ unlocks "custom app icons and support development" (M3); Finamp and Swiftfin are free (M1, M2);
- paid tiers that people accept add genuinely extra things: Infuse Pro adds formats, cloud sources and sync between devices, and connecting to Jellyfin stays free (M4);
- both big ones offer a lifetime option (M4, M5).

**Guidelines for a tier that doesn't annoy** (inferred from the above):
1. **Never take away what 1.0 already does.** Everything in `docs/RELEASE_NOTES.md` stays free: playback, the library, downloads and Smart Cache, server lyrics, widgets, several servers, quality settings. Guideline 3.1.2(a) makes the same point for apps that move to subscriptions: "you should not take away the primary functionality existing users have already paid for." FinMusic has no paying users yet, but the same expectation applies to features people already know as free.
2. **Charge for new things that cost you something:** features that need the paid membership or ongoing work.
3. **Offer a lifetime unlock next to monthly and yearly**, so people who dislike subscriptions have a choice.
4. **No nagging:** one clear screen in Settings and an occasional, dismissible mention. Apple disallows custom review prompts too (5.6.1).

**Candidate options:**

| Option | What's paid | Fairness | Review fit |
|---|---|---|---|
| **A. Supporter tier** | Nothing is locked. Supporters get cosmetic extras: alternate app icons, extra accent colors or themes, a "supporter" badge | Least likely to annoy (Manet's model, M3) | "Ongoing value" rests on "consistent, substantive updates" (S2). Fits a lifetime IAP or tip best |
| **B. FinMusic+ with new features** | **CarPlay when it exists** (your choice), plus later extras that are clearly beyond 1.0: alternate icons and themes, Siri and Shortcuts actions, listening statistics from the local history | Fair if 1.0's features stay free. Some users will point out that Manet's CarPlay is free | Good. Each new feature adds value; depends on the CarPlay entitlement (I5) |
| **C. A + B, with lifetime** | B's features, with monthly, yearly and a **lifetime** unlock | Fairest paid option: no forced subscription | Lifetime is a non-consumable, outside 3.1.2(a) |

**Recommendation (yours to decide, O2): option C.** Keep everything that works today free. Put CarPlay (once it exists) and cosmetic extras in FinMusic+, sold monthly, yearly and as a lifetime unlock. Keep lyrics, downloads and audio quality out of the paid tier.

---

## 7. Privacy: nutrition label, manifest, policy, diagnostics, encryption

### 7.1 App Store privacy details ("nutrition label")

**Apple's definitions (V, P1, read 2026-10-29):**
- "'Collect' refers to transmitting data off the device in a way that allows **you and/or your third-party partners** to access it for a period longer than what is necessary to service the transmitted request in real time."
- "'Third-party partners' refers to analytics tools, advertising networks, third-party SDKs, or other external vendors **whose code you've added to your app**."
- "Data that is processed only on device is not 'collected'".
- "You are not responsible for disclosing data collected by Apple."
- Optional disclosure needs **all** of its criteria, including that "the user's name or account name is prominently displayed in the submission form" and that the user "affirmatively chooses to provide the data for collection each time".
- Data types include "Product Interaction (… music listening data …)", "Crash Data", "Performance Data" and "Other Diagnostic Data".

**What FinMusic sends, and where** (V, from the code and `docs/ARCHITECTURE.md` Phases 02–09):

| Data | Goes to | Developer access? | Proposed label answer | Label |
|---|---|---|---|---|
| Username and password (at sign-in), token, device name and ID, play reports, favorites, playlist edits | **The user's own Jellyfin server** only, over the user's verified addresses | None: the developer runs no server and FinMusic contains no third-party code | Not collected | I (from P1's definition); M1 and M2 answer "does not collect any data" (V) |
| Listening history, queue, settings, downloads, artwork, lyrics cache | Stay on the iPhone | None | Not collected ("processed only on device") | V (P1), V (code) |
| Song title, artist, album, rounded length (**LRCLIB**, opt-in, off by default) | LRCLIB, a third-party service FinMusic calls over HTTPS; no LRCLIB code is in the app | The developer has none. LRCLIB may keep logs (no LRCLIB privacy policy could be read, T2) | **Your decision (O5):** "Not collected" (LRCLIB isn't a "third-party partner" by Apple's definition), or, cautiously, "Product Interaction / Other Data, not linked to you, App Functionality" | I, C |
| Crash and hang reports (MetricKit, opt-in, off by default), playback log, app log | Stay on the iPhone. The **Diagnostics** file leaves only when the user shares it through the share sheet, to a destination they pick | None, unless the user sends the file to you | Not collected **while there's no support process that asks for the file**. If support will ask users to email it, consider declaring "Crash Data / Other Diagnostic Data, not linked, App Functionality", as Manet does (M3) (O5) | I |
| StoreKit purchases (future) | Apple | Only through Apple's reports | Not collected, as long as no server of yours receives purchase data | V (P1 quote), I |
| Tracking | None: no ads, analytics, ATT or IDFA | — | "No tracking" (matches `NSPrivacyTracking = false`) | V (code, manifest) |

### 7.2 Privacy manifest and required-reason APIs

Observed (V): `FinMusic/PrivacyInfo.xcprivacy` has
- `NSPrivacyTracking` false;
- no tracking domains;
- no collected data types;
- three accessed-API entries: UserDefaults **CA92.1**, FileTimestamp **C617.1**, DiskSpace **E174.1**.

`FinMusicWidget/PrivacyInfo.xcprivacy` declares nothing. FinMusic has no third-party SDKs (`Package.swift`: no dependencies besides its own targets).

Apple (V, P2): "Starting May 1, 2024, apps that don't describe their use of required reason API in their privacy manifest file aren't accepted by App Store Connect." Each declared reason "must be consistent with your app's functionality as presented to users."

Each code checked against Apple's own text (V, P3):

| Category | Declared | Apple's text for that code | What FinMusic actually does (V, code) | Verdict |
|---|---|---|---|---|
| UserDefaults | CA92.1 | "access user defaults to read and write information that is only accessible to the app itself" | `UserDefaults.standard` (preferences, download settings, normalization, consent date). One private suite for sample diagnostics. The widget uses no UserDefaults and shares data only through a file in the App Group | **Correct** (I) |
| File timestamp | C617.1 | "access the timestamps, size, or other metadata of files inside the app container, app group container, or the app's CloudKit container" | Artwork cache: `contentModificationDateKey`, `.modificationDate` (LRU). File sizes: `fileSizeKey`, `attributesOfItem(...)[.size]` (playback log). All inside the container | **Correct** (I) |
| Disk space | **E174.1** | "check whether there is sufficient disk space to write files … **The app must behave differently based on disk space** in a way that is observable to users." | `volumeAvailableCapacityForImportantUsageKey` is read only to **show** "Available on iPhone" in Downloads › Storage (`DownloadLocation.swift:131`, `DownloadsModel.swift:247`, `DownloadsView.swift:259`). No code path changes behavior based on free space (searched) | **Mismatch.** The use matches **85F4.1**: "display disk space information to the person using the device" |
| System boot time, active keyboards | none | — | No `systemUptime`, `mach_absolute_time` or keyboard APIs in the sources | Correct |

**Action for a later, approved phase (not done here):** replace E174.1 with **85F4.1**. Or, if FinMusic is later changed to check free space before downloads, declare both. The manifest comment in the file says "checking free space before downloads are written". That describes intent, not the current code.

### 7.3 MetricKit and the diagnostics export (V, code and `docs/ARCHITECTURE.md` Phase 09)

- **Save Crash Reports** is off by default. While it's on, MetricKit payloads with an end time after consent are saved on the iPhone (at most 20, excluded from backup). Turning it off deletes them.
- **Diagnostics** builds a scrubbed text file and offers a `ShareLink`. Nothing is sent automatically.
- The in-app wording (`FinMusic/Views/DiagnosticsViews.swift:32`) says what's kept and that "FinMusic has no tracking or analytics".
- For a public release (I):
  - the privacy policy should describe both features in the same words;
  - if a support process asks users to send the file, the § 7.1 row applies;
  - Apple says data that stays on the device isn't "collected" (P1), so nothing changes while it stays there.

### 7.4 Privacy policy and Terms of Use

- **Required (V):** a privacy-policy URL in App Store Connect and a link inside the app (R1 5.1.1(i), R3). The policy must name the data collected and its uses, any third parties that receive data, and retention, deletion and consent withdrawal. With subscriptions, the app and metadata also need a **Terms of Use** link (R10).
- **For FinMusic (I):** the policy can be short. It should say:
  - FinMusic talks only to the user's own server;
  - the developer receives nothing;
  - LRCLIB is opt-in and sends title, artist, album and length;
  - the crash reports and diagnostics are local and opt-in;
  - Apple handles purchases;
  - removing a server deletes its local data.
- **Writing the final policy is out of scope for this phase.** It needs a public host and a project contact (O6). Whether Apple's standard license agreement satisfies the subscription "Terms of Use" link wasn't found in the sources read (§ 11).

### 7.5 Export compliance (encryption)

| # | Statement | Label | Source |
|---|---|---|---|
| E1 | "Set the value to NO if your app—including any third-party libraries it links against—doesn't use encryption, or if it only uses forms of encryption that are exempt from export compliance documentation requirements." "Typically, the use of encryption that's built into the operating system—for example, when your app makes HTTPS connections using URLSession—is exempt". | V | P4, P5 |
| E2 | Without the key, "App Store Connect walks you through an export compliance questionnaire every time you upload a new version of your app." | V | P5 |
| E3 | "If your app uses exempt forms of encryption, you **might** alternatively be required to submit a year-end self-classification report to the U.S. government." France also controls some encryption apps ("Secure Storage, Secure Communications, and Security Anti-Virus"). | V (wording) | P4, P6 |
| E4 | FinMusic's cryptography: HTTPS through `URLSession`; the Keychain (`SecItem…`); and `SHA256` hashes used to derive identifiers and file names (`Storage/Artwork.swift`, `LibraryLocation.swift`, `DeepLink.swift`, `WidgetSnapshotPublisher.swift`). No proprietary encryption. `ITSAppUsesNonExemptEncryption` isn't set in `Config/FinMusic-Info.plist` or the build settings. | V | code |
| E5 | FinMusic's use is the OS-provided, exempt kind, so `ITSAppUsesNonExemptEncryption = NO` (added in a later phase) would match Apple's description. Whether the year-end self-classification report applies is a legal question this report can't settle. | I, C | E1–E4 |

---

## 8. Third parties: LRCLIB and Jellyfin

### 8.1 LRCLIB

| # | Statement | Label | Source |
|---|---|---|---|
| L1 | "No API key is required, and anonymous API access remains available." | V (2026-10-29) | T1 |
| L2 | **Changed today:** "Stricter rate limits now apply to unregistered clients." "Developers may optionally register applications to receive **higher rate limits** and an API authorization document (useful when submitting to app review)." Client-side apps send a public `Lrclib-App-Id` header ("not a secret, so it is safe to ship in a client"). Registration happens in a developer portal (https://lrclib.net/developers, JavaScript only). | V | T1 (Last-Modified 2026-10-29 03:17 UTC) |
| L3 | **Identification:** "We require you to identify your client in requests. Set the User-Agent header with your application's name, version, and a link to its homepage or project page, or an email address". Example: `LRCGET v0.2.0 (https://github.com/tranxuanthang/lrcget)`. | V | T1 |
| L4 | **Rate limits** (approximate, "may change at any time without notice"): about 45 requests/min per IP for generic clients, about 90 for identified clients, about 180 per IP for registered client-side apps (plus about 6,000/min app-wide). "Your client **must** honor Retry-After", with jitter (for example up to 30 %). Ignoring it "may result in a temporary ban". Send requests "sequentially" with 200–500 ms gaps. | V | T1 |
| L5 | FinMusic's client matches L3 and L4: `User-Agent: FinMusic/<version> ( <contact> )`, one request at a time, at least 1 s apart, `Retry-After` × (1 + up to 30 % jitter) on 429 and 503, and results cached (found: kept; not found: 30 days). It sends no Jellyfin header, ID or host. | V (code: `LRCLIBClient.swift`; ARCHITECTURE Phase 07) | — |
| L6 | **Contact:** the build setting `FINMUSIC_PROVIDER_CONTACT` is empty in the committed `Config/Shared.xcconfig`. It's set in the gitignored `Config/Local.xcconfig` (not read) and ends up in the built Info.plist (`FinMusicProviderContact`). A public build would ship whatever is set there, so it must be a **project** contact (a homepage URL or a dedicated address), never your personal email. **Your answer: "Decide later" (O1).** | V (config), O | — |
| L7 | **Lyrics licensing:** LRCLIB's server code is MIT licensed (T3). That covers the software, not the lyrics. On 2026-10-29 no LRCLIB terms of use, content license or privacy policy could be read: `/terms` and `/privacy` return only the JavaScript shell, and the app bundle has no terms text (T2). The API offers a "flag" endpoint for "a copyright violation" (T1). The Phase 07 record (2026-10-23) quotes LRCLIB as saying "Lyrics may be protected by third-party copyright. You are responsible…". That text couldn't be found again today. | V (what was and wasn't found), C (the terms) | T1–T3; `docs/ARCHITECTURE.md` Phase 07 |
| L8 | Song lyrics are usually copyrighted by their writers and publishers. LRCLIB's "authorization document" (L2) would document **API access**, not a license to the lyrics' copyright. So guidelines **5.2.1** and **5.2.2** remain a real review and legal risk for showing LRCLIB lyrics in a public app, and a much bigger one if the feature were monetized (I4). The safest public-build choices: ship without a contact (the feature then doesn't exist; Settings already handles that state), or keep it opt-in with the current disclosure and accept the risk. | I | R1, L2, L7 |
| L9 | Lyrics that come from **the user's own server** are the user's files (local `.lrc`/`.txt`, or the server's own LrcLib plugin, which the user installed). FinMusic only displays them, as it does artwork. | I | ARCHITECTURE Phase 07 |

### 8.2 Jellyfin name, logo and licenses

| # | Statement | Label | Source |
|---|---|---|---|
| J1 | "The name 'Jellyfin' is reserved for the Jellyfin project itself and its official clients." "3rd party developers should not use the name Jellyfin directly. Additionally, we discourage projects from using the combination of 'Jelly[word]' or '[word]fin' to avoid confusion; while there are numerous exceptions over the years, we strongly request that you develop your own unique name for your project. You may reference Jellyfin in a subtitle, description, etc. as an indication of interoperability. For example, 'Floostream, a Jellyfin client' is ideal." | V | T4 |
| J2 | "Do not use the Jellyfin logo as your logo for any project … without the expressed permission of the Jellyfin team … Do not simply rotate the logo shape, or include it inside of another logo". "we do permit the use of our colour gradient on your logo; we simply request that you use a unique logo design/shape." | V | T4 |
| J3 | **"FinMusic"** is "Fin" + word: not literally either discouraged pattern, but it echoes Jellyfin. Finamp, a similar name, is on the App Store (M1). **Your choice: "Keep FinMusic".** Recommended use: the name "FinMusic" plus a subtitle or description such as "a music player for your Jellyfin server". The residual risk: the Jellyfin project could ask for a change. Nobody was contacted. | V (answer), I | J1, M1 |
| J4 | User-visible text in FinMusic mentions Jellyfin only as interoperability ("your Jellyfin server", e.g. `LibraryStateView.swift:24`, `AddServerView.swift:41`). That's the permitted use. The internal names `JellyfinMusic` / `JellyfinMusicCore` (folders, package, storage directory) aren't shown to users. | V (code), I | — |
| J5 | **Licenses:** the Jellyfin server is GPL-2.0 (T5), and the UX assets, logos included, are CC-BY-SA-4.0 (T6). FinMusic contains **no Jellyfin code or assets**: no SDK dependency (`Package.swift`), no SDK source (searched), and its asset catalogs hold only colors and an empty icon set. The official Swift SDK (MPL-2.0, ARCHITECTURE Phase 01) was used only as a reference for endpoint paths. So no Jellyfin license obligation applies to the app as built. | V (code), I | T5, T6 |
| J6 | FinMusic itself has no `LICENSE` file. This matters only if the source is published, which this report doesn't assume. | V | repo |

---

## 9. Product readiness gaps (observed in the code in Phase 15; Phase 17 status after the table)

| # | Gap | Evidence | Why it matters |
|---|---|---|---|
| N1 | **No app icon image.** The `AppIcon` set has three 1024 px slots (any, dark, tinted) but no image files | `FinMusic/Assets.xcassets/AppIcon.appiconset/` holds only `Contents.json` | An App Store build needs an icon. It must be original, not the Jellyfin logo shape (J2, G5) |
| N2 | **No in-app links** to a privacy policy, Terms of Use or support, and no About screen | Search of `FinMusic/Views` for privacy policy, support, `Link(`, `openURL`, `mailto` found none | G12, G13, S3 |
| N3 | **Developer wording visible to users** when no LRCLIB contact is set | `SettingsView.swift:206` names `FINMUSIC_PROVIDER_CONTACT` and `Config/Local.xcconfig` | G4 |
| N4 | **Sign-in for strangers' servers:** username and password only (no Quick Connect). Plain HTTP only for private addresses, and only `NSAllowsLocalNetworking` in ATS, so a stranger's public plain-HTTP server won't connect (by design). Only Jellyfin 12.1.0 was tested; 10.9+ is claimed | `AddServerView.swift`; ARCHITECTURE Networking; release notes | Error messages must explain these limits. Other server versions are NOT VERIFIED |
| N5 | **Onboarding:** first launch shows "No Server" and "Add your Jellyfin server in Settings to see your music." with an Open Settings button. **A fresh install was never tested on the iPhone** | `LibraryStateView.swift:20–28`; PROGRESS | A reviewer's first impression. Test a fresh install before any submission. **Phase 27 (2026-11-12): checked on the iPhone, C15 passed** (delete the app, first launch, "No Server", Open Settings, Add Server with the home address, the Local Network prompt, sign-in, "Loading Your Library…", the library; a second address added). The user asked for more than passes today: a setup flow that starts by itself when the app has no server, a choice of `https` or `http` before the address, and a note before the Local Network prompt (R27-21, R27-23, R27-24, for Phase 32) |
| N6 | **English only:** no string catalog (`.xcstrings`), `knownRegions = (en, Base)`. SwiftUI text literals can be extracted later | `project.pbxproj`; file search | Fine for a first release, if the App Store listing says English (O9) |
| N7 | **Crash-report wording** is in place (`DiagnosticsViews.swift:32`) | code | The privacy policy must say the same (§ 7.3) |
| N8 | **No subscription code** | no `import StoreKit` | § 6 |
| N9 | **Still NOT VERIFIED** (from `docs/PROGRESS.md` and the release notes): VoiceOver and the largest text size on the iPhone; a fresh install; live playlist writes (no test account); battery and network use (P13-2); background downloads while suspended, after an iOS relaunch, or over Tailscale on cellular; Phase 09 steps 1, 11, 12; P08-B1 (a streamed song restarted once, not reproduced); T5 (one unidentified package test failure in 23 runs); streamed MP3s keep the encoder padding | PROGRESS "Known risks", release notes | App Review tests on current devices and iOS. VoiceOver and a fresh install deserve a check before a public build. **Phase 27 (2026-11-11 to 14), on the iPhone 15 Pro (iOS 18.5):** VoiceOver passed on Home, an album, the mini-player, Now Playing, About, lyrics, the Downloads selection and the address screens (C1 to C4, C6), not run for the download button's spoken progress (C5); the largest text size passed (C7 to C10); a fresh install passed (C15); a download over Tailscale on cellular passed (B23); **downloads while suspended and after a relaunch failed at home** (B24, B25: F27-2, open). Still NOT VERIFIED: live playlist writes, battery and network use (P13-2), P08-B1, T5, the padding of streamed MP3s. New and open from that phase: F27-1 and F27-4 (a converted song resumed after a pause in the background), slow starts after quick skips on cellular (R29-B finding 2) |
| N10 | **Undocumented AVFoundation key** for stream headers | G8 | Possible 2.5.1 rejection, or future breakage |
| N11 | **Privacy manifest disk-space reason** | § 7.2 | An upload risk (P2) |

**Phase 17 status (2026-10-30; the user's decisions in `docs/PROGRESS.md` › Phase 17; details in `docs/ARCHITECTURE.md` › Phase 17):**

| # | Status |
|---|---|
| N1 | **Done in Phase 22 (2026-11-09).** An original icon (a translucent glass jellyfish with two oval eyes and two music notes for legs, on a lavender-to-blue gradient, drawn from geometry in `Design/AppIcon/generate.py`) is in `FinMusic/Assets.xcassets/AppIcon.appiconset/` as light, dark and tinted 1024 px PNGs. No Jellyfin logo shape or name in it (J2, G5). Phase 17 had left it open ("No art now, skip N1") |
| N2 | **Done in the repository.** Settings › About › About FinMusic shows the name, "A music player for your Jellyfin server", version and build. The Privacy Policy, Terms of Use, Support and Email Support rows appear only when the build settings `FINMUSIC_PRIVACY_POLICY_URL`, `FINMUSIC_TERMS_URL`, `FINMUSIC_SUPPORT_URL`, `FINMUSIC_SUPPORT_EMAIL` are set (O6: "Rows hidden until set"). They're empty in the committed config, so **the hosted pages and a project contact are still needed** before a public build (§ 12 C step 10) |
| N3 | **Done.** O1 answered **c** (public builds ship without an LRCLIB contact). Without a contact the row reads "Not Available" and the footer says "Lyrics come from your Jellyfin server." (shortened with the other Settings footers, user decision); no build-setting or file names. **Phase 27 (2026-11-11):** that footer is gone (the user's wording round); without a contact the Lyrics section has no note and the row still reads "Not Available" |
| N4 | **Done for the messages** (wording chosen by the user): public `http://`, iOS-blocked `http://`, not Jellyfin (now including proxy logins, Emby and other products), wrong port or no answer, HTTPS on a plain port, too-old versions, a note for versions newer than 12.1, and "Quick Connect and single sign-on aren't supported". **Other server versions are still NOT VERIFIED**, and the messages are NOT VERIFIED on the iPhone until the Phase 17 checks |
| N5, N6, N9 | Unchanged (not in Phase 17) |
| N10 | **Done.** Phase 18 (approved 2026-11-02): the undocumented header key is replaced by a loopback proxy (public Network framework API) |
| N11 | **Done.** The manifest declares 85F4.1 (O7: "85F4.1 only"). Also done: `ITSAppUsesNonExemptEncryption = NO` in the app's Info.plist (E5, § 7.5) |

---

## 10. Open questions for the user

Please answer these when you review the report. Each one is yours. Nothing gets decided or built without your answer and an approved phase.

- **O1 — LRCLIB in a public build** (you chose "Decide later" today).
  - a) a project homepage URL in the User-Agent;
  - b) a dedicated project email address;
  - c) ship public builds without a contact, so the lookup doesn't exist;
  - d) also register FinMusic with LRCLIB (public App-Id, higher limits, an "authorization document"). That needs an account in LRCLIB's portal, which only you can create.
- **O2 — Paid tier contents** (§ 6.3): A (supporter, cosmetic only), B (FinMusic+ with CarPlay and new extras), or **C (B with monthly, yearly and lifetime; the recommendation)**. Which 1.0 features must stay free? The recommendation is all of them.
- **O3 — Pricing model:** subscription only, subscription plus lifetime, or a one-time unlock only.
- **O4 — EU distribution:**
  - a) distribute in the EU as a trader, publishing an address (a P.O. box is allowed), a phone number and an email address;
  - b) leave the EU storefronts out;
  - c) get advice first.
- **O5 — Privacy label stance:**
  - LRCLIB lookups: "Not collected", or the cautious "Product Interaction / Other Data, not linked";
  - diagnostics: will a support process ever ask users to send the Diagnostics file?
- **O6 — Public web presence:** where to host the privacy policy, Terms of Use and support page, and which project contact to use (never your personal email in committed files).
- **O7 — Privacy manifest fix:** in a later approved phase, replace E174.1 with 85F4.1, or add a real free-space check before downloads and declare both.
- **O8 — The undocumented header key (G8):**
  - a) switch to `AVAssetResourceLoaderDelegate` before submission (engineering work, with gapless and seek re-checks);
  - b) submit as is and react if rejected.
- **O9 — Age rating and language:** how to answer for third-party lyrics (explicit content possible), and whether the first release is English only.
- **O10 — Reviewer server details** (you chose "Separate small server"): where it runs, where the royalty-free music comes from, and who keeps it running. It must not expire (G3).

---

## 11. Could not verify

1. **Whether `com.AC.FinMusic`, `com.AC.FinMusic.FinMusicWidget` and `group.com.AC.FinMusic` can be registered under a new paid team** after their use by the free personal team. A5 and A6 don't say. Checking needs sign-in (D10, D11).
2. **LRCLIB's terms of use, content license and privacy policy.** The pages need JavaScript and show nothing without it (T2). The Phase 07 quote from 2026-10-23 couldn't be found again (L7).
3. **Whether App Review accepts showing LRCLIB lyrics**, or what LRCLIB's "authorization document" contains. Only registration would show the document (L2, L8).
4. **Whether LRCLIB lookups count as "collected" data** for the privacy label. P1's definitions don't name this case (§ 7.1).
5. **Whether a support process that receives Diagnostics files must be disclosed.** It depends on how support would work (§ 7.1, O5).
6. **Whether the year-end encryption self-classification report applies to FinMusic.** Apple says "might" (E3). It's a legal question.
7. **Whether Apple's standard license agreement satisfies the subscription "Terms of Use" link requirement.** Not stated in R10 or R1 as read.
8. **Whether App Review detects or rejects `AVURLAssetHTTPHeaderFieldsKey`** (G8).
9. **Whether the Apple Music-inspired design triggers 5.2.5.** Only App Review decides (G6).
10. **Whether a FinMusic+ tier meets 3.1.2(a) "ongoing value"**, and whether the CarPlay Entitlement Addendum allows a CarPlay feature behind a paywall. The Addendum isn't public (I5; CarPlay report § 9 items 2–3).
11. **Whether the Jellyfin project would object to the name "FinMusic".** Nobody was contacted. Only the published guidance was read (J1, J3).
12. **The local-currency price and taxes** for the membership. Apple shows these only during enrollment (D1).
13. **Review times, and tax-form specifics** (which forms apply to you). Not researched beyond the agreement page (R9).
14. **Whether Jellyfin's public demo server could serve as a review server.** Not checked, because you chose a separate server. A search found the demo's web address only on third-party pages.
15. **The comparable apps' listings** were read through a summarizing fetch tool (M1–M5). Their exact wording and IAP lists may differ slightly, and listings change.

---

## 12. If you decide to publish: ordered checklist

Ordered for your goal: **a free App Store app with in-app subscriptions, individual enrollment, a separate reviewer server**. Each step says who does it.
- **You** means steps involving money, accounts, legal declarations, Xcode GUI and signing, or hosting.
- **Claude** means repository work, done only in a future phase you approve.

Nothing here is scheduled.

**A. Decide (you)**
1. Answer O1–O10 (§ 10), especially O2/O3 (what's paid), O4 (EU trader), O1 (LRCLIB) and O5 (privacy label).
2. Confirm the name "FinMusic" (chosen 2026-10-29) and commission or design an **original icon** (N1, J2). *Phase 22 (2026-11-09): the icon is done (N1 above).*

**B. Get the app ready (a future approved phase; Claude, with your checks)**

3. Privacy manifest: disk-space reason **85F4.1** (O7, § 7.2).
4. Add `ITSAppUsesNonExemptEncryption = NO` to the Info.plist if you agree with E5.
5. Resolve the undocumented header key (O8).
6. In-app **About / Support / Privacy Policy / Terms of Use** links (N2), and user-facing wording for the LRCLIB row (N3, after O1).
7. StoreKit 2 subscriptions, plus a lifetime unlock if chosen:
   - a sign-up screen with name, duration, what's included, the full renewal price and restore (S3);
   - entitlement checks on the device (I3);
   - nothing from 1.0 locked (§ 6.3).
8. **Re-check NOT VERIFIED items** on the iPhone: a fresh install, VoiceOver, the largest text, and the address and sign-in errors for an unknown server (N5, N9).
9. Screenshots from the **sample library** with a fictional server name (G7). *Phase 22 (2026-11-09): five 1320 × 2868 captures in `Design/Screenshots/` (see its README for what each shows).*

**C. Public pages and reviewer server (you)**

10. Host a **privacy policy** (§ 7.4), **Terms of Use** (or confirm the standard agreement is enough, § 11 item 7), and a **support page** with real contact information (G12). Use a project contact, never your personal email. *Phase 22 (2026-11-09): the four pages are drafted in `website/` with placeholders for the contact and the developer name; hosting, the contact and the legal review are still yours.*
11. Set up the **separate reviewer server** (O10):
    - public HTTPS with a valid certificate;
    - royalty-free or owned music only;
    - a reviewer account that doesn't expire;
    - kept running for every review.

**D. Account (you; this costs money)**

12. Enroll in the Apple Developer Program **as an individual**: US$99/year (local price shown during enrollment), your legal name, two-factor authentication, your own card (D1, D2, D6).
13. In Xcode (GUI): switch both targets to the paid team. Let Xcode register the App IDs and `group.com.AC.FinMusic`, or choose new identifiers if refused (D10, D11). Then rebuild, and check that the widget still sees the app's data.
14. In App Store Connect › Business: sign the **Paid Apps Agreement** (it can't be undone), and enter banking and tax information (S4). Optionally join the **Small Business Program** for 15 % (D13).

**E. App Store Connect record (you)**

15. Create the app record (*Phase 22 (2026-11-09): the texts are drafted with character counts in `docs/store/LISTING.md`*):
    - name, subtitle (e.g. "Music player for your Jellyfin server"), bundle ID, SKU;
    - category, copyright (R2);
    - **Privacy Policy URL** and **Support URL** (R3, R2).
16. Answer **App Privacy** (§ 7.1, O5), the **age rating** questions (G19, O9), **export compliance** (§ 7.5), and the **EU trader status** (O4, S5). *Phase 22 (2026-11-09): draft answers for App Privacy ("Data Not Collected") and the age rating (4+) are in `docs/store/PRIVACY_AND_RATING.md`, each citing the code; the declarations stay yours.*
17. Create the subscription group and products, plus the lifetime IAP if chosen, with localized names and descriptions.
18. Add the review notes:
    - explain that FinMusic connects only to the user's own Jellyfin server and streams and downloads from it (G1);
    - say how lyrics work and that LRCLIB is opt-in (if shipped);
    - list the in-app purchases;
    - give the **demo server address and reviewer account** (G3).

**F. Test, then submit (you)**

19. Upload a build and test it with **TestFlight**: internal testers first (up to 100), then external (up to 10,000; the first build needs review; each build lasts 90 days) (R6, R7).
20. Submit the version together with its in-app purchases for **App Review**. Answer questions through App Store Connect; appeals are possible (R1).
21. After approval: release, keep the reviewer server running for updates, and check every year whether the encryption self-classification report applies (E3).

**Never Claude's:** enrolling, paying, signing agreements, App Store Connect, TestFlight, uploads, submissions, legal declarations (privacy answers, EU trader status, export compliance), contacting Apple, LRCLIB or the Jellyfin project, and changing signing.
