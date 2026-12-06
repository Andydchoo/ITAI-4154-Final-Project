# App Privacy and age rating: draft answers (Phase 22)

**Draft, 2026-11-09. These declarations are the user's** (`docs/research/PUBLIC_RELEASE.md` § 12, "Never Claude's"). Nothing has been entered anywhere. Each answer below cites the code or document it rests on, so the user can confirm it before entering it in App Store Connect. The stance follows the user's choices of 2026-11-09, asked with options: **"Data Not Collected"**; the Diagnostics file is shared **"Only if a user volunteers it"**; age rating **"4+: None everywhere"**; **"English (U.S.) only"**.

Labels: **V** = verified in the cited source; **I** = inference.

**Re-checked 2026-11-11 (Phase 28, the part that runs beside Phase 27).** Every code citation below was checked against commit `924c602`, after Phase 26's file moves and phases 25, 29 and 30. All point at files that exist; two were made exact. No answer changed. § 4 has the details.

## 1. App Privacy ("nutrition label")

### 1.1 Apple's definitions (V; `https://developer.apple.com/app-store/app-privacy-details/`, read 2026-10-29, re-downloaded 2026-11-09)

- "Collect" means "transmitting data off the device in a way that allows you and/or your third-party partners to access it for a period longer than what is necessary to service the transmitted request in real time."
- "Third-party partners" are "analytics tools, advertising networks, third-party SDKs, or other external vendors whose code you've added to your app."
- "Data that is processed only on device is not 'collected'."
- Developers are "not responsible for disclosing data collected by Apple."

### 1.2 Draft answer

**Do you or your third-party partners collect data from this app? → No.** The label then reads **"Data Not Collected"**, as it does for Finamp and Swiftfin, two other Jellyfin clients (`docs/research/PUBLIC_RELEASE.md` M1, M2; `docs/store/RESEARCH.md` § 5: Finamp, Amperfy, SubStreamer and play:Sub all show "Data Not Collected").

Why that is defensible (I, from the definitions above and the code):

| Data that leaves the iPhone | Where it goes | Developer or partner access | Conclusion | Code |
|---|---|---|---|---|
| Username and password at sign-in; the access token afterwards; the device name and a device ID in the `Authorization` header | **The user's own Jellyfin server**, only over the addresses the user added and only after the server's `Id` matched | None. The developer runs no server and has no account on the user's. The server is not a "third-party partner": no Jellyfin code or SDK is in the app (`Packages/JellyfinMusicCore/Package.swift` names no other package) | Not collected | `Packages/JellyfinMusicCore/Sources/JellyfinMusicCore/Jellyfin/JellyfinAPI.swift`, `Accounts/ServerAccounts.swift`, `Accounts/SecretStore.swift` (Keychain) |
| Play reports, favorites, playlist edits | The user's own server | None | Not collected | `Personal/PersonalSync.swift` |
| Song title, artist, album and rounded length, for a lyrics lookup | **LRCLIB** (`lrclib.net`) over HTTPS, **only when the user turns the setting on**; it is off by default | The developer has none. LRCLIB is an external service the app calls, not code added to the app, so it is not a "third-party partner" by Apple's wording. LRCLIB may keep server logs; its privacy policy could not be read (PUBLIC_RELEASE.md T2, § 11 item 2) | Not collected (the user's choice; the cautious alternative is in § 1.4) | `Lyrics/LRCLIBClient.swift`; `FinMusic/Views/Settings/LyricsSettingsSection.swift` ("Asks LRCLIB (lrclib.net) when your server has none, sending only song details.") |
| Audio streams, artwork and lyrics **downloaded from** the server | Inbound only | — | Not data collection | `Playback/`, `Artwork/`, `Lyrics/` |
| Nothing else | — | — | — | No analytics, ads or tracking SDK; `NSPrivacyTracking` is `false` and `NSPrivacyCollectedDataTypes` is empty in `FinMusic/PrivacyInfo.xcprivacy` (V) |

Data that stays on the iPhone (Apple: "not collected"): listening history, the queue and position, settings, downloads, the artwork and lyrics caches, search history, crash reports (opt-in, at most 20, excluded from backup) and the app's logs (`docs/ARCHITECTURE.md` › Phase 05–09; `Privacy/CrashReportStore.swift`, `Privacy/DiagnosticsExport.swift`).

**The Diagnostics file.** Settings › Diagnostics builds a scrubbed text file and offers the system share sheet; nothing is sent automatically (`FinMusic/Views/Settings/DiagnosticsViews.swift`, `DiagnosticsExport`). The user decided that support will not ask for it; a user may still volunteer it. A file the user chooses to send by their own means is not the app transmitting data, so the label stays "Data Not Collected" (I). The privacy policy (`website/privacy.html`) says what the file contains and that sharing it is the user's choice.

