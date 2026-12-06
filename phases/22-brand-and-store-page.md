# Phase 22 — Brand and store-page prep (icon, listing, screenshots, website, privacy and rating drafts)

## Goal
An original FinMusic app icon in the app's asset catalog, and everything a future App Store product page needs drafted in the repository, ready for when the user enrolls. Nothing is uploaded, hosted or submitted. This closes `docs/research/PUBLIC_RELEASE.md` N1 (no icon) and § 12 steps 2 and 9, and drafts the material for § 12 steps 10, 15 and 16.

## Not gated
The free personal team is enough. Phase 21 (CarPlay) stays `BLOCKED` until its own gate is met.

## Decisions already made (the user, 2026-11-04, asked with options after a first round of three sketches)

| Question | The user's answer |
|---|---|
| Which logo direction to refine | **"Jellyfish with a music logo in the middle of it. A jellyfish floating sideways where its tentacles are music waves, or some fitting cute character logo."** and **"A. Ripple fin"** (a fin rising through sound ripples). Not chosen: "B. Waveform fin", "C. Wave f" |
| Icon colors | **"Purple-to-blue gradient"** |
| What to prepare for the store page | **"Listing text", "Screenshots", "Website pages", "Privacy and rating"**, and: **"We can get inspiration from other similar apps like Manet and others"** |
| How to track it | **"New Phase 22 (Recommended)"**: this file, approved by the user before work starts; Phase 21 stays `BLOCKED` |

