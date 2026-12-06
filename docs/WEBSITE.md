# The FinMusic website: preview, publish, maintain

The website is the folder `website/`: four pages and a "page not found" page, one stylesheet and a few images. It is plain HTML and CSS. Nothing has to be built, and the folder can be published as it is.

**Status (2026-11-11):** not published. Publishing, the hosting account, a domain and DNS are the user's own steps. Claude publishes nothing and contacts no host.

**The rules the pages keep** (Phase 22, confirmed in Phase 31): no JavaScript, no web fonts, no request to another host, no analytics, cookies or forms. The pages say only what the app does, and the privacy and terms pages' statements are changed only on purpose.

## 1. What each file is

| File | What it is |
|---|---|
| `index.html` | The landing page: introduction, five screenshots, what the app does, "Get it", "Questions". On a narrow screen the screenshots overlap as a deck and a tap brings one to the front. That uses five hidden radio buttons and CSS: no script, no form, nothing is sent anywhere |
| `privacy.html` | The privacy policy (marked as a draft) |
| `support.html` | Contact and the questions; each question opens on a click (`<details>`, no script) |
| `terms.html` | The Terms of Use (marked as a draft for legal review) |
| `404.html` | Shown by the host for an address that does not exist |
| `style.css` | The one stylesheet for all pages, light and dark |
| `robots.txt` | Tells search engines that every page may be read |
| `_headers` | Response headers for Cloudflare Pages (§ 5). A host that does not know the file does nothing with it |
| `favicon.ico` | The browser-tab icon (16, 32, 48 px) |
| `assets/icon.png` | The icon at 512 px; used as the Apple touch icon. `Design/AppIcon/README.md` says how it is made |
| `assets/icon-96.png`, `assets/icon-336.jpg` | The icon in the navigation and on the landing page |
| `assets/preview.jpg` | The image link previews show (1200 × 630) |
| `assets/screenshot-N.jpg`, `assets/screenshot-N-480.jpg` | Each of the five screenshots at 660 and at 480 px wide; the browser picks one |

## 2. Preview on the Mac

```bash
python3 -m http.server 8731 --bind 127.0.0.1 --directory website
```

Then open `http://127.0.0.1:8731/` in Safari. Stop the server with Control-C.

- `--bind 127.0.0.1` keeps the preview on this Mac only.
- After an edit, reload with Option-Command-R; this simple server lets the browser keep old copies.
- This server does not imitate the host: a wrong address shows Python's own error instead of `404.html`, and the `_headers` rules are not sent. Open `http://127.0.0.1:8731/404.html` to see the 404 page.
- The four pages can also be opened as files (double-click). `404.html` then shows without its styles, because its links start from the site's root (§ 6).

**Closer to what the host does:** the repository's own preview script serves on this Mac only, never lets the browser keep old copies, shows `404.html` for an address that does not exist, and with `--headers` sends the rules of `_headers`:

```bash
python3 scripts/website/serve.py website 8731 --headers
```

**On the iPhone, same Wi-Fi (your choice):** use the plain Python server for this, because the preview script answers on this Mac only. Run the first command of this section and leave out `--bind 127.0.0.1`, then open `http://<your Mac's name>.local:8731/` on the iPhone. While the server runs, the folder is readable by every device on that network; stop it afterwards.

## 3. Before publishing: placeholders and draft marks

Nothing personal is in the committed pages. These stand in the text in square brackets and must be filled or removed before the pages go public:

| Placeholder | Where |
|---|---|
| `[Placeholder: App Store link once published.]` | `index.html`, "Get it" |
| `[project contact placeholder]` | `index.html` ("Questions"), `privacy.html` (twice), `support.html` (Contact), `terms.html` (11. Contact) |
| `[developer name placeholder]` | the footer of all five pages |
| `[developer legal name placeholder]` | `privacy.html` ("Who is responsible"), `terms.html` (1. The app) |
| `Effective date: [placeholder]` | the header of `privacy.html` and of `terms.html` |
| `[placeholder, if required where you live]` (postal address) | `support.html`, Contact |
| `[Jurisdiction placeholder.]` | `terms.html`, 10. Governing law |

Draft marks, to remove when the texts are final:

- `privacy.html`, header: "Draft, not yet published."
- `terms.html`, header: "Draft for the developer's legal review; not yet published."
- `terms.html`, the first box: "This is a plain-language draft. It is not legal advice. Review it, or have it reviewed, before publishing."

Use a contact address made for the project. A personal address in these pages becomes public and stays in the Git history.

To find what is left:

```bash
grep -n -i -E 'placeholder|draft' website/*.html
```

## 4. Publish on Cloudflare Pages