### 1.3 Per data type (what App Store Connect asks per category; all "No")

| Apple's data type | Answer | Reason (V code, I conclusion) |
|---|---|---|
| Contact Info (name, email, phone, address, other) | No | Never asked for. The Jellyfin username goes only to the user's own server |
| Health & Fitness | No | Not used |
| Financial Info | No | No purchases in this version; later purchases would go through Apple only |
| Location | No | No location API in the sources (`grep -r CoreLocation` finds nothing) |
| Sensitive Info | No | Not used |
| Contacts | No | Not used |
| User Content (audio, photos, customer support, other) | No | Audio comes **from** the server. Lyrics lookups send song metadata, not user content, and only to LRCLIB when turned on |
| Browsing History | No | No web view; About links open in the system browser |
| Search History | No | Recent searches are stored on the iPhone only (`Storage/`, Phase 03 and 16) |
| Identifiers (User ID, Device ID) | No | The server's user ID and a per-install device ID travel only to the user's own server for authentication |
| Purchases | No | None |
| Usage Data (Product Interaction, Advertising Data, Other) | No | Play reports and favorites go to the user's own server; listening insights are computed on the iPhone (`Personal/ListeningInsights.swift`) |
| Diagnostics (Crash Data, Performance Data, Other) | No | MetricKit payloads are kept on the device when the user opts in; nothing is uploaded (`CrashReportStore`) |
| Surroundings, Body | No | Not used |
| Other Data | No | — |

**Tracking:** No. The app has no advertising, no ATT prompt, no IDFA (`NSPrivacyTracking = false`, no `AppTrackingTransparency` import).

**Privacy Policy URL:** required (PUBLIC_RELEASE.md G13); the draft page is `website/privacy.html`, hosted by the user (O6). **Privacy Choices URL:** optional; not needed.

### 1.4 Residual risks and the fallback

- Apple's definition turns on "you and/or your third-party partners". LRCLIB is neither, but App Review could read the lookup differently (PUBLIC_RELEASE.md § 11 item 4). **Fallback if asked:** declare **Other Data** (song title, artist, album, length), **Not Linked to You**, purpose **App Functionality**, for the opt-in LRCLIB lookup only. The user chose not to declare it up front.
- The privacy manifest already matches the label: no collected data types, no tracking, and the three required-reason APIs with reasons CA92.1, C617.1 and 85F4.1 (PUBLIC_RELEASE.md § 7.2, fixed in Phase 17). If a future version adds a third-party SDK or sends anything to a developer server, both the label and the manifest must change.
- If the support process ever asks users to send the Diagnostics file, revisit § 1.2: Manet declares "Diagnostics, Not Linked to You" (RESEARCH.md § 5.1).

## 2. Age rating

### 2.1 Apple's questionnaire (V; App Store Connect Help, "Age ratings values and definitions", downloaded 2026-11-09)

The questionnaire has applied in its current form since January 31, 2026 (PUBLIC_RELEASE.md R5). Its categories, as the page names them: **Violence** (Cartoon or Fantasy Violence; Realistic Violence; Prolonged Graphic or Sadistic Realistic Violence), **Sexuality or Nudity** (Mature or Suggestive Themes; Sexual Content or Nudity; Graphic Sexual Content and Nudity), **Mature Themes** (Profanity or Crude Humor; Horror/Fear Themes; Alcohol, Tobacco, or Drug Use or References), **Medical or Wellness** (Medical or Treatment Information; Health and wellness topics), **Chance-Based Activities** (Simulated Gambling; Contests; Loot Boxes; Gambling), **Capabilities** (Unrestricted Web Access; User-Generated Content; Messaging and Chat; Advertising), **In-App Controls** (Parental Controls; Age Assurance). "4+ Apps with this rating contain no objectionable material." Definitions quoted where an answer depends on them:

- Unrestricted Web Access: "Users can navigate to any webpage within the app or freely browse the web".
- User-Generated Content: "Includes the broad distribution of content created by users as a component of the app's intended user experience".
- Profanity or Crude Humor: "Offensive or vulgar language that may be considered rude, obscene, or inappropriate".

### 2.2 Draft answers (the user's choice: "4+: None everywhere")

