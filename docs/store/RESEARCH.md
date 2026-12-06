# Store-page research (Phase 22)

**Read on 2026-11-04, 17:27–17:36 UTC (12:27–12:36 EST).** Read only. Nothing was submitted, uploaded or signed in to. No forms were filled and no cookie banners were accepted. Pages were downloaded with `curl` into the session scratchpad (never the repository) and searched there. Apple documentation drawn by JavaScript was read through its public JSON (`https://developer.apple.com/tutorials/data/...json`). App Store listings were read from the JSON embedded in each `apps.apple.com` page. Screenshot and icon style was judged from 240-pixel-wide thumbnails of the listing images.

**Labels:** **V** = verified in the cited source (or, for L1, observed on this Mac). **I** = inference; no source says it in so many words.

**Spot-recheck on 2026-11-09, 18:43 UTC (13:43 EST):** S1, S2, S3, S4 (HTML) and S7, S8 (JSON) were downloaded again into the session scratchpad and searched for the statements in § 1–§ 4. Every limit, size and rule quoted below was found unchanged: name 2–30 characters (S2), subtitle 30 (S2, S4), promotional text 170 (S1, S4), description 4000 characters (S1), keywords 100 bytes (S1) / 100 characters (S4), What's New 4000 characters and review notes 4000 bytes (S1); screenshots "can't include alpha channels", "At least one screenshot for iPhone with Dynamic Island (medium display)", 1320 × 2868 and 1206 × 2622 portrait, "Starting in April 2027" for the iPhone Duo (S3); the HIG icon table (1024 × 1024 px, Default/dark/clear/tinted appearances), the Icon Composer background layer "full-bleed and opaque", and the change log's newest entry still "October 28, 2026" (S7); the asset-catalog guidance "Provide your tinted app icon as a grayscale image" and "Provide your dark app icon with a transparent background" (S8). The comparable apps (C1–C6) were not re-read. Nothing below was changed by the recheck.