## Icon constraints (verified)
- **Jellyfin branding guidelines** (https://jellyfin.org/docs/general/contributing/branding/, read 2026-11-04). The page describes the Jellyfin logo as "the rounded-triangle-within-a-triangle shape". Third parties must not use it as their logo, and "Do not simply rotate the logo shape, or include it inside of another logo". The colour gradient is allowed: "we do permit the use of our colour gradient on your logo; we simply request that you use a unique logo design/shape." The page gives no hex values and says nothing about jellyfish, mascots or characters.
  - So the jellyfish needs a round, soft bell, with no triangle or triangle-in-triangle shape anywhere in the icon. The gradient is allowed.
  - **[I] Remaining risk:** a jellyfish, Jellyfin's gradient and a "Fin" name together tie FinMusic closely to Jellyfin. The guidance allows this, but the Jellyfin project could still object, as with the name (PUBLIC_RELEASE.md J3).
- **App Review** (PUBLIC_RELEASE.md G5, G6): no other developer's icon, brand or name, so no "Jellyfin" text in the icon. Nothing confusingly similar to Apple Music, so no white beamed notes on a red-to-pink background.
- **Rights** (G7): the icon must be original. No stock art, fonts or traced images unless their licenses are recorded.

## Decisions asked at the start (with options and previews; the user's choice)
- **Icon round 2:** the jellyfish variants (a music symbol in the bell; floating sideways with wave tentacles; a cute character) and the Ripple fin, all in the purple-to-blue gradient. Then the final pick and its refinements, round by round until the user picks one.
- **The gradient's exact colors** (from FinMusic's own purple, or closer to Jellyfin's) and its direction.
- **Dark and tinted variants:** iOS 18 shows both on the home screen.
- **Icon format:** first check Apple's documentation for two things. Does an Icon Composer `.icon` file from Xcode 27 also produce the icon on iOS 18.0? Or does iOS 18 need the asset catalog's 1024 px light, dark and tinted images? Icon Composer is a GUI tool, so using it is the user's step.
- **Rendering the vector master to PNG:** no SVG renderer is installed (`rsvg-convert`, Inkscape and ImageMagick weren't found, 2026-11-04). The options include a small Swift script using Apple frameworks (check first that they can draw SVG) or a tool the user installs. Nothing gets installed without asking.
- **Listing:** the tone, which features lead, the keywords, and the subtitle. Jellyfin may appear in the subtitle or description only as an interoperability reference, for example "a music player for your Jellyfin server" (J1).
- **Screenshots:** which screens, light or dark, plain or with captions, and how many.
- **Website:** which pages (landing, privacy policy, support; Terms of Use only if chosen) and their look. Hosting is the user's (O6), and so is the project contact. Never put the user's personal email in committed files; use placeholders until the user supplies a project contact.
- **Privacy label and age rating:** O5 (LRCLIB lookups; whether support would ever receive a Diagnostics file) and O9 (lyrics and explicit content; English only).
- Whether the widget extension's empty `AppIcon` set needs an image (check what Xcode expects).

## Scope
1. **Research (read only):** the App Store pages of comparable apps: Manet Music and Finamp (PUBLIC_RELEASE.md M1, M3), and others the user names or that fit, for example Amperfy and Plexamp.
   - Record their patterns: subtitle, how the description is structured, screenshot style and captions, privacy label, icon style.
   - Don't copy their text or art. Use at most a short quote per app, with attribution.
   - From Apple's documentation, with dates: the product page rules, meaning the limits for name, subtitle, promotional text, description and keywords; the screenshot sizes for current iPhones; and the icon specification.
2. **Icon:**
   - concepts, then the user's pick;
   - a vector master (SVG) in `Design/AppIcon/` at the repository root (outside every target);
   - 1024 px PNGs for light, dark and tinted in `FinMusic/Assets.xcassets/AppIcon.appiconset/` with their file names in its `Contents.json`, or a `.icon` file if the user chooses Icon Composer.
   - No `project.pbxproj` edit: the asset catalog is in a synchronized folder.
3. **Listing text:** a draft in `docs/store/LISTING.md` with each field's character count against Apple's limit. English only (N6).
4. **Screenshots:**
   - taken from the bundled sample library (`-FinMusicMockLibrary sample`, generated placeholder art) with a fictional server name;
   - on the **iPhone 18 Pro Max** simulator only (never the iPhone 18 Pro, which runs the user's other app);
   - saved in `Design/Screenshots/` at Apple's required size.
   - No real album, song or lyric text (G7 and the project rule).
5. **Website:** static pages in `website/` (landing, privacy policy, support, and Terms of Use if chosen).
   - They say what the code does: no data sent to the developer, crash reports stay on the iPhone unless the user shares them, LRCLIB is opt-in (PUBLIC_RELEASE.md § 7.1, § 7.3, § 7.4).
   - No analytics and no external scripts or fonts.
   - Placeholders for the contact. Claude doesn't host or publish them.
6. **Privacy and rating drafts:** `docs/store/PRIVACY_AND_RATING.md`, with draft answers for the App Privacy questions and the age rating. Each answer cites the code it rests on. They are marked as drafts, because the declarations are the user's (PUBLIC_RELEASE.md § 12, "Never Claude's").
7. **Docs:** update PUBLIC_RELEASE.md (N1's status, the § 12 steps covered), `docs/PRODUCT_REQUIREMENTS.md` (the icon line) and `docs/ARCHITECTURE.md` (where the icon and store material live).

## Acceptance and actual verification
- The icon is in the asset catalog.
- `SIMULATOR_NAME="iPhone 18 Pro Max" scripts/build.sh` passes with no asset-catalog warnings.
- The signed `generic/platform=iOS` build passes.
- A simulator home-screen screenshot shows the icon in light mode, and in dark and tinted where the simulator allows.
- `scripts/test.sh`: the change is assets and docs, so ask the user whether to run it (25–80 minutes depending on load).
- Listing fields are within the verified limits (counts recorded); screenshots are at the verified sizes and come from the sample library only.
- The website pages open locally in a browser with no console errors and no external requests.
- Then `AWAITING_USER_VALIDATION`.

## Manual user validation
- Install on the iPhone (Product › Run). Check the icon on the home screen in light, dark and tinted (home screen › Edit › Customize), and in Settings, Spotlight and the App Library.
- Read the listing text, look at the screenshots, and open the website pages.
- Confirm that the privacy and rating drafts match what you mean to declare.

## Out of scope
- App Store Connect, enrolling, paying, uploads, TestFlight and submission.
- Hosting or publishing the website.
- Contacting Apple, the Jellyfin project, LRCLIB or other developers.
- StoreKit, a subscription screen, alternate app icons and app preview videos (not chosen).
- CarPlay (Phase 21, `BLOCKED`).
- Legal declarations (privacy answers, age rating, EU trader status, export compliance): all the user's.