| Question | Answer | Reason |
|---|---|---|
| Violence (all three) | None | No such content in the app |
| Sexuality or Nudity (all three) | None | No such content in the app |
| Profanity or Crude Humor | None | The app contains no language of its own beyond its interface. Song titles and lyrics come from the user's own server, or from LRCLIB when the user turns that on; the app neither supplies nor curates them. See § 2.3 |
| Horror/Fear Themes | None | — |
| Alcohol, Tobacco, or Drug Use or References | None | — |
| Medical or Treatment Information; Health and wellness topics | None | — |
| Simulated Gambling; Contests; Loot Boxes; Gambling | None | No such features (no StoreKit in this version either) |
| Unrestricted Web Access | No | No web view. The About screen's links (`FinMusic/Views/Settings/AboutView.swift`; `AboutLinks.swift` in the package makes a row only when its `FINMUSIC_*_URL` build setting is set) open the system browser, which is not browsing "within the app" |
| User-Generated Content | No | FinMusic distributes nothing between users. Each user sees their own library on their own server; there is no sharing, community or upload feature |
| Messaging and Chat | No | None |
| Advertising | No | None |
| Parental Controls | No | None in the app |
| Age Assurance | No | None |

**Resulting rating: 4+** (V for the mapping, from the page's "4+ … contain no objectionable material"). Five of the six comparable music apps are rated 4+ with no descriptors; Amperfy is 4+ with "User-Generated Content" declared (RESEARCH.md § 5).

### 2.3 Residual risk

Lyrics shown by the app can contain explicit words when the user's library or LRCLIB has them. The answers above treat them as the user's own content, which the app only displays, like the audio itself. The alternatives the user did not choose: declare "Infrequent or mild" Profanity or Crude Humor (would raise the rating), or declare User-Generated Content like Amperfy (Apple may then expect moderation and reporting features the app does not have). The App Review notes in `docs/store/LISTING.md` explain where the content comes from and that LRCLIB is off by default.

## 3. Related declarations that stay the user's (not drafted here)

- **Export compliance:** `ITSAppUsesNonExemptEncryption = NO` is already in the Info.plist (Phase 17); the yearly self-classification question is a legal one (PUBLIC_RELEASE.md § 7.5, § 11 item 6).
- **EU Digital Services Act trader status** (O4) and the **Paid Apps Agreement** (only with purchases).
- **Language:** English (U.S.) only, the user's choice (the app has no string catalog; PUBLIC_RELEASE.md N6).

## 4. Re-check of 2026-11-11 (Phase 28, the part that runs beside Phase 27)

**Citations.** Every file and folder cited in § 1 and § 2 exists in commit `924c602`: `Jellyfin/JellyfinAPI.swift`, `Accounts/ServerAccounts.swift`, `Accounts/SecretStore.swift`, `Personal/PersonalSync.swift`, `Personal/ListeningInsights.swift`, `Lyrics/LRCLIBClient.swift`, `Privacy/CrashReportStore.swift` (`maxReports = 20`), `Privacy/DiagnosticsExport.swift`, `Playback/`, `Artwork/`, `Lyrics/`, `Storage/`, `FinMusic/Views/Settings/DiagnosticsViews.swift`, `LyricsSettingsSection.swift` (the quoted sentence is unchanged), `AboutView.swift`, `FinMusic/PrivacyInfo.xcprivacy`. Phase 26 moved none of them; it added `Personal/Listening.swift` (one model of the listening history, on the iPhone like before). Two citations were made exact: the package file's path (§ 1.2) and where the About rows are decided (§ 2.2).

**What phases 25, 26, 29 and 30 added, read against the answers:**

- **Nothing new leaves the iPhone.** No file with a new destination was added. The only addresses added to the sources since `phase-22-approved` are made-up examples in help text and in a SwiftUI preview. `FinMusic/PrivacyInfo.xcprivacy`, `Config/FinMusic-Info.plist`, the entitlements, the widget, the package file and `LRCLIBClient.swift` are unchanged since that tag.
- **New data that stays on the iPhone:** which songs the user took out of Smart Cache and whether a listen was a whole one (Phase 29, the library database); the address chosen under "Connect Via" (Phase 30, saved with the server).
- **The playback log has more lines since Phase 30** (a request's connection, the kind of address as a word, launches). The log stays on the iPhone and is part of the Diagnostics file only when the user shares that file; the lines name no host. The stance in § 1.2 is unchanged.
- **Phase 30's listener check** connects to the app's own port on `127.0.0.1`. That is not a transmission off the device.
- No `CoreLocation` or `AppTrackingTransparency` import, and no web view (`WKWebView`, `SFSafariViewController`), in the app, the widget or the package (checked with `grep`).

**Result.** "Data Not Collected", the per-type answers, "Tracking: No" and the 4+ answers all stand as drafted. They remain the user's declarations.