Chosen by the user on 2026-11-11. The facts below are from Cloudflare's documentation as read on that day (`developers.cloudflare.com/pages/`); the dashboard's wording can change, so follow the linked page for the exact clicks. Things the documentation did not state are marked **not stated**: check them at the first deployment.

There are two ways. **Choose before you start: a project made by Direct Upload cannot be switched to Git integration later.**

| | A. Direct Upload | B. Git integration |
|---|---|---|
| What you do | Drag the `website` folder into the dashboard | Connect the repository once |
| An update | Upload the folder again | Every push to the chosen branch publishes |
| The repository | Not connected to Cloudflare | Cloudflare reads it (private repositories are supported) |
| Fits when | The site changes rarely and only when you say so | You want the site to follow the branch |

### A. Direct Upload (`get-started/direct-upload/`)

1. In the Cloudflare dashboard, create a Pages application and choose the upload option ("Drag and drop your files").
2. Name the project. The name becomes the address `<project>.pages.dev`.
3. Drag the folder `website` (the folder itself, or a zip of it) into the page and deploy. Limit: 1,000 files of 25 MiB each; the folder has 23 small files.
4. Open `https://<project>.pages.dev/` and run the checks in § 4.1.

The same from Terminal, if Node.js is installed: `npx wrangler pages deploy website`. It asks you to sign in to Cloudflare.

### B. Git integration (`get-started/git-integration/`, `configuration/build-configuration/`)

The website must be on the branch Cloudflare reads. It reaches `main` only when the Phase 31 branch is merged.

1. In the Cloudflare dashboard, create a Pages application and connect the Git repository.
2. Production branch: the branch to publish from.
3. Framework preset: none. Build command: leave it blank ("If you do not need a build step, leave the Build command field blank"; another page of the documentation says `exit 0`, which does the same).
4. The folder to publish is `website`. **Not stated** in the documentation for a site with no build step: set "Build output directory" to `website`. If the first deployment does not show the pages, set "Root directory (advanced)" to `website` instead and leave the output directory empty.
5. Deploy, then open `https://<project>.pages.dev/` and run the checks in § 4.1.

Every other branch gets a preview address (`<branch>.<project>.pages.dev`), which Cloudflare marks `noindex`. Free plan: 500 builds a month.

### 4.1 Check the first deployment

