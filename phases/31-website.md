# Phase 31 — Website: redesign, polish, ready to host (static pages only)

## Goal
Rework the look of the four website pages in `website/` and make the folder deployable as it is on a static host the user names. Nothing is uploaded, hosted or published by Claude: the user publishes it.

## Origin and decisions already made
- The website was built in Phase 22 (`docs/PROGRESS.md` › Phase 22): `index.html`, `privacy.html`, `support.html`, `terms.html`, `style.css`, `assets/icon.png` and five JPEG screenshots. The user's choices then: **"Also Terms of Use"** (four pages) and the look **"Minimal, icon colours"**. It has never been hosted, so the app's About rows stay hidden (`FINMUSIC_*_URL` unset).
- On 2026-11-11, while Phase 27 (device checks) and the parallel part of Phase 28 were running, the user asked: **"is there a phase for the website? i would like to also simultaneously work on that as well"**. There was none; the only planned website work was one item of Phase 28 (refresh the screenshots, fill placeholders, check locally).
- Asked what the work should be (several could be chosen), the user chose **"Redesign and polish"** and **"Ready to host"**. **"More content" was not chosen:** no new sections or pages beyond what hosting needs. Asked who owns `website/`, the user chose **"The website phase (Recommended)"**: the Phase 28 session leaves the folder alone and this phase takes refreshed screenshots from `Design/Screenshots` when they are ready.
- This is a second exception to "one phase at a time" (`docs/HANDOFF-PHASE-28-PARALLEL.md` is the first; `docs/HANDOFF-PHASE-31-WEBSITE.md` records this one). Phase 27 stays the current phase.
- This phase file was written by Claude on 2026-11-11.
- **Reviewed by the user on 2026-11-11**, at the start of the phase, before any decision or change. It was shown as a summary (goal, scope, rules, acceptance, out of scope) together with three clarifications Claude proposed after reading the pages: **A** the full list of placeholders and the draft marks, **B** the wording of the `grep` check, **C** the preview image's address. The user's answer: **"Approve with the edits"**. The three are applied below and marked (A), (B), (C). The start decisions are still open.

## State of the website (read 2026-11-11; re-check at the start)
- Four pages of about 4 to 6 KB each and one stylesheet (4 KB). System font stack, no JavaScript, no external scripts, fonts or images, `prefers-color-scheme` light and dark, a header band in a deeper cut of the icon's lavender-to-blue gradient, FinMusic's accent purple, one column of 44 rem.
- `index.html`: icon and name, a lead paragraph, the requirements notice, five screenshots at 220 × 478, a six-item feature list, "Get it" and "Questions" with placeholders, a footer with the not-affiliated line.
- Placeholders still in the pages **(A)**: the App Store link (`index.html`); the project contact (all four pages); the developer name (every footer) and the developer's legal name (`privacy.html`, `terms.html`); the effective dates (`privacy.html`, `terms.html`); a postal address (`support.html`); the jurisdiction (`terms.html`).
- Draft marks **(A)**: "Draft, not yet published." in the header of `privacy.html`; "Draft for the developer's legal review; not yet published." in the header of `terms.html`; and the Terms page's notice "This is a plain-language draft. It is not legal advice. Review it, or have it reviewed, before publishing." **The draft marks stay until the user says otherwise.**
- Links between pages are relative (`privacy.html`, `assets/…`). There is no 404 page, no social-preview metadata, no favicon set beyond `assets/icon.png`, no `robots.txt`, no deploy notes.
- The screenshots are Phase 22's (48 pt list covers, the old Downloads screen). Phase 28 retakes them.

## Decisions asked at the start (with options)
1. **The design direction.** Two or three directions shown as rendered mock-ups of the landing page, in light and dark, before anything is built: for example the present look refined (spacing, type scale, a stronger hero), a screenshot-led page (larger images, perhaps in device frames drawn in CSS), a feature-led page (cards per feature). The user's pick, or a mix, is what gets built.
2. **The constraints from Phase 22:** no JavaScript, no web fonts, no external requests. Recommended: keep all three. They are why the pages are fast, need no cookie notice and match the privacy page's "no tracking".
3. **The static host**, which decides the deploy notes and a few details: GitHub Pages, Cloudflare Pages, Netlify, the user's own server, or undecided (then the folder is kept host-neutral). And whether it will sit at a domain's root or under a path, which decides how links must be written.
4. **Placeholders.** If the user has a project contact and a developer name, they type them in chat; otherwise the placeholders stay. Never a personal email in a committed file unless the user says it is the project's public contact.
5. **Screenshots on the site meanwhile.** Keep Phase 22's until Phase 28's retakes exist (recommended), or leave the gallery out until then. Raw screenshots or framed.
6. **Commits:** one per increment on this phase's branch (recommended), or one at the end. Never pushed.