**Recheck on 2026-11-11, 13:16 UTC (08:16 EST), Phase 28 (the user's choice "Download and compare"):** S1, S2, S3 and S4 (HTML) were downloaded again into the session scratchpad, read only, and searched by a script for the statements in § 1 and § 2. Every limit, size and rule was found unchanged:

- **S1:** promotional text 170 characters; description and What's New 4000 characters; "HTML format isn't supported"; keywords "up to 100 bytes" and "greater than two characters"; "Names of other apps or companies aren't allowed"; review notes "up to 4000 bytes"; promotional text "without requiring an updated submission".
- **S2:** name "at least two characters and no more than 30 characters"; subtitle "can't be longer than 30 characters".
- **S3:** "at least one screenshot and can upload up to 10 screenshots per device size in .jpeg, .jpg, or .png formats"; "Images can't include alpha channels or transparencies"; "At least one screenshot for iPhone with Dynamic Island (medium display)"; every size in the § 2 table that was searched for (1320 × 2868, 1290 × 2796, 1260 × 2736, 1206 × 2622, 1179 × 2556, 1284 × 2778, 1242 × 2688, and the iPhone Duo's 1398 × 2034 and 2007 × 2853); "Starting in April 2027"; the large Face ID class "Required if app runs on iPhone and screenshots for iPhone with Dynamic Island (large display) aren't provided"; "you only need to provide screenshots for the highest required resolution". The iPhone 18 Pro Max is still listed in the large class and the iPhone 17 Pro in the medium class.
- **S4:** subtitle "up to 30 characters long"; promotional text "up to 170 characters long"; keywords "limited to 100 characters total, with terms separated by commas and no spaces"; "at any time without having to submit a new version".

The conflict on S3 (§ 6 item 1) stands: the heading names the medium class as required, the per-class notes describe a chain around the large classes. The user chose to capture the medium class as well as the large one (`Design/Screenshots/README.md` says what exists). Not re-read this time: S5, S6, the icon pages S7 to S14 and S16 (Phase 28 has no icon work, the user's choice "None"), the review guidelines S15, the comparable apps C1 to C6. **L1 on 2026-11-11:** Xcode 27.1 (27A9275) as before; this Mac has no iPhone 17 Pro simulator of its own, so one named "FinMusic Shots" (device type iPhone 17 Pro, iOS 27.0) was created for the medium class at the user's choice, and its captures are 1206 × 2622. Nothing below was changed by this recheck.

**Copyright:** Apple's wording is quoted only in short fragments that state a limit or rule. The other apps' descriptions and captions are paraphrased, not copied. Each app's subtitle is recorded because the task asks for it.

## Sources

"No date" means the page shows no document date. Apple pages carry only a "© 2026" footer. For App Store listings, the "document date" is the date of the latest version shown.

| ID | Title | URL | Document date | Read (UTC) |
|---|---|---|---|---|
| S1 | App Store Connect Help: Platform version information | https://developer.apple.com/help/app-store-connect/reference/app-information/platform-version-information | No date | 17:27 |
| S2 | App Store Connect Help: App information | https://developer.apple.com/help/app-store-connect/reference/app-information/app-information | No date | 17:27 |
| S3 | App Store Connect Help: Screenshot specifications | https://developer.apple.com/help/app-store-connect/reference/app-information/screenshot-specifications | No date. Mentions "Starting in April 2027" | 17:27 |
| S4 | Creating your product page | https://developer.apple.com/app-store/product-page/ | No date | 17:27 |
| S5 | App Store Connect Help: Manage your App Store assets (where `.../upload-app-previews-and-screenshots` now redirects) | https://developer.apple.com/help/app-store-connect/manage-app-information/manage-your-app-store-assets | No date | 17:28 |
| S6 | App Store asset best practices | https://developer.apple.com/app-store/asset-best-practices/ | No date | 17:28 |
| S7 | Human Interface Guidelines: App icons (JSON) | https://developer.apple.com/design/human-interface-guidelines/app-icons | Change log, newest entry: **October 28, 2026** ("Added guidance for app icon format options") | 17:28 |
| S8 | Xcode: Configuring your app icon using an asset catalog (JSON) | https://developer.apple.com/documentation/xcode/configuring-your-app-icon | No date | 17:28 |
| S9 | Xcode: Creating your app icon using Icon Composer (JSON) | https://developer.apple.com/documentation/xcode/creating-your-app-icon-using-icon-composer | No date | 17:28 |
| S10 | Icon Composer | https://developer.apple.com/icon-composer/ | No date | 17:27 |
| S11 | Xcode 26 Release Notes (JSON) | https://developer.apple.com/documentation/xcode-release-notes/xcode-26-release-notes | No date | 17:28 |
| S12 | Xcode 27 Release Notes (JSON) | https://developer.apple.com/documentation/xcode-release-notes/xcode-27-release-notes | No date | 17:28 |
| S13 | Release notes for Xcode 26.0.1, 26.1, 26.2, 26.3, 26.4, 26.4.1, 26.5, 26.6, 27.1, 27.2 and 27.3 beta (JSON; searched for icon and asset-catalog items) | https://developer.apple.com/documentation/xcode-release-notes | No date | 17:33 |
| S14 | Adopting Liquid Glass, § App icons (JSON) | https://developer.apple.com/documentation/technologyoverviews/adopting-liquid-glass | No date | 17:32 |
| S15 | App Review Guidelines | https://developer.apple.com/app-store/review/guidelines/ | "Last Updated: October 16, 2026" | 17:27 |
| S16 | Apple Developer Forums thread 96003 (community posts, not documentation; read with a summarizing fetch tool) | https://developer.apple.com/forums/thread/96003 | Created January 2018 | 17:33 |
| L1 | This Mac: CoreSimulator device profiles (`/Library/Developer/CoreSimulator/Profiles/DeviceTypes/*.simdevicetype/Contents/Resources/capabilities.plist`) and `xcodebuild -version` (Xcode 27.1, 27A9275) | local | n/a | 17:31–17:35 |
| C1 | App Store: Manet Music | https://apps.apple.com/us/app/manet-music/id6470928235 | Version v1.1.1, 2026-10-30 | 17:29 |
| C2 | App Store: Finamp | https://apps.apple.com/us/app/finamp/id1574922594 | Version 1.0.2, 2026-10-26 | 17:29 |
| C3 | App Store: Plexamp | https://apps.apple.com/us/app/plexamp/id1500797510 | Version 4.12.4, 2025-07-14 | 17:29 |
| C4 | App Store: Amperfy Music | https://apps.apple.com/us/app/amperfy-music/id1530145038 | Version 2.1.1, 2026-08-13 | 17:29 |
| C5 | App Store: SubStreamer | https://apps.apple.com/us/app/substreamer/id1012991665 | Version 8.1.5, 2026-10-06 | 17:30 |
| C6 | App Store: play:Sub Music Streamer | https://apps.apple.com/us/app/play-sub-music-streamer/id955329386 | Version 2026.10.24, 2026-10-24 | 17:30 |

These IDs are separate from the M1–M5 IDs in `docs/research/PUBLIC_RELEASE.md`.

---

## 1. Product page text limits

| Field | Limit | Exact quote | Source | Label |
|---|---|---|---|---|
| App name | 2–30 characters | "at least two characters and no more than 30 characters" | S2 (also S4; S15 2.3.7: "App names must be limited to 30 characters.") | V |
| Subtitle | 30 characters | "This can’t be longer than 30 characters." | S2 (S4: "up to 30 characters long") | V |
| Promotional text | 170 characters | "This property can’t be longer than 170 characters." | S1 (S4: "up to 170 characters long") | V |
| Description | 4000 characters, plain text | "Limited to 4000 characters." and "HTML format isn't supported." | S1 | V |
| Keywords | 100 **bytes** (S1) or 100 **characters** (S4) | S1: "You can provide up to 100 bytes of content." S4: "limited to 100 characters total, with terms separated by commas and no spaces" | S1, S4 | V |
| What's New | 4000 characters | "Limited to 4000 characters." | S1 | V |
| App Review notes (not shown on the page) | 4000 bytes | "The Notes field can contain up to 4000 bytes." | S1 | V |

Further rules:

- **Promotional text can change without a new version.** S1 says it works "without requiring an updated submission". S4 says you can update it "at any time without having to submit a new version". It doesn't affect search ranking (S4). **V**
- **Description and subtitle change only with a new version** (S4, "when you submit a new version"). The name can be edited until submission, and later with a new version (S2). **V**
- **Keyword rules (S1):** each keyword is "greater than two characters". Don't repeat the app name or company name, because the app is already searchable by them. "Names of other apps or companies aren't allowed." **V**
- **Keyword rules (S4):** use commas with no spaces between terms; spaces inside a phrase are fine. Avoid plurals of words already included, category names, the word "app", duplicates and special characters. Don't use trademarked terms, competing app names or irrelevant terms. **V**
- **Bytes and characters:** for plain ASCII English, a byte and a character are the same, so 100 is 100 either way. Accented letters and typographic quotes take 2–3 bytes in UTF-8. Count bytes to be safe. **I**
- **What's New** isn't available for the first version. It's required for every later version (S1). S15 2.3.12 requires significant changes to be listed. **V**
- **Description guidance (S4):** a concise paragraph, then a short list of main features. The first sentence matters most, because it shows before "more". Don't include prices or stuffed keywords. **V**
- **Subtitles (S15 2.3.7):** subtitles "should not include inappropriate content, reference other apps, or make unverifiable product claims". **V.** A subtitle such as "for Jellyfin" names a server product that also has its own apps. Manet and Finamp do this today (C1, C2). Small residual risk. **I**
- **Other platforms (S15 2.3.10):** metadata mustn't include names, icons or imagery of other mobile platforms. **V**
- **In-app purchases** (not chosen for FinMusic): display name 35 characters, description 55 (S4). **V**

---

## 2. Screenshot sizes

**General rules (S3, V)**
- At least 1 and at most 10 screenshots per device size, in `.jpeg`, `.jpg` or `.png`. Screenshots are localizable (S1), so the count is 1–10 per device size per localization (**I**, from S1 and S3 together). App previews: up to 3 per localization per device size (S1).
- "Images can’t include alpha channels or transparencies."
- **Status bar:** S3 lists "with/without status bar" sizes only for the old 4", 3.5" and 9.7" classes. It states nothing about the status bar for current iPhones. **V.** For current sizes the screenshot is the full screen, status bar included. **I**
- **Scaling:** if the UI is the same across sizes, "you only need to provide screenshots for the highest required resolution", and App Store Connect scales them down.
- **Inches:** S3 no longer labels iPhone classes in inches, except the 4" and 3.5" classes. It uses class names. The class icon files hint at the old labels (for example `devices-6-7-inch.svg` for the large Dynamic Island class). **V** (the file names). That this class is the former "6.9-inch / 6.7-inch" slot is **I**.

| Class on S3 (iPhone) | Devices listed (abridged) | Accepted portrait sizes (px) | S3 note or requirement |
|---|---|---|---|
| iPhone Duo (new) | iPhone Duo | 1398 × 2034 (outer), 2007 × 2853 (inner) | Required from April 2027 for apps built with the iOS 27.1 SDK or later; adds an "optimized" badge |
| **Dynamic Island (large display)** | iPhone Air, **iPhone 18 Pro Max**, 17 Pro Max, 16 Pro Max, 16 Plus, 15 Pro Max, 15 Plus, 14 Pro Max | 1260 × 2736; 1290 × 2796; **1320 × 2868** | Falls back to scaled "Face ID (large display)" shots |
| Face ID (large display) | 14 Plus, 13 Pro Max, 12 Pro Max, 11 Pro Max, 11, XS Max, XR | 1284 × 2778; 1242 × 2688 | "Required if app runs on iPhone and screenshots for iPhone with Dynamic Island (large display) aren't provided" |
| **Dynamic Island (medium display)** | iPhone 18 Pro, 17 Pro, 17, 16 Pro, 16, 15 Pro, 15, 14 Pro | 1179 × 2556; **1206 × 2622** | Falls back to scaled "Face ID (large display)" shots |
| Face ID (medium display) | 17e, 16e, 14, 13 family, 12 family, 11 Pro, XS, X | 1170 × 2532; 1125 × 2436; 1080 × 2340 | Falls back to Dynamic Island (medium) |
| Home Button (large) | 8 Plus, 7 Plus, 6S Plus, 6 Plus | 1242 × 2208 | Falls back to Face ID (medium) |
| Home Button (medium) | SE (3rd, 2nd gen), 8, 7, 6S, 6 | 750 × 1334 | Falls back to Home Button (large) |
| Home Button 4" and 3.5" | SE (1st gen), 5S… / 4S, 4 | 640 × 1096 or 1136; 640 × 920 or 960 | Status-bar variants |

All rows **V** (S3). Landscape is the same sizes swapped.

**What is required (S3, V):** the page's "Required device sizes" says, for iPhone, "At least one screenshot for iPhone with Dynamic Island (medium display)". For iPad (only if the app supports iPadOS), at least one for the 13-inch display.

**Conflict on the page:** the heading names the **medium** Dynamic Island class as required. The per-class notes instead describe a chain in which the large Face ID class is required unless large Dynamic Island shots are provided. See § 6. **V** (both texts), **I** (that they conflict).

**For a 6.9" iPhone (the iPhone 18 Pro Max):**
- It is listed under **iPhone with Dynamic Island (large display)** (S3). **V**
- The iPhone 18 Pro Max simulator renders **1320 × 2868 px** at scale 3 (L1). The iPhone 17 Pro Max simulator does too. **V**
- So its full-screen simulator screenshots match the accepted **1320 × 2868** portrait size exactly. **I**
- On this Mac, the iPhone 17 Pro, iPhone 17 and iPhone 18 Pro simulators render **1206 × 2622** (medium class), and the iPhone Air renders 1260 × 2736 (L1). **V**
- Safest set (**I**):
  - 1320 × 2868 from the iPhone 18 Pro Max;
  - 1206 × 2622 for the medium class, which the page's heading names as required. Take these on the iPhone 17 Pro or iPhone 17 simulator, never the iPhone 18 Pro (project rule).
  - The two aspect ratios differ slightly (0.4603 vs 0.4600). Resizing 1320 × 2868 to 1206 × 2622 would need a crop of about 2 px, or a slight stretch.

**What screenshots may show (S15, V):**
- 2.3.3: screenshots must "show the app in use", and "not merely the title art, login page, or splash screen". Text and image overlays are allowed.
- 2.3.8: screenshots must suit a 4+ rating even if the app is rated higher.
- S5 points to guidelines 2.3.3 and 2.3.4 for screenshots and previews.
- S6: show the core experience, lead with the strongest features, avoid using the whole image for accolades or calls to action.
- S4: the first 1–3 screenshots appear in search results when there's no preview. If the app supports Dark Mode, consider at least one dark screenshot.

---

## 3. App icon specification

| Item | Finding | Source | Label |
|---|---|---|---|
| Size | iOS, iPadOS, macOS: square layout, **1024 × 1024 px**. The system scales it down for Settings, notifications and so on | S7 (Specifications table) | V |
| App Store icon | In an asset catalog, the App Store image comes from the "iOS 1,024pt image well". With an Icon Composer file, that file represents the icon "across iOS … and the App Store" | S8, S9 | V |
| Format | Two options: a nonlayered bitmap (PNG) or a layered Icon Composer file. Apple prefers Icon Composer. A bitmap is segmented by the system into foreground and background to make dark and tinted variants | S7 (added 2026-10-28) | V |
| Shape and mask | Square artwork. The system masks it to a rounded rectangle matching the device's curvature. Provide square, unmasked layers: pre-masked layers make edges "look jagged" | S7, S14 | V |
| Layout | Keep primary content centered to avoid truncation. Use the grids in the production templates from Apple Design Resources. "Irregularly shaped icons receive a system-provided background." | S7, S14 | V |
| Appearances | Default, dark, clear light, clear dark, tinted light, tinted dark. Variants you don't provide are generated automatically | S7 | V |
| Dark variant (asset catalog) | "Provide your dark app icon with a transparent background so the system-provided background can show through." | S8 | V |
| Tinted variant (asset catalog) | "Provide your tinted app icon as a grayscale image." | S8 | V |
| Asset catalog appearances | iOS and iPadOS support Light, Dark and Tinted. In Xcode, choose Single Size, then the Any, Dark and Tinted appearances, which add two more image wells | S8 | V |
| Light icon opacity | No current Apple page found says, in so many words, that the default PNG must be opaque. S7 says an imported **background layer** must be "full-bleed and opaque". S3 forbids alpha only in screenshots. A 2018 forum thread (S16) quotes the upload validation error: the App Store icon "can't be transparent nor contain an alpha channel" | S7, S16 (community) | V (texts), I (that it still applies) |
| Color spaces | sRGB; Gray Gamma 2.2 (grayscale); Display P3 (wide gamut on iOS) | S7 | V |
| Design guidance | Simple concept, few shapes. A solid or gradient background. Text only when essential. Illustrations rather than photos. Avoid very thin lines. Let the system add highlights, shadows and blur. Keep features consistent across appearances. Base the dark icon on the light one and avoid excessive brightness | S7, S14 | V |

Recommendation: export the light 1024 PNG with no alpha channel and full-bleed colour. **I**

---

## 4. Icon Composer and iOS 18

**Answer: yes, with a caveat.** An Icon Composer `.icon` file in the project also produces the icon on earlier systems such as iOS 18. Xcode generates bitmap icon images from it at build time. **V** (S9)

- **S9, Overview:** if the app's Minimum Deployments include earlier releases without the new icon style and Liquid Glass, "Xcode automatically generates app icon images at build time for those releases" from the Icon Composer file. **V**
- **S9, Important (the caveat):** adding the `.icon` file replaces the existing icon asset catalog. For earlier releases, Xcode generates "a similar-looking version of the Liquid Glass icon". To show your existing icon on earlier releases, keep using an asset catalog. **V**
- **S12 (Xcode 27, Icon Composer 2.0):** once the icon looks right in both design generations, "add it to your Xcode project to use it with all OS versions". **V**
- **S11 (Xcode 26):** a resolved issue, "Icon Composer icons back deploy to older versions of iOS … with inconsistent rendering", which shows back-deployment is supported and was fixed. **V**
- **S13:** the Xcode 26.0.1 release notes fix "Lighten", "Darken" and "Screen" blend modes being compiled as "Normal". No other icon items were found in 26.1–26.6 or 27.1–27.3 beta. **V**
- **Not stated by Apple:** whether the images generated for iOS 18 include separate **dark and tinted** iOS 18 variants taken from the `.icon` file's Dark and Mono annotations, or only a light image. See § 6. To check: build with the `.icon` file, run on an iOS 18 simulator runtime (if installed), and switch the home screen to Dark and Tinted. **I**

**Can a project keep both a `.icon` file and `AppIcon.appiconset` with the same name, and which wins?**
- Both can exist. **S9 note:** the latest Xcode "uses the Icon Composer file instead of an existing `AppIcon` asset catalog". **V**
- In General › App Icons and Launch Screen, the App Icon name must match the `.icon` file name without its extension. You can have several `.icon` files, but only one matches that name (S9). **V**
- So with both named `AppIcon`, the `.icon` file wins on all OS versions, and the asset catalog's PNGs are not used for the primary icon. **I** (from the S9 note)

**Practical points:**
- Icon Composer opens from Xcode › Open Developer Tool › Icon Composer (S9). The separate download "Requires macOS Tahoe 26.4 or later" (S10). **V**
- It previews Default, Dark and Mono, and Mono covers clear and tinted (S9, S10). **V**
- It imports SVG or PNG layers. Up to four groups. No background colour in the artwork, because Icon Composer adds it. Convert text to outlines. Don't export the canvas mask (S9). **V**
- Using it is a GUI step for the user (Phase 22 file). **I**

---

## 5. Comparable apps

All six are in the Music category, rated 4+, and on the US storefront. **V** (C1–C6)

### 5.1 Manet Music (C1)

- **Subtitle:** "Your music player for Jellyfin" (same as on 2026-10-29). **V**
- **Seller:** an organization. Requires iOS 18.0 or later. Also on iPad and Mac. Four languages. **V**
- **Description, about 1,080 characters:**
  - The first line is a requirement notice wrapped in asterisks: you need a Jellyfin server and an account.
  - Then a one-sentence pitch naming Jellyfin and "free".
  - Then six short feature headings, each with a single asterisk bullet sentence: offline, Siri, CarPlay, native iOS, design, Shortcuts.
  - A separator, then one line saying the optional Manet+ subscription unlocks custom app icons and supports development.
  - Ends with Apple's standard EULA URL. **V**
- **Screenshots:** 3 iPhone (1242 × 2688), 1 iPad, 1 Mac. **V**
  - Each shows a black device frame on a soft grey-green background, with two lines of caption above: a bold coloured headline and a smaller grey benefit line. **V** (thumbnails)
  - The first two show light UI, the third dark UI (now playing). **V**
  - The library shown has real commercial album covers and artist names. **V** (thumbnails)
- **Privacy:** "Data Not Linked to You: Diagnostics". **V**
- **Age rating:** 4+. **V**
- **Icon:** a rounded square with a pink background. In the centre is a translucent, white, dome-shaped cute character with two closed, smiling eyes; it reads like a jelly or jellyfish bell. Glassy, Liquid Glass style. **V** (thumbnail)
  - A cute jellyfish character for FinMusic would sit close to this icon. **I**
- **Price:** free. One IAP: Manet+ $9.99. **V**
- **Other apps the listing suggests** (names only): Fintunes, Jellify, Discrete, Finer Player, JellyBox Player and Yuzic (Jellyfin); SubStreamer, Nautiline, flo (Subsonic/Navidrome); Amperfy. **V**
  - Many Jellyfin clients use "Fin" or "Jelly" in their names. **I**

### 5.2 Finamp (C2)

- **Subtitle:** "Jellyfin Music Player". **V**
- **Seller:** an individual. iOS 15.0 or later. Also on iPad, Mac and Vision. 37 languages. Open source. **V**
- **Description, about 2,640 characters:**
  - Opens with a short pitch paragraph: a free Jellyfin player for music you own, which respects privacy.
  - Then a separate requirement sentence with a link to jellyfin.org.
  - Then a long hyphen list of about 25 features with indented sub-bullets: gapless, ReplayGain, synced lyrics, transcoding, downloads, queue, CarPlay, radio and more.
  - Ends with a GitHub issues link and a sentence saying it is a third-party client with no official ties to the Jellyfin project. **V**
- **Screenshots:** 7 iPhone (1206 × 2622, the medium class), 1 iPad. **V**
  - White or very light grey backgrounds. Black-framed phones, some tilted or overlapping, sometimes cropped at the edge. **V** (thumbnails)
  - Two-line captions with key words in bold, alternating above and below the phone.
  - The first shows the app's logo and a one-line positioning statement.
  - The last shows three phones in light and dark themes.
  - Content uses a "Demo" server and non-commercial-looking artists. **V** (thumbnails)
- **Privacy:** "Data Not Collected". **V**
- **Age rating:** 4+. **V**
- **Icon:** a dark navy rounded square with a stylized "F": a blue-to-purple gradient swoosh with a play triangle inside. **V** (thumbnail)
  - This is close to the "purple-to-blue gradient" chosen for FinMusic, so the FinMusic motif should differ clearly. **I**
- **Price:** free, no IAPs. **V**

### 5.3 Plexamp (C3)

- **Subtitle:** "Fall in love with your music!" **V**
- **Seller:** Plex Inc. iOS 13.0 or later. **V**
- **Description, about 1,950 characters:**
  - The first line is a requirement notice in asterisks: a Plex Media Server and a Plex account.
  - Then a humorous origin sentence and a pitch sentence.
  - Then five ALL-CAPS headings, each with a short playful paragraph (audio, visuals, discovery, offline, small touches), and a joke heading.
  - Ends with social links and a terms URL. **V**
- **Screenshots:** 10 iPhone (1242 × 2688; a file name shows an iPhone 11 Pro Max simulator from 2020), 10 iPad. **V**
  - Full-bleed screenshots with no frames and no captions. Dark UI over colourful blurred backgrounds taken from the album art. Real commercial albums. **V** (thumbnails)
- **Privacy:**
  - "Data Linked to You": Contact Info, Identifiers, Usage Data, Diagnostics.
  - "Data Not Linked to You": Health & Fitness. **V**
- **Age rating:** 4+. **V**
- **Icon:** black square with a flat gold or yellow outlined chevron arrow (Plex's brand shape). **V** (thumbnail)
- **Price:** free with IAPs: Plex Pass $6.99 a month, $69.99 a year, $979.00 lifetime. **V**

### 5.4 Amperfy Music (C4)

- **Subtitle:** shows "Music". **V.** That is probably the category shown because no subtitle is set. **I**
- **Seller:** an individual. iOS 26.0 or later. English only. Open source (GPLv3). **V**
- **Description, about 810 characters:**
  - Four plain opening sentences: what it plays (Ampache or Subsonic music and podcasts), offline downloads, and that it needs a self-hosted Ampache or Subsonic server.
  - Then a "Features:" heading with about 14 one- to three-word hyphen bullets.
  - Ends with GitHub links. **V**
- **Screenshots:** 5 iPhone (1320 × 2868, from an iPhone 17 Pro Max simulator according to the file names), 6 iPad, 4 Mac. **V**
  - Raw simulator screenshots: no frames, no captions, light UI. **V** (thumbnails)
  - Placeholder content: "Example Artist"-style names with landscape photos as covers. **V** (thumbnails)
- **Privacy:** "Data Not Collected". **V**
- **Age rating:** 4+, with "Contains: User-Generated Content". **V**
- **Icon:** a bright blue gradient rounded square with a glassy white and light-blue node graph (three circles joined by lines). **V** (thumbnail)
- **Price:** free, no IAPs. **V**

### 5.5 SubStreamer (C5)

- **Subtitle:** "Stream Your Own Music Library". **V**
- **Seller:** an individual. iOS 16.4 or later. English. Open source (GPL-3.0). **V**
- **Description, about 2,320 characters:**
  - Opens with a one-sentence summary: free, open source, your personal server, with key features.
  - Then a short three-part slogan line, and a paragraph framing the app as your own streaming service with no ads, subscriptions or data collection.
  - Then a sentence listing tested and compatible servers.
  - Then seven ALL-CAPS headings, each with a paragraph, ending with an open-source note. **V**
- **Screenshots:** 9 iPhone (1320 × 2868), 9 iPad. **V**
  - Raw full-bleed screenshots, dark UI, no frames or captions. Real-looking independent releases as cover art. **V** (thumbnails)
- **Privacy:** "Data Not Collected". **V**
- **Age rating:** 4+. **V**
- **Icon:** a light-blue gradient rounded square with white vertical sound-wave bars. Glassy. **V** (thumbnail)
- **Price:** free, no IAPs. **V**

### 5.6 play:Sub Music Streamer (C6)

- **Subtitle:** "Delightful Subsonic Client". **V**
- **Seller:** an individual. iOS 16.0 or later. Eight languages. #30 in the Music chart. **V**
- **Description, about 3,380 characters:**
  - The first line repeats the subtitle.
  - Then a pitch paragraph naming supported servers and places to play (CarPlay, Chromecast).
  - Then about ten ALL-CAPS headings with "•" bullet lists: new feature, auto-play, servers, audio, play anywhere, offline, browse, playlists, customization, connection, scrobbling.
  - Ends with a requirement paragraph (minimum Subsonic API version) and a note that some features depend on the server. **V**
- **Screenshots:** 10 iPhone (1284 × 2778, the large Face ID class), 9 iPad. **V**
  - Raw full-bleed screenshots, dark UI, status-bar time 09.41, no frames or captions. **V** (thumbnails)
  - Album art and artist photos are **blurred**. **V** (thumbnails)
- **Privacy:** "Data Not Collected". **V**
- **Age rating:** 4+. **V**
- **Icon:** a dark indigo-to-blue gradient rounded square with a white cloud whose shape forms a music note. **V** (thumbnail)
- **Price:** $4.99 to buy, plus five optional tip IAPs from $1.99 to $99.99. **V**

### Patterns across apps

- **Server requirement:** all six state it. Two put it as the very first line, in asterisks (C1, C3). Others put it in the second paragraph (C2), the fourth sentence (C4) or the closing paragraph (C6). **V**
- **Server named:** the Jellyfin clients name Jellyfin in the subtitle (C1, C2). Finamp adds a "no official ties" sentence (C2). **V**
- **Description shape:** a pitch, then headed sections with bullets. ALL-CAPS headings are common (C3, C5, C6). Lengths run from about 800 to 3,400 characters, all well under 4,000. **V**
- **Privacy labels:**
  - The four small and open-source clients show "Data Not Collected" (C2, C4, C5, C6).
  - Manet declares Diagnostics, not linked (C1).
  - Only Plex, with a company account system, has linked data (C3). **V**
- **Screenshot styles:**
  - Two styles appear: designed panels with a device frame and a two-line benefit caption (both Jellyfin clients, C1 and C2), or raw full-bleed screenshots with no caption (C3–C6). **V**
  - Dark UI is the most common. **V**
  - Counts range from 3 to 10. **V**
  - Sizes vary (1206 × 2622, 1242 × 2688, 1284 × 2778, 1320 × 2868), so Apple's scaling accepts all of them. **I**
- **Library content in screenshots:** three approaches. Real commercial covers (C1, C3); placeholder or demo content (C2, C4); blurred art (C6). FinMusic's planned sample library with generated art matches the placeholder approach. **I**
- **Icons:** all are rounded squares with one simple light motif on a coloured or gradient background. Blue and purple gradients are common (C2, C4, C5, C6). Only Manet uses a cute character, on pink (C1). **V**
- **Monetization:** free with no IAP (C2, C4, C5); a cosmetic supporter subscription (C1); tips on a paid app (C6); a company subscription (C3). **V**

---

## 6. Could not verify

1. **Which iPhone screenshot class App Store Connect enforces.** S3's heading names "Dynamic Island (medium display)" as required. Its per-class notes describe a different fallback chain built around the large classes. Checking would need App Store Connect. **Safe course (I):** upload 1320 × 2868 and 1206 × 2622.
2. **The inch labels.** S3 no longer says "6.9-inch". The large Dynamic Island class is matched to the 6.9" iPhones by its device list (iPhone 18, 17 and 16 Pro Max) and the 1320 × 2868 simulator size. The "6-7-inch" icon file name doesn't match "6.9". **I**
3. **The opaque light icon.** No current Apple documentation found says the default (light) 1024 PNG must have no alpha channel. The only source is a 2018 forum thread quoting the upload error (S16). Searched: S7, S8, S9, S14, and a web search limited to developer.apple.com.
4. **Dark and tinted icons on iOS 18 from `.icon`.** Apple says Xcode generates icon images for earlier releases (S9). It doesn't say whether those include separate iOS 18 dark and tinted images built from the file's Dark and Mono annotations. Searched: S7, S9, S10, S11, S12, S13, S14. Needs an iOS 18 simulator or device test.
5. **Keyword limit unit.** S1 says 100 bytes; S4 says 100 characters. Treat it as 100 bytes. **I**
6. **The status bar** in current-size screenshots: S3 is silent.
7. **The listings themselves:**
   - Amperfy's subtitle: "Music" appears where the subtitle goes; it may be the category, not a set subtitle.
   - The screenshot and icon descriptions come from 240-pixel thumbnails, so small caption details may be misread.
   - The listings can change after 2026-11-04.
8. **Not checked:** Arpeggi and Narjo (not needed after SubStreamer and play:Sub). The other Jellyfin clients in Manet's suggestions (Fintunes, Jellify, Discrete, Finer Player, JellyBox Player, Yuzic).