| Check | Expected |
|---|---|
| Open `/`, then Privacy, Support, Terms from the navigation | The four pages, in light and dark |
| The address bar after clicking Privacy | `/privacy`: Cloudflare redirects `privacy.html` to the address without `.html`. Both work |
| Open `/nothing/here` | The "Page not found" page, with its styles. **If the landing page appears instead, `404.html` was not published** (without it Cloudflare serves the root page for every unknown address) |
| `curl -sI https://<project>.pages.dev/ \| grep -i -E 'content-security\|x-frame\|cache-control'` | The `Content-Security-Policy` and `X-Frame-Options` lines from `_headers`; `cache-control: public, max-age=0, must-revalidate` (Cloudflare's default) |
| The same `curl` for `/nothing/here` | **Not stated** whether `_headers` applies to the 404 response. If the policy line is missing there, nothing breaks |
| Safari's Web Inspector, Console and Network, on each page | No messages; every request to your own address |

### 4.2 Your own domain (`configuration/custom-domains/`)

- A subdomain such as `finmusic.example.com`: add it in the Pages project first, then create a CNAME record to `<project>.pages.dev` at your DNS provider. The domain does not have to be managed by Cloudflare.
- A domain without a subdomain (`example.com`): the domain's nameservers must be at Cloudflare.

## 5. What `_headers` does

```
/*
  Content-Security-Policy: default-src 'none'; img-src 'self'; style-src 'self'; base-uri 'self'; form-action 'none'; frame-ancestors 'none'
  X-Frame-Options: DENY
```

- **The policy** lets a page load only the site's own stylesheet and images. A script, a font, a frame or anything from another host is refused by the browser. It turns "no tracking, no external requests" into a rule the browser enforces.
- **If something is added on purpose later** (an image from another host, an inline `style="…"`, a script), the browser blocks it silently until the policy is widened. Prefer putting the file into `assets/`.
- **`X-Frame-Options: DENY`** and `frame-ancestors 'none'` keep other sites from showing these pages inside a frame.
- **No cache rule.** Cloudflare Pages lets the browser re-check each file on every visit, and its documentation advises against longer lifetimes for files whose names stay the same (`style.css`, the images). So an updated page shows at once.
- Cloudflare adds `Referrer-Policy: strict-origin-when-cross-origin`, `X-Content-Type-Options: nosniff` and `Access-Control-Allow-Origin: *` by itself.
- To publish without these rules, delete the file. The pages do not depend on it.

## 6. After publishing: what to change

1. **The preview image's address.** In `index.html`, `privacy.html`, `support.html` and `terms.html`, the line `<meta property="og:image" content="assets/preview.jpg">` has a relative path, because the address was not known. Most link-preview services need the full address: change it to `https://<your address>/assets/preview.jpg`. With the address known you can also add, next to it, `<meta property="og:url" content="https://<your address>/…">` and `<link rel="canonical" href="https://<your address>/…">` per page. Use the addresses without `.html` on Cloudflare (`/`, `/privacy`, `/support`, `/terms`).
2. **The App Store link** in `index.html` ("Get it"), once the app is on the App Store. An App Store badge has Apple's own rules for use; store the image in `assets/` (§ 5).
3. **The addresses for App Store Connect:** the privacy policy URL is `https://<your address>/privacy`, the support URL `https://<your address>/support`.
4. **A sitemap** is not needed for five pages. If one is ever added, name it in `robots.txt` with a `Sitemap:` line.
5. **Another host, or a path instead of a root:**
   - Every link in the four pages is relative, so they work at `https://example.com/` and at `https://example.com/finmusic/` unchanged.
   - `404.html` is the one exception. A host serves it for unknown addresses at any depth, so it has `<base href="/">`. Under a path, change that to the path, for example `<base href="/finmusic/">`.
   - `robots.txt` only counts at the root of a host.
   - `_headers` is read by Cloudflare Pages. On another host, set the same headers in that host's own way or leave them out (whether a host reads a file of this name was not checked here).

**Follow-up in the app (not part of the website, a later phase):** once the pages are live, the app's About rows need their addresses in `Config/Shared.xcconfig`: `FINMUSIC_PRIVACY_POLICY_URL`, `FINMUSIC_TERMS_URL`, `FINMUSIC_SUPPORT_URL`, `FINMUSIC_SUPPORT_EMAIL`. Until then the rows stay hidden.

## 7. New screenshots

The screenshots come only from `Design/Screenshots` (the sample library: fictional names, generated covers, fixture lyrics). When they are retaken, make both sizes for each of the five and keep the file names:

```bash
sips -Z 1434 -s format jpeg -s formatOptions 88 Design/Screenshots/1-now-playing.png --out website/assets/screenshot-1.jpg
sips -Z 1043 -s format jpeg -s formatOptions 82 Design/Screenshots/1-now-playing.png --out website/assets/screenshot-1-480.jpg
```

(660 × 1434 and 480 × 1043 from a 1320 × 2868 original.) If a screen shows something different afterwards, check its `alt` text and caption in `index.html`.

### 7.1 The icon files

`favicon.ico`, `assets/icon-96.png`, `assets/icon-336.jpg` and `assets/preview.jpg` are made from the app icon in the asset catalog (which is only read):

```bash
scripts/website/make-images.sh
```

Run it after the app icon changes. Run again on an unchanged icon, it writes the same bytes, so `git status` stays clean. `assets/icon.png` (512 px) is made by the `sips` line in `Design/AppIcon/README.md`.

## 8. After any change, check

```bash
grep -n -o -E '<script|https?://[^"<) ]*|@import|url\(' website/*.html website/*.css
```

Expected: five matches and no more: the links to `https://lrclib.net` (`privacy.html`) and `https://jellyfin.org` (`support.html`), and three example addresses in the support page's text. Addresses added in § 6 step 1 will appear here too; they point at the site itself.

Then look at each page in Safari in light and dark, wide and at phone width, with the Web Inspector's console open. A change to `privacy.html` or `terms.html` changes a statement to the public: read the sentence again against what the app does (`docs/store/LISTING.md` § 4 lists the evidence for each claim).

Two checks are scripts in `scripts/website/` (Python's standard library only; they are not part of the published folder):

```bash
python3 scripts/website/contrast.py
```

It calculates the contrast of every colour pair in `style.css`, in light and dark, and fails if one is below the WCAG AA value. After adding a colour, add its pair to the list in the script.

```bash
python3 scripts/website/linkcheck.py http://127.0.0.1:8731/
```

Run it while `scripts/website/serve.py` is serving the folder. It follows every link, image and `srcset` entry of the five pages, including `404.html` as a host would serve it, and requests nothing outside this Mac. To check the site under a path, serve a copy of the folder whose `404.html` has the path in its `<base>`, with `--prefix /finmusic`, and give the script `http://127.0.0.1:8733/finmusic/`.

How the pages were checked in Phase 31 (contrast by calculation, 320 to 1280 px, keyboard, links from a root and from a path) is recorded in `docs/PHASE-31-LOG.md`.