## Rules for this phase
- **Files:** only `website/`, one new guide `docs/WEBSITE.md` (how to preview and publish), one new work log `docs/PHASE-31-LOG.md`, and this phase file (for the user's review of it). No Swift code, no `project.pbxproj`, no `Config/`, no signing file, nothing under `Design/` or `docs/store/` (Phase 28's), and none of the shared documents (`docs/PROGRESS.md`, `docs/HANDOFF.md`, `docs/ROADMAP.md`, `docs/ARCHITECTURE.md`, `docs/research/PUBLIC_RELEASE.md`, the other files under `phases/`) until the user says the main checkout is free.
- **Own worktree and branch.** Never the main checkout, never `main`; no merge, rebase, tag or push without asking.
- **No simulator, no iPhone, no server.** This phase needs a browser only. Previews are served from `127.0.0.1`; a temporary preview configuration is removed afterwards.
- **Nothing leaves the Mac:** no upload, no hosting account, no DNS, no online validator or page-speed service, no contact with a host, Apple, Jellyfin, Tailscale, LRCLIB or other developers.
- **The pages say only what the app does.** Texts stay as they are unless the layout needs a shorter or longer one; any changed claim is checked against `docs/store/LISTING.md` § 4 (read only). The privacy page's statements are not weakened or widened. No analytics, trackers, cookies, forms or embedded third-party content.
- **Original work.** No other app's or site's layout, artwork or wording is copied. No Apple badge or device image until the app is published and the user asks (Apple's marks have their own rules). Device frames, if chosen, are drawn in CSS.
- **Screenshots come only from `Design/Screenshots`** (the sample library: fictional names, generated covers, fixture lyrics). No album, song or lyric text from the user's library anywhere.
- **Accessibility:** WCAG AA contrast in light and dark, a text alternative for every image, visible keyboard focus, no motion that ignores `prefers-reduced-motion`, usable at 320 px width and at 200 % text size.

## Scope
1. **Look at today's pages** in light and dark at phone, tablet and desktop widths, and list what is weak (hierarchy, spacing, the screenshot row on narrow screens, the feature list's density).
2. **Mock-ups** for decision 1, shown to the user; then the chosen direction for `index.html` and `style.css`.
3. **The other three pages** in the same system: readable long text (privacy, terms), the support page's questions easy to scan, consistent header and footer.
4. **Ready to host**, as decision 3 says:
   - links and asset paths that work at a domain's root and under a path;
   - a `404.html` in the site's look;
   - per page: title, description, social preview tags with a preview image made from the icon, language, theme colour for light and dark (a canonical address only if the site's address is known);
   - **(C)** most link-preview services don't resolve a relative image path, so the preview image's address is written in full only once the site's address is known. Until then the form of that tag is the user's choice, asked with decision 3, and `docs/WEBSITE.md` names what to fill in after publishing;
   - icons: a favicon and an Apple touch icon made from the approved icon (`Design/AppIcon` masters, read only);
   - `robots.txt` (and a sitemap only if the host and address are known);
   - image sizes: each screenshot in the sizes the layout uses, with `width`, `height` and lazy loading below the first screen; the page weight recorded;
   - cache and header notes for the chosen host where it reads them from a file in the folder.
5. **`docs/WEBSITE.md`:** how to preview locally, what each file is, how to publish on the chosen host step by step (the user's steps), what to change after publishing (the placeholders, the App Store link), and the follow-up below.
6. **Screenshots:** when the user says Phase 28's retakes are ready, take them from its branch (`git show <branch>:Design/Screenshots/…`, read only) and make the site's JPEGs from them.
7. **Recorded as a follow-up, not done here:** once the pages are live, the app's About rows need the addresses (`FINMUSIC_PRIVACY_POLICY_URL`, `FINMUSIC_TERMS_URL`, `FINMUSIC_SUPPORT_URL`, `FINMUSIC_SUPPORT_EMAIL` in `Config/Shared.xcconfig`). That is an app change for a later phase.

## Acceptance and actual verification
- Every page (the four and `404.html`) rendered in light and dark at 390, 768 and 1280 px wide: screenshots of each kept in the scratchpad or `build/`, not committed.
- Console: no messages. Network: every request to `127.0.0.1` or `localhost`; none external. The commands are recorded and the preview configuration removed.
- Every internal link and asset path resolves, served from the root and from a sub-path.
- Contrast of text and controls checked by calculation for both appearances; keyboard order and focus checked; 320 px and 200 % text checked.
- **(B)** No JavaScript, no web font and no external request unless decision 2 allowed it. The `grep` for `<script`, `http://`, `https://`, `@import`, `url(` is recorded and every match explained. Five matches are expected, because the reader clicks or reads them and the page loads nothing from them: the outbound links to `https://lrclib.net` (`privacy.html`) and `https://jellyfin.org` (`support.html`), and three example addresses in the support page's text (`http://192.168.1.20:8096`, `https://music.example.com`, `http://`). Any other match (for example a metadata tag that needs the site's full address, see (C)) is listed with its reason.
- Page weight per page (HTML, CSS, images) recorded before and after.
- `git status`: only `website/`, `docs/WEBSITE.md`, `docs/PHASE-31-LOG.md` and, if the review changed it, this phase file.
- Then the phase is ready for the user's review. Its status in `docs/PROGRESS.md`, the merge into `main` and the tag `phase-31-approved` wait until the user says the main checkout is free.

## Manual user validation
1. Open the pages in Safari on the Mac in light and dark, wide and narrow: the design is the one chosen, nothing overlaps or is cut off.
2. Open them on the iPhone (AirDrop the folder, or the local address on the same Wi-Fi if the user wants): readable, the screenshots swipe or stack as designed.
3. Read `privacy.html` and `terms.html` once more: nothing says more or less than before.
4. Follow `docs/WEBSITE.md` up to, not including, publishing: every step is clear for the host chosen.

## Out of scope
- Publishing, hosting accounts, domains, DNS, certificates: the user's.
- New content: more pages or sections, FAQ, release notes, a blog ("More content" was not chosen).
- Any change to the app, including the About rows' addresses; the store listing and the screenshots themselves (Phase 28); a legal review of the Terms page.
- Analytics, newsletters, forms, comment systems, cookie banners.
