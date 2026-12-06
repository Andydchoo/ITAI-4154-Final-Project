# CarPlay for FinMusic: research report and design note (Phase 14)

**Status:** research and proposal only. Nothing in this document is implemented, and nothing has been requested from Apple. FinMusic has no CarPlay code, no CarPlay entitlement, no CarPlay scene, and no Info.plist, project or signing change for CarPlay.
**Written:** 2026-10-29 (Phase 14), from the sources listed in § 1. The author did not sign in to any Apple account, contact Apple, or change the project.
**Purpose:** to help the user decide whether and when to pay for the Apple Developer Program to get a CarPlay audio app.

## Labels used for each statement

- **[V] verified:** read in the cited Apple source on the date given, or observed directly (the installed SDK, a URL's response).
- **[I] inferred:** follows from verified statements or from reading FinMusic's code, but Apple doesn't say it in so many words.
- **[C] could not verify:** no source was found, or checking it would need something this phase doesn't allow (signing in, an entitlement, a project change). § 9 collects all of them.

## Contents

1. Sources
2. Summary for the decision
3. The entitlement
4. The account question
5. Guidelines that shape the design
6. Templates, and what works on iOS 18.0
7. How FinMusic fits (from reading the code)
8. Proposed design (the user's answers, 2026-10-29)
9. Could not verify
10. Proposed phased plan (a proposal, not approved scope)

---

## 1. Sources

All were read on **2026-10-29** (about 21:20–22:30 UTC). Most Apple documentation pages are drawn by JavaScript. They were read through the same content's public JSON at `https://developer.apple.com/tutorials/data/documentation/<path>.json`, which holds the same text. "No date" means Apple shows no document date on the page.

| ID | Source | URL | Document date |
|---|---|---|---|
| S1 | **CarPlay Developer Guide**, October 2026 (70 pages) | https://developer.apple.com/download/files/CarPlay-Developer-Guide.pdf | Cover "October 2026". Footer "2026-10-13". PDF created 2026-10-13 15:19 UTC. HTTP `Last-Modified` 2026-10-13. Page numbers below are the printed ones |
| S2 | Requesting CarPlay Entitlements | https://developer.apple.com/documentation/carplay/requesting-carplay-entitlements | No date |
| S3 | Using the CarPlay Simulator | https://developer.apple.com/documentation/carplay/using-the-carplay-simulator | No date |
| S4 | CarPlay overview page | https://developer.apple.com/carplay/ | No date (footer © 2026; featured video from WWDC 2026) |
| S5 | CarPlay entitlement request form | https://developer.apple.com/contact/carplay/ | Observed: it redirects to the Apple Account sign-in page (`idmsa.apple.com … path=/contact/request/carplay/`). Not signed in |
| S6 | Developer Account Help: Capability Requests | https://developer.apple.com/help/account/capabilities/capability-requests | No date |
| S7 | Developer Account Help: Provisioning with managed capabilities | https://developer.apple.com/help/account/reference/provisioning-with-managed-capabilities | No date |
| S8 | Developer Account Help: Supported capabilities (iOS) | https://developer.apple.com/help/account/reference/supported-capabilities-ios | No date |
| S9 | Developer Account Help: Developer account overview (the target of `/support/compare-memberships/`) | https://developer.apple.com/help/account/basics/about-your-developer-account | No date |
| S10 | Human Interface Guidelines: CarPlay | https://developer.apple.com/design/human-interface-guidelines/carplay | Change log: last entry **May 2, 2023** ("Consolidated guidance into one page") |
| S11 | Displaying Content in CarPlay | https://developer.apple.com/documentation/carplay/displaying-content-in-carplay | No date |
| S12 | `CPTemplateApplicationSceneDelegate` | https://developer.apple.com/documentation/carplay/cptemplateapplicationscenedelegate | No date |
| S13 | `CPTabBarTemplate`, `maximumTabCount` | https://developer.apple.com/documentation/carplay/cptabbartemplate | No date |
| S14 | `CPListTemplate`, `maximumItemCount`, `maximumSectionCount` | https://developer.apple.com/documentation/carplay/cplisttemplate | No date |
| S15 | `CPNowPlayingTemplate`, `shared`, `isUpNextButtonEnabled`, `allowsMiniPlayer`, `nowPlayingMode` | https://developer.apple.com/documentation/carplay/cpnowplayingtemplate | No date |
| S16 | `CPNowPlayingTemplateObserver` | https://developer.apple.com/documentation/carplay/cpnowplayingtemplateobserver | No date |
| S17 | `CPGridTemplate` | https://developer.apple.com/documentation/carplay/cpgridtemplate | No date |
| S18 | `CPListItem.showsDisclosureIndicator`, `CPListItem.accessoryType` | https://developer.apple.com/documentation/carplay/cplistitem | No date |
| S19 | Entitlement `com.apple.developer.carplay-audio` | https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.carplay-audio | No date |
| S20 | Entitlement `com.apple.developer.playable-content`; `MPPlayableContentManager` | https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.playable-content and https://developer.apple.com/documentation/mediaplayer/mpplayablecontentmanager | No date |
| S21 | Sample: Integrating CarPlay with Your Music App | https://developer.apple.com/documentation/carplay/integrating-carplay-with-your-music-app | No date (lists Xcode 15.0) |
| S22 | Improving Siri Media Interactions and App Selection | https://developer.apple.com/documentation/sirikit/improving-siri-media-interactions-and-app-selection | No date |
| S23 | `INPlayMediaIntent` | https://developer.apple.com/documentation/intents/inplaymediaintent | No date |
| S24 | Apple Developer Forums thread 719752, "CarPlay + SwiftUI App Lifecycle => not working", with a reply by an Apple "Frameworks Engineer" | https://developer.apple.com/forums/thread/719752 | Nov 2022 (question and Apple reply). Later unanswered replies May 2023, May 2024 |
| S25 | Apple Developer Forums thread 740783, "CarPlay support for SwiftUI app" (not an Apple answer) | https://developer.apple.com/forums/thread/740783 | Nov 2023 |
| S26 | **Local, observed:** Xcode 27.1 (27A9275) `iPhoneOS27.1.sdk`, `CarPlay.framework/Headers` (81 headers), and `/Applications/Xcode.app/Contents/Applications/DeviceHub.app` | — | Observed 2026-10-29 |
| S27 | `MPNowPlayingSession` | https://developer.apple.com/documentation/mediaplayer/mpnowplayingsession | No date |

The **API availability** in § 6 comes from each symbol's page (S13–S18, S27) and is cross-checked against the installed SDK headers (S26).

Searched for, not found: a public copy of the **CarPlay Entitlement Addendum** (web search 2026-10-29). See § 9.

---

## 2. Summary for the decision

- **[V]** CarPlay audio apps need the managed entitlement `com.apple.developer.carplay-audio` (iOS 14+). Apple assigns it to a developer account after reviewing a request. The requester must also agree to the CarPlay Entitlement Addendum (S1 p. 13, S2).
- **[V]** The request starts at a sign-in-only form (S5). The Account Help says the request is made in **Certificates, Identifiers & Profiles** by the **Account Holder** (S6). That section isn't available to a free, registered account (S9).
- **[I]** So FinMusic's current **free personal team cannot request or use the CarPlay entitlement**. A paid Apple Developer Program membership is needed. Apple doesn't state this in one sentence. It follows from S5, S6 and S9 together.
- **[V]** The Simulator "can't display your CarPlay-enabled app unless it has the necessary entitlements" (S3). The Xcode 27 CarPlay Simulator in Device Hub needs a real iPhone on a USB cable (S1 p. 9), and so a signed device build. **[I]** Before the entitlement is granted, CarPlay can't be tried in any form.
- **[I]** FinMusic's playback core fits CarPlay well. It already has Now Playing info and remote commands, waits to activate the audio session, uses a local SQLite library, artwork from cache, and Keychain and file protection that work while the iPhone is locked. The main gap is **startup**. Today the server connection, library opening and queue restore start from the iPhone window's views (`RootView`). A CarPlay-only launch, which Apple says can happen (S1 p. 32), would never run them.
- **[C]** Whether Apple grants the entitlement to a personal app that isn't on the App Store, and how long review takes, is not published (§ 9).

---

## 3. The entitlement

| # | Statement | Label | Source |
|---|---|---|---|
| E1 | "All CarPlay apps require a CarPlay app entitlement specific to your app category." The audio key is `com.apple.developer.carplay-audio`, minimum **iOS 14**. | V | S1 p. 13–14, S2 table, S19 (iOS 14.0) |
| E2 | `com.apple.developer.playable-content` is the **deprecated** audio entitlement for the Media Player framework (`MPPlayableContentManager`). Both are marked deprecated in iOS 14.0, and `MPPlayableContentManager` says "Use CarPlay framework". On iOS 14 and later, the CarPlay framework is used if an app supports both. It's only needed for iOS 13 and earlier, which FinMusic (iOS 18.0) doesn't support. | V | S1 p. 68 (Appendix), S20 |
| E3 | "Multiple categories cannot be combined in a single app, with the exception of EV charging and fueling apps." | V | S1 p. 4, p. 14 |
| E4 | The `carplay-audio` entitlement page says: "You can include this entitlement and the `com.apple.developer.carplay-video` entitlement in the same app." The guide's category note (E3) doesn't list this exception, but its table groups audio and video (both appear on Apple HomeView), and the audio category covers "a mixture of audio and video playback services". The two Apple texts disagree. It doesn't matter for FinMusic, which is audio only. | V (both texts) | S19, S1 p. 4, p. 14 |
| E5 | **FinMusic needs only `carplay-audio`.** No other CarPlay entitlement applies (it isn't a communication, navigation or video app). | I | E1, E3 |
| E6 | "Each CarPlay app category supports specific templates and this is governed by the app entitlement. Attempting to use an unsupported template triggers an exception at runtime." | V | S1 p. 15 |
| E7 | "Once a CarPlay app entitlement is added to your app, your app icon will appear on the CarPlay home screen. You cannot selectively show or hide CarPlay for certain people." | V | S1 p. 13 |
| E8 | `MPNowPlayingSession` (iOS 16) is the Now Playing API for **multiple** players. CarPlay's Now Playing template reads either it or `MPNowPlayingInfoCenter`. FinMusic has one `AVQueuePlayer`, so `MPNowPlayingInfoCenter` (already used) is enough. | V (APIs), I (enough) | S15, S27 |

---

## 4. The account question

| # | Statement | Label | Source |
|---|---|---|---|
| A1 | "To request a CarPlay app entitlement, go to http://developer.apple.com/carplay and provide information about your app, including the category of entitlement that you are requesting. You also need to agree to the CarPlay Entitlement Addendum." | V | S1 p. 13 (also S2, S4) |
| A2 | "Apple will review your request. If your app meets the criteria for the CarPlay app category, Apple will assign a CarPlay app entitlement to your Apple Developer account and notify you." S2: "Apple reviews each application using predefined criteria … Apple adds the entitlement to your developer account using managed capabilities." | V | S1 p. 13, S2 |
| A3 | The request form at `/contact/carplay/` redirects to the Apple Account sign-in. | V (observed) | S5 |
| A4 | Managed capabilities: "Required role: **Account Holder**." The steps are: Certificates, Identifiers & Profiles › Identifiers › the App ID › **Capability Requests** tab › Request › submit the form. "If you are enrolled in a developer program as an organization, your Account Holder will need to submit your request for access on behalf of the team." | V | S6 |
| A5 | Membership table: **Certificates, Identifiers & Profiles** is available to Apple Developer Program and Enterprise members, **not** to "Registered for free". A personal team's "App IDs, devices, certificates, and provisioning profiles are managed directly in Xcode". Its App IDs and profiles expire after 7 days. | V | S9 |
| A6 | The iOS capability table (columns ADP / ADEP / free "Apple Developer") has **no CarPlay row**: CarPlay is a managed capability, not a self-service one. The table shows **Siri: ADP and ADEP only**. App Groups and Background Modes are also available to the free tier, which matches FinMusic's current setup. | V | S8 |
| A7 | **A free personal team can't request or hold `carplay-audio`. A paid Apple Developer Program membership (individual is enough, since the Account Holder is the member) is needed.** | I (from A3–A6) | — |
| A8 | Once granted, the capability can be turned on in Xcode 15+ (Signing & Capabilities, **automatic signing works**), or on the App ID by hand with a new profile. "Occasionally, entitlements may only be assigned for a subset of distribution options such as development or ad-hoc." S1 and S2 still describe the older manual-signing steps (turn off automatic signing, download the profile, set Code Signing Entitlements). | V | S7, S1 p. 13, S2 |
| A9 | **Review criteria:** Apple says requests are checked against "predefined criteria" and the CarPlay Entitlement Addendum. The published rules are the guide's Guidelines (§ 5), and the guide says apps "must meet the basic requirements defined in the CarPlay Entitlement Addendum". No separate criteria list was found outside the sign-in. | V (wording), C (the full criteria) | S1 p. 12–13, S2, S6 |
| A10 | Simulator: "Simulator can't display your CarPlay-enabled app unless it has the necessary entitlements." | V | S3 |
| A11 | CarPlay Simulator: "Starting with Xcode 27, CarPlay Simulator is included in Device Hub. To use CarPlay Simulator you will need an iPhone attached via a USB cable." The standalone app is in "Additional Tools for Xcode" (Hardware folder). The guide says "Xcode and Simulator require a Provisioning Profile that supports CarPlay." `DeviceHub.app` is present in the installed Xcode 27.1. | V | S1 p. 9, p. 13; S26 |
| A12 | The iOS Simulator's own CarPlay window (I/O › External Displays › CarPlay; 800 × 480 @2x) also needs the entitlement (A10). It can't test a locked iPhone, Siri, or real audio behavior. Apple recommends testing in a vehicle or an aftermarket head unit, ideally wireless so Xcode can stay on the cable. | V | S3, S1 p. 9 |
| A13 | **Before the entitlement is granted, FinMusic can't be shown in any CarPlay environment** (iOS Simulator, CarPlay Simulator, car). | I (from A10, A11, A7) | — |

---

## 5. Guidelines that shape the design

From the CarPlay Developer Guide, October 2026 (S1) and the HIG (S10). All are **[V]**.

| # | Rule | Source | Effect on FinMusic |
|---|---|---|---|
| G1 | "Never instruct people to pick up their iPhone to perform a task. If there is an error condition, such as a required log in, you can let them know … However, alerts or messages must not include wording that asks people to manipulate their iPhone." | S1 p. 5 #2 | Sign-in, "No Server" and server errors need car-safe wording, e.g. "Not signed in to a server". Never "Open FinMusic on your iPhone". |
| G2 | "All CarPlay flows must be possible without interacting with iPhone." The HIG adds: "Never lock people out of CarPlay because the connected iPhone requires input", and setup happens before driving. | S1 p. 5 #3, S10 | No CarPlay flow may depend on the iPhone UI (sign-in, Local Network prompt, settings). |
| G3 | "Don't include features in CarPlay that aren't related to the primary task (e.g. unrelated settings, maintenance features, etc.)." | S1 p. 5 #4 | No Settings, Downloads management or diagnostics in CarPlay. Only browsing and playing. |
| G4 | Use templates for their intended purpose; "album artwork in the now playing screen must be used to show an album cover". | S1 p. 5 #7 | Already the case (`MPMediaItemPropertyArtwork` is the album cover). |
| G5 | **Audio apps: "Never show song lyrics on the CarPlay screen."** | S1 p. 5 | `LyricsModel` stays iPhone-only. Nothing about lyrics goes into CarPlay. |
| G6 | **Template depth:** audio apps are limited to **5 templates, including the root**. | S1 p. 15; S14 note ("five levels") | Tab (root) › Albums list › album songs is 3 levels. Now Playing › Up Next adds levels. Keep it at most 5. |
| G7 | **Tabs:** "In current versions of iOS, the tab bar allows up to **4 tabs for audio apps** … This may change in the future so avoid relying on these fixed values." Use `CPTabBarTemplate.maximumTabCount`, whose "value depends on the app's entitlements". The Now Playing button "may not appear if your tab bar has more than 4 tabs." | S1 p. 26, S13 | Exactly 4 tabs (§ 8), read from `maximumTabCount` at runtime. |
| G8 | **Lists:** "Some cars dynamically limit lists to **12 list items**. You can check for the maximum number of list items, but you always need to be prepared to handle the case where only 12 list items are shown." `CPListTemplate.maximumItemCount` and `maximumSectionCount` depend on the vehicle. `CPSessionConfiguration.limitedUserInterfaces` reports changes. | S1 p. 19, p. 51; S14 | The first 12 of every list must be the useful ones (the user's choice "Most relevant first", § 8). |
| G9 | **Locked iPhone:** CarPlay "is frequently used while iPhone is in a locked state". Not accessible while locked: files with `NSFileProtectionComplete` / `CompleteUnlessOpen`, and Keychain items `WhenPasscodeSetThisDeviceOnly`, `WhenUnlocked`, `WhenUnlockedThisDeviceOnly`. The Simulator can't test the locked state. | S1 p. 30, S3, S10 | FinMusic uses none of those (§ 7.6). |
| G10 | **Audio session:** "Only activate your audio session the moment you are ready to play audio … Don't simply activate your audio session at the time your app launches." HIG: "Let people choose when to start playback … avoid beginning playback automatically unless … your app is resuming previously interrupted audio." | S1 p. 30, S10 | Already the case (§ 7.3). A CarPlay connection must not auto-play the saved queue. |
| G11 | **Now Playing:** "You must be prepared to populate the now playing template at all times." Configure the shared template when the interface controller connects. "Only the list template may be pushed on top of the now playing template". | S1 p. 22, p. 34; S15 | Up Next is a list pushed over Now Playing. |
| G12 | **Selection:** in a list item's handler, start playback and call the completion. Until it's called, CarPlay shows a spinner. HIG: "Display the Now Playing screen when audio is ready to play." | S1 p. 33, S10 | Fits `PlaybackCoordinator.play(_:startAt:from:)`. |
| G13 | **Startup:** "All CarPlay apps must adopt scenes and declare a CarPlay scene". "**Your app may be launched only on the CarPlay screen so be sure to handle this use case.**" Hold the `CPInterfaceController` and set a root template on connect. | S1 p. 31–32, S11, S12 | See § 7.1–7.2. |
| G14 | **Errors:** "Report errors in CarPlay, not on the connected iPhone." | S10 | `CPAlertTemplate` (§ 6). |
| G15 | **Assets:** tab bar icon max 24 pt, Now Playing button max 20 pt, grid icon 40 pt. List images use `maximumImageSize`. Light and dark, @2x and @3x. SF Symbols are encouraged for tabs. CarPlay app icon 120 × 120 / 180 × 180 px (mirror the iPhone icon, no black background). | S1 p. 29, S10 | List artwork at about 2–3× `maximumImageSize`. FinMusic's `row` (144 px) or `tile` (360 px) sizes are candidates (§ 7.5). |
| G16 | **Widgets:** any app's systemSmall widget appears in CarPlay (iOS 26+). Mark it `.disfavoredLocations([.carPlay], for: [.systemSmall])` if it "relies on data protection classes A or B" or its main purpose is opening a non-CarPlay app. "Your widget can only launch your app in CarPlay if your app is also a CarPlay app." | S1 p. 5, p. 10 | **Not part of this phase.** FinMusic's Now Playing widget has a systemSmall size, and the iPhone runs iOS 18.5, so this doesn't apply on it today. To check if the user moves to iOS 26+ (§ 9). |

---

## 6. Templates, and what works on iOS 18.0

**Templates an audio app may use** (S1 p. 15, the table read as an image of the page; **[V]**): Action sheet (**iOS 17+**), Alert, Grid, List, Tab bar, **Now playing**, and Voice control and **Search (both iOS 27+)**. **Not allowed for audio:** Contact, **Information**, Map, Point of interest. Using one throws an exception at runtime (E6).

| API | iOS | Use for FinMusic | Label / source |
|---|---|---|---|
| `CPTemplateApplicationScene`, `CPTemplateApplicationSceneDelegate`, scene role `CPTemplateApplicationSceneSessionRoleApplication` | 13.0 | The CarPlay scene | V S11, S12 |
| `CPInterfaceController` `setRootTemplate`/`pushTemplate`/`pop…` | 12–14 | Navigation | V S26 |
| `CPTabBarTemplate`, `maximumTabCount` | 14.0 | Root: 4 tabs. It can't be pushed or presented modally, only set as root | V S13 |
| `CPListTemplate`, `CPListSection` | 12.0 | Every browse screen | V S14 |
| `maximumItemCount`, `maximumSectionCount`, `emptyViewTitleVariants` | 14.0 | Limits, empty states | V S14, S26 |
| `showsSpinnerWhileEmpty` | **18.4** | Spinner while a list loads | V S26. Not on 18.0–18.3, so behind an availability check |
| `headerGridButtons` / `init(…headerGridButtons:)` | **26.0** | Pinned grid elements at the top of a list | V S26. Not usable at the iOS 18.0 target without a check |
| `listHeader` / `init(title:listHeader:…)` | **26.4** | A details header | V. Same |
| `CPListItem` (`text`, `detailText`, `setImage`), `maximumImageSize`, `accessoryType`, `isPlaying`, `playbackProgress` | 14.0 | Rows with artwork, a disclosure chevron, the "now playing" indicator | V S18, S26 |
| `CPListItem.showsDisclosureIndicator` | 12.0, **deprecated 14.0** | **Don't use.** Use `accessoryType = .disclosureIndicator` (the phase file named `showsDisclosureIndicator`) | V S18, S26 |
| `CPListItem.isEnabled` | 15.0 | Greying out songs that aren't downloaded while offline (§ 8) | V S26 |
| `CPListImageRowItem` | 14.0 (5 element styles: **iOS 26**) | A row of album covers, e.g. "Recently Played" | V S1 p. 19, S26 |
| `CPAssistantCellConfiguration` (Siri cell in a list) | 15.0 | Only with `INPlayMediaIntent` support (§ 7.7) | V S14 |
| `CPGridTemplate` | 12.0 | Up to 8 buttons. Not needed in the proposal | V S17 |
| `CPAlertTemplate` | 12.0 | Car-safe errors (G1, G14) | V S1 p. 15 |
| `CPActionSheetTemplate` | 12.0, **audio apps iOS 17+** | Not needed | V S1 p. 15 |
| `CPNowPlayingTemplate.shared` | 14.0 | Now Playing (reads `MPNowPlayingInfoCenter`) | V S15 |
| `isUpNextButtonEnabled`, `upNextTitle`, `isAlbumArtistButtonEnabled`, `CPNowPlayingTemplateObserver` | 14.0 | The Up Next button opens a list of the queue | V S15, S16 |
| `CPNowPlayingShuffleButton`, `…RepeatButton`, `…ImageButton`, `…AddToLibraryButton`, `…MoreButton`, `…PlaybackRateButton` | 14.0 | Shuffle, Repeat, a heart as an image button | V S26 |
| `nowPlayingMode` (sports mode) | 18.4 | Not relevant | V S15 |
| `allowsMiniPlayer` | **27.0** | The MiniPlayer is on by default on iOS 27. Nothing to set | V S1 p. 22, S15, S26 |
| Search template, Voice control template (audio) | **27.0** | Not usable on iOS 18. The keyboard is often disabled while driving | V S1 p. 15, p. 25 |

**[I]** Everything the proposal in § 8 needs exists on **iOS 18.0** (scene, tab bar, lists with images and accessories, `isEnabled`, Now Playing with Up Next, shuffle, repeat and image buttons, alerts). Only extras (spinner, header grid, list header, element styles, MiniPlayer opt-out) need newer iOS and an `if #available` check.

---

## 7. How FinMusic fits (code read 2026-10-29 at `phase-13-approved`; no change made)

### 7.1 Lifecycle and the scene manifest

- **Today [V, code]:** `FinMusicApp` is a SwiftUI `App` with one `WindowGroup` (`FinMusic/FinMusicApp.swift:109`). The build setting `INFOPLIST_KEY_UIApplicationSceneManifest_Generation = YES` lets Xcode generate the scene manifest (`project.pbxproj`, app target, Debug and Release). The partial `Config/FinMusic-Info.plist` has no `UIApplicationSceneManifest`. There is no app delegate.
- **What CarPlay needs [V]:** a `CPTemplateApplicationSceneSessionRoleApplication` entry in `UIApplicationSceneManifest.UISceneConfigurations`, with `UISceneClassName = CPTemplateApplicationScene` and `UISceneDelegateClassName` = the CarPlay delegate (S1 p. 31, S11, S12). It can also be returned from the app delegate's `application(_:configurationForConnecting:options:)` (S12).
- **SwiftUI specifics:**
  - **[V, Apple engineer, S24]:** the CarPlay role must be `CPTemplateApplicationSceneSessionRoleApplication`, not `UIWindowSceneSessionRoleExternalDisplay`. "If you specify a scene manifest in the Info.plist, the app delegate method that returns a `UISceneConfiguration` will not be called."
  - **[C]:** no Apple document was found that shows a SwiftUI `App` + `WindowGroup` app adding a CarPlay scene. Open points: whether the iPhone (`UIWindowSceneSessionRoleApplication`) entry must name a delegate when SwiftUI draws the window, and whether `UIApplicationSupportsMultipleScenes` must be `YES`. Forum users still reported failures in 2023–2024 with no Apple answer (S24). One user's problem was the entitlement (S25).
  - **[I] Proposed approach** (to try in the first implementation step): keep the SwiftUI `App`. Add the CarPlay scene through the partial Info.plist (`UIApplicationSceneManifest` with only the CarPlay role, plus `UIApplicationSupportsMultipleScenes`), and keep the generated window entry if Xcode merges them. If it doesn't, return the CarPlay configuration from a `UIApplicationDelegateAdaptor`. Which variant works is checked in the CarPlay Simulator once the entitlement exists.
  - **[I]** Turning off manifest generation, or adding a manifest to the plist, is an Info.plist/build-setting change. Under CLAUDE.md that is the user's GUI step or needs explicit approval. It is **not** done in this phase.

### 7.2 Launching on the CarPlay screen only

- **[V, code]** All models are created in `FinMusicApp.init()` (`FinMusicApp.swift:19`): `AccountsModel`, `LibraryModel`, `PlaybackSystem` (with `PlaybackCoordinator`), `DownloadsModel`, `PersonalModel`, `PreferencesModel`, `LyricsModel`, `DiagnosticsModel`, and their wiring (`connect`, widget buttons).
- **[I]** A SwiftUI `App`'s `init` runs when the process starts, whichever scene connects. That's how the widget intents already work after a background launch. **[C]** No Apple statement for a CarPlay-only launch was found.
- **[V, code]** But **starting the app's work is tied to the iPhone window's views:**
  - `accounts.start()`: `.task` on `RootView` in the `WindowGroup` (`FinMusicApp.swift:120`).
  - `player.activate(scope:)` (restores the saved queue, paused): `RootView.swift:122`.
  - `library.activate()` (opens SQLite, syncs when connected): `RootView.swift:127`.
  - `downloads.setConnected` / `personal.setConnected`: `RootView.swift:132–133`. Address changes and `serverAddressChanged()` are handled there too.
  - Lyrics loading: `RootView.swift:112` (not wanted in CarPlay anyway, G5).
  - Saving the queue on backgrounding: `.onChange(of: scenePhase)` on the `WindowGroup` (`FinMusicApp.swift:127`).
- **[V, code]** `AccountsModel` knows the saved account's scope at once from the stored registry (`launchStatus`, status `.connecting`). So the saved library and queue can open without the network. Connecting, which needs the Keychain token and alias checks, only happens in `start()`.
- **[I] Consequence:** in a CarPlay-only launch, today's code would have the scope but **no connection, no opened library and no restored queue**. CarPlay lists would be empty, and only downloaded songs could play once the queue was restored some other way.
- **[I] Proposed change:** move the start-up sequence out of `RootView` into one `@MainActor` "app session" object (or a function) that both scenes call idempotently.
  - It would cover `accounts.start()`, then library and player activation per scope, `setConnected` on downloads and personal, and saving on backgrounding.
  - `RootView` keeps only UI state.
  - The existing guards already make repeated calls safe: `PlaybackCoordinator.activate(scope:)` waits when called twice for the same scope, and `LibraryModel.activate()` reopens only on a scope change.
  - The widget handler (`WidgetFactory.connectPlaybackButtons`, `FinMusicApp.swift:207`) shows the pattern already exists for playback.
- **[I]** Concurrency: the CarPlay delegate and all CarPlay templates are `@MainActor` (S12, S13, S14, S15 declarations). So is the app target by default, along with `PlaybackCoordinator` and the models. No new actor is needed.
- **Done in Phase 20 (2026-11-03; [V, code and window-less tests], not on a CarPlay screen):** the start-up is in `AppSession` (`Packages/JellyfinMusicCore/Sources/JellyfinMusicCore/AppSession.swift`; `docs/ARCHITECTURE.md` › Phase 20). The user chose its shape, the save trigger and who starts it.
  - `FinMusicApp.init()` creates it with the models. Each scene calls `await session.start()` when it appears: the iPhone window does now (`.task` on the `WindowGroup` content), and the CarPlay scene delegate will (Phase 21). The first call connects the account, opens its saved library (then syncs) and restores its saved queue paused. Later calls wait for it and do nothing again.
  - It follows the account without a view: scope changes, connecting and disconnecting, and moves to another address (`serverAddressChanged()`). `RootView` keeps only UI state and lyrics loading.
  - The queue is saved when any scene goes inactive or to the background (`UIScene.willDeactivateNotification`, `UIScene.didEnterBackgroundNotification`, any object). A CarPlay scene is a `UIScene`, so its disconnect saves too, with no CarPlay code.
  - Launches without a scene (widget buttons, background downloads) don't start it, as before.
  - **Left for Phase 21:** the CarPlay delegate needs a way to reach the session (UIKit creates the delegate from the scene manifest), for example a main-actor static set at launch like `WidgetPlaybackHandler.perform`, or an app delegate. § 9 item 6 (whether `App.init()` runs for a CarPlay-only launch) is still open, and so is whether the scene notifications arrive for the CarPlay scene as expected.

### 7.3 Now Playing and remote commands

- **[V, code]** `PlaybackSystem` (`FinMusic/Playback/PlaybackSystem.swift`) already:
  - sets `.playback` / `.longFormAudio` at launch **without activating** the session (`:50`);
  - activates it only when the coordinator wants to play (`:65`, `:197`). This matches G10;
  - publishes title, artist, album, duration, elapsed, rate, queue index and count, and artwork to `MPNowPlayingInfoCenter`;
  - handles play, pause, toggle, next, previous, scrub, repeat and shuffle (Smart Shuffle) through `MPRemoteCommandCenter` (`:143`, `:179`);
  - pauses and resumes on interruptions as the system says (HIG: resume only resumable interruptions).
- **[V]** `CPNowPlayingTemplate` "displays information from `MPNowPlayingInfoCenter` and `MPNowPlayingSession`" (S15).
- **[I]** So CarPlay's Now Playing gets the title, artwork, progress and transport with no new playback code. The CarPlay work is the template's buttons and observer:
  - `CPNowPlayingShuffleButton` → `coordinator.setShuffle`;
  - `CPNowPlayingRepeatButton` → `setRepeatMode`;
  - a heart `CPNowPlayingImageButton` → `PersonalModel.toggleFavorite`, with its image updated on song or favorite changes;
  - `isUpNextButtonEnabled` plus the observer push a `CPListTemplate` of `coordinator.queue`. Tapping an entry jumps to it. Reordering stays on the iPhone.
- **[C]** Whether CarPlay picks up shuffle and repeat state from `MPRemoteCommandCenter` (`currentShuffleType`, `currentRepeatType`) by itself or only through the template buttons. To be checked in the Simulator.
- **[V, code]** Lock Screen artwork is built off the main actor (`lockScreenArtwork`, `:285`) after a crash fixed in Phase 04. CarPlay list images will be built from `UIImage`s that `ArtworkStore` decodes off the main thread. **[I]** No new threading issue is expected, but it must be checked.

### 7.4 Browsing from the local library

- **[V, code]** Every list the proposal needs exists as an async query on `@MainActor` models over the SQLite store:
  - **Recents:** `PersonalModel.recentlyPlayed`, `heavyRotation`, `recommended`, `smartPlaylists`, `favorites`;
  - **Playlists:** `PersonalModel.playlists()` (with this device's pending edits, Phase 13);
  - **Albums:** `LibraryModel.albums(offset:limit:)`, `recentlyAdded(limit:)`, `songs(inAlbum:)`;
  - **Artists** (if needed): `artists(offset:limit:)`, `albums(byArtist:)`;
  - **Downloads:** `DownloadsModel` collection states, `isAvailableOffline(_:)`.
- **[V, code]** Starting playback is `PlaybackCoordinator.play(_:startAt:from:)` with a `QueueSource`, and `playShuffled`. These are the same calls the iPhone screens make.
- **[I]** Depth with the chosen tabs: Albums (root tab) › album (songs) = 2. Playlists › playlist = 2. Recents › album or smart playlist = 2. Now Playing › Up Next adds 2. All stay at most 5 (G6).
- **[I]** Paging: CarPlay has no infinite scroll. For "Most relevant first" (§ 8), each list is built from the first `maximumItemCount` items in a relevance order. Most orders exist already: recently added and recent history do; per-album "last played" for the Albums tab would be a new query, settled at implementation.

### 7.5 Artwork

- **[V, code]** `ArtworkStore` (app target) decodes and downsamples through the package's `ArtworkPipeline`: pinned artwork, then the 500 MB disk cache under `Caches`, then the server. Sizes are `row` 144 px, `tile` 360 px and `header` 720 px (`Storage/Artwork.swift`). It returns nil offline when nothing is cached.
- **[I]** CarPlay list rows can use `image(for:size:.row)` (or `.tile` on @3x screens, per `CPListItem.maximumImageSize`). Now Playing already gets `header` via `MPMediaItemArtwork`.
- **[I]** Offline rows without cached art need a placeholder image (an SF Symbol rendered to a `UIImage`).

### 7.6 Locked iPhone, Keychain and file protection

- **[V, code]**
  - Tokens and the device ID: `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly` (`Accounts/SecretStore.swift:57`, `:108`).
  - Library database folder: `completeUntilFirstUserAuthentication` (`Storage/LibraryLocation.swift:57`).
  - Downloads: same (`Downloads/DownloadLocation.swift:99`).
  - Queue snapshots: same (`Playback/PlaybackStateStore.swift`).
  - Widget snapshot: same.
- **[V]** None of these classes is on Apple's "not accessible while locked" list (G9).
- **[I]** After the first unlock since the iPhone started, CarPlay can read the token, the library, downloads and the queue while locked.
- **[I]** Before the first unlock after a restart, nothing can be read. CarPlay would need a car-safe state such as "Unlock once after restarting" (wording to be checked against G1: it must not ask the driver to handle the iPhone while driving).
- **[C]** The artwork disk cache sets no protection class itself. Its files then use the app's default class, which for third-party apps should be `completeUntilFirstUserAuthentication`. That default wasn't checked in an Apple document this session (the Data Protection entitlement is not set, per `FinMusic.entitlements`).

### 7.7 Offline, sign-in and errors without the phone

- **[V, code]** A song that isn't downloaded waits in `PlaybackCoordinator.Status.waitingForNetwork` while offline. The iPhone shows "Offline · not downloaded" (`FinMusic/Views/Player/PlayerViews.swift:33`). Recovery never skips songs.
- **[I]** With the user's choice "Show all, grey out" (§ 8), CarPlay lists mark songs that aren't downloaded while offline and set `isEnabled = false` (iOS 15+). Albums and playlists with no downloaded songs are greyed out too. Something already queued that becomes unavailable still waits, as on the iPhone; Now Playing shows the state through its subtitle.
- **[I]** States that need car-safe messages (G1, G14):
  - "No Server" / signed out ("Not signed in to a Jellyfin server");
  - the server can't be reached ("Can't reach your server · downloaded music still plays");
  - a session that expired;
  - before the first unlock;
  - Local Network permission denied (it can only be granted on the iPhone, so the wording must not tell the driver to do it now).

  The exact text is decided at implementation.
- **[V, code]** Sign-in, server management and the Local Network prompt exist only in the iPhone UI (Settings). That fits G2/G3: setup happens before driving.

### 7.8 Siri and App Selection (optional, separate)

- **[V]**
  - Siri media control uses `INPlayMediaIntent`. Since iOS 14 it can be handled in the app itself (S22, S23).
  - You opt in through "Supported Intents" › Media Category in the project editor (a project change). App Selection improves with interaction donations, `INMediaUserContext`, and a Spotlight index with `completeUntilFirstUserAuthentication` (S22).
  - The CarPlay list "assistant cell" requires `INPlayMediaIntent` (S14).
  - The **Siri capability is paid-only** (S8, A6).
- **[I]** Siri adds work beyond CarPlay: resolving free-text media names against the local library, vocabulary, donations, privacy text. It isn't needed for CarPlay review as far as the guide says (no audio-app rule requires it). Proposed as its own optional later step.

### 7.9 What doesn't change

- **[I]** The widget extension (`JellyfinMusicShared` only) is unaffected. CarPlay code would live in the app target, with any testable mapping logic (list building, relevance order, offline state) in `Packages/JellyfinMusicCore`.
- **[I]** No server writes beyond today's: favorite toggles and play reports go through `PersonalModel` as on the iPhone.

---

## 8. Proposed design (the user's answers, 2026-10-29)

Asked with options during Phase 14. The answers are recorded as given:

| Question | User's choice |
|---|---|
| CarPlay tabs (4 at most for audio) | **"Recents · Playlists · Albums · Downloads"** |
| Lists while offline | **"Show all, grey out"**: everything visible, songs that aren't downloaded are marked and can't be started; a short CarPlay alert if tapped, with no "pick up your phone" wording |
| Now Playing extras | **"Up Next list", "Shuffle + Repeat", "Favorite (heart)"** (not chosen: "Go to album") |
| Long lists (12-item cap in some cars) | **"Most relevant first"**: order so the first 12 are useful; the full list shows when the car allows |

The proposed structure (a proposal; details at implementation):

- **Recents** (`CPListTemplate`): Recently Played albums, then Heavy Rotation, then Smart Playlists (Favorites, On Repeat, …) as sections. Optionally a `CPListImageRowItem` row of covers. Tap an album → its songs. Tap a smart playlist → its songs, or play it.
- **Playlists:** the user's playlists, most recently played or edited first (the exact order is settled at implementation), with song counts. Tap → songs, with "Shuffle" and "Play" rows on top.
- **Albums:** most recently played first, then recently added. Tap → songs.
- **Downloads:** downloaded albums and playlists, then songs. Always playable offline.
- **Now Playing:** the system template. Up Next button (queue list, tap to jump), Shuffle (Smart Shuffle), Repeat, a heart image button. No lyrics (G5). No "Go to album".
- **Not in CarPlay:** Search (iOS 27+ only, keyboard often disabled), Settings, download management, diagnostics, playlist editing, lyrics.
- **Open for the implementation phase:** the exact list orders and section titles; error wording; whether Artists appears anywhere (not chosen as a tab); Siri (§ 7.8).

---

## 9. Could not verify

1. **Whether the request form accepts a free account.** The form needs sign-in (S5), and this phase doesn't sign in. The conclusion "paid membership needed" (A7) is inferred from the Account Holder / Certificates, Identifiers & Profiles requirements (S6, S9).
2. **The text of the CarPlay Entitlement Addendum.** No public copy was found (web search, 2026-10-29). It's presented during the request.
3. **The full review criteria, the review time, and whether Apple grants `carplay-audio` to a personal app not distributed on the App Store** (or one distributed only through TestFlight or ad hoc). Not published in the sources read.
4. **Whether an iOS Simulator build with `com.apple.developer.carplay-audio` only in the local entitlements file (no granted capability) shows in the Simulator's CarPlay window.** Apple's wording ("unless it has the necessary entitlements", S3; "Xcode and Simulator require a Provisioning Profile that supports CarPlay", S1 p. 13) suggests not. Testing it would need an entitlements change, which this phase forbids.
5. **The exact SwiftUI `App` + CarPlay scene setup** (§ 7.1): no Apple document for the SwiftUI lifecycle was found. Forum reports are mixed (S24, S25).
6. **Whether `App.init()` runs, and which SwiftUI modifiers run, when iOS launches FinMusic for the CarPlay scene only** (§ 7.2).
7. **Whether CarPlay mirrors shuffle and repeat state from `MPRemoteCommandCenter`** without template buttons (§ 7.3).
8. **The default data-protection class of files the artwork cache writes** without an explicit class (§ 7.6).
9. **The membership price and terms.** These belong to Phase 15 (public-release research) and weren't checked here.
10. **Widgets in CarPlay on iOS 26+ for FinMusic's systemSmall widget** (G16): whether it should be marked disfavored. Not relevant on the user's iOS 18.5 iPhone today.
11. **Car-specific behavior:** list caps, wireless versus wired, and head-unit differences. Only a real car or head unit can show these (S3, S1 p. 9).

---

## 10. Proposed phased plan (a proposal, **not approved scope**)

Nothing here is scheduled. The user decides whether and when, after this report.

**Step 0 — account (the user's steps; costs money):**
1. Enroll in the Apple Developer Program as an individual (the user becomes the Account Holder). Price and terms: Phase 15.
2. Move FinMusic's signing from the personal team to the paid team in Xcode (Signing & Capabilities › Team). The App ID and the App Group `group.com.AC.FinMusic` may have to be registered again under the new team. **[C]** Whether the bundle ID and group stay usable has to be checked then.
3. In Certificates, Identifiers & Profiles › Identifiers › FinMusic's App ID › Capability Requests, request **CarPlay Audio**, or use the developer.apple.com/carplay form. Describe FinMusic as a Jellyfin music player, accept the CarPlay Entitlement Addendum, and wait for Apple's answer.

**Step 1 — scene and start-up** (after the entitlement is granted):
- The user adds the capability in Xcode (Signing & Capabilities › + Capability › CarPlay, automatic signing, S7). This writes `com.apple.developer.carplay-audio` into `FinMusic/FinMusic.entitlements`.
- Claude adds the CarPlay scene configuration (§ 7.1) and a `CPTemplateApplicationSceneDelegate` with an empty tab bar.
- Claude moves start-up out of `RootView` into a shared app session (§ 7.2), with tests that a start without the window opens the library and queue. (**Done in Phase 20**, ahead of the entitlement; the CarPlay delegate only has to call `start()`.)
- Check: the CarPlay window in the iOS Simulator, and CarPlay Simulator in Device Hub with the iPhone on USB.

**Step 2 — browse lists:** the four tabs (§ 8) built from the existing queries, artwork, relevance order within `maximumItemCount`, offline greying (`isEnabled`), car-safe alerts. Mapping logic in the package with unit tests.

**Step 3 — Now Playing and Up Next:** the shared template with Shuffle, Repeat and heart buttons, the observer and an Up Next list. Check that nothing auto-plays on connect (G10).

**Step 4 — locked iPhone and real car:** a wired or wireless car or head unit with the iPhone locked. Check: before and after the first unlock, offline (Airplane Mode with downloads), a server that can't be reached, a Siri or phone-call interruption, radio coexistence (the session isn't activated until play).

**Step 5 (optional) — Siri / App Selection:** `INPlayMediaIntent` in the app, the media category, donations, user context, Spotlight. Needs the paid Siri capability (S8).

**Always the user's:** paying, enrolling, the capability request and the Addendum, team and capability changes in Xcode, and any car test. **Claude would not** contact Apple, request entitlements, or change signing on its own.
