# FinMusic app icon

The icon is drawn from geometry by `generate.py` (Python 3 standard library only): a soft,
translucent glass jellyfish with two oval eyes, whose two legs are music notes, on a
lavender-to-blue gradient. Every shape is round: the bell's corners, its softly waved skirt, the
stems' ends, the note heads and the eyes. No fonts, stock art or traced images are used, so the icon is original work (App Review
2.3.9 / 5.2.1, `docs/research/PUBLIC_RELEASE.md` G5, G7). Nothing in the icon is a triangle, so it
stays clear of the Jellyfin logo shape (`phases/22-brand-and-store-page.md` › Icon constraints),
and it carries no text.

## Files

| File | What it is |
|---|---|
| `generate.py` | The source of truth. Edit this, run it, and the three SVGs are rewritten |
| `AppIcon.svg` | Light (default) appearance: opaque full-bleed lavender-to-blue background, white glass |
| `AppIcon-Dark.svg` | Dark appearance: transparent background (the system draws its own), the glass tinted lavender to blue |
| `AppIcon-Tinted.svg` | Tinted appearance: the same drawing in grayscale on a transparent background |
| `render-png.swift` | Renders an SVG to a 1024 × 1024 sRGB PNG with AppKit (Apple's own SVG support); nothing to install |

The rendered PNGs live in the app's asset catalog, `FinMusic/Assets.xcassets/AppIcon.appiconset/`
(`AppIcon.png`, `AppIcon-Dark.png`, `AppIcon-Tinted.png`), named in its `Contents.json`. The widget
extension's `AppIcon` set stays empty on purpose: the widget target sets no icon name and the
widget gallery shows the app's icon. `website/assets/icon.png` is a 512 px copy of the light icon.

## Regenerate and render

```bash
python3 -B Design/AppIcon/generate.py
swift Design/AppIcon/render-png.swift Design/AppIcon/AppIcon.svg        FinMusic/Assets.xcassets/AppIcon.appiconset/AppIcon.png --opaque
swift Design/AppIcon/render-png.swift Design/AppIcon/AppIcon-Dark.svg   FinMusic/Assets.xcassets/AppIcon.appiconset/AppIcon-Dark.png
swift Design/AppIcon/render-png.swift Design/AppIcon/AppIcon-Tinted.svg FinMusic/Assets.xcassets/AppIcon.appiconset/AppIcon-Tinted.png
sips -Z 512 FinMusic/Assets.xcassets/AppIcon.appiconset/AppIcon.png --out website/assets/icon.png
```

`-B` keeps Python from writing a `__pycache__` folder into the repository. `--opaque` writes the
light icon without an alpha channel (App Store Connect rejects a transparent App Store icon;
`docs/store/RESEARCH.md` § 3). The dark and tinted PNGs keep their alpha channel.

## How the drawing avoids double-painted glass

The glass is translucent, so any shape painted twice would show as a brighter patch. The bell is
therefore one closed outline (dome, round corner, waved skirt, round corner) instead of a fill plus
a rounding stroke, and each note is one path whose stem and head subpaths run in the same direction
(nonzero fill = their union). The bell's gradient uses `userSpaceOnUse` so it runs from the crown to
the skirt regardless of the path's bounding box.

The skirt has four low points with soft rises between them. The two outer low points are exactly
where the round bottom corners end, and the two legs hang from them, 64 px (the corner radius) in
from the bell's edges. The eyes are superellipses (`EYE_POWER` 2.8): at 28 × 64 px a plain ellipse
comes to a point at its narrow ends, and the superellipse keeps them round.

## Palette

| Appearance | Background | Bell (crown → skirt) | Rim | Notes | Highlight | Eyes |
|---|---|---|---|---|---|---|
| Light | diagonal `#B9A4F8` → `#8FA9F6` → `#66B8F4` | white 40 % → 15 % | white 85 % | white 70 % | white 80 % | `#4A3DA6` 80 % |
| Dark | transparent | `#C9B6FB` 62 % → `#7FBDF6` 30 % | `#DDD2FF` 90 % | `#BFD3FB` 80 % | white 75 % | `#1B1638` 85 % |
| Tinted | transparent | white 55 % → 22 % | white 90 % | white 85 % | white 85 % | `#1A1A1A` 75 % |

## Apple's requirements (read 2026-11-04, rechecked 2026-11-09; `docs/store/RESEARCH.md` § 3–4)

- 1024 × 1024 px, square, unmasked: the system applies the rounded-rectangle mask.
- Asset catalog on iOS: Light, Dark and Tinted. "Provide your dark app icon with a transparent
  background", "Provide your tinted app icon as a grayscale image" (Xcode documentation).
- Icon Composer (`.icon`) was not chosen: it is a GUI step, and whether iOS 18 would get separate
  dark and tinted images from it is not stated by Apple. The deployment target is iOS 18.0.

## Design record (the user's choices)

| Date | Round | Choice |
|---|---|---|
| 2026-11-04 | 1 (three sketches: Ripple fin, Waveform fin, Wave f) | Jellyfish with a music motif, plus "A. Ripple fin" to refine; a purple-to-blue gradient |
| 2026-11-04 | 2–6 (chat only, before the pause for Phase 23) | "4 One waveform ring": a translucent purple jellyfish inside one waveform ring and two ripples on blue water |
| 2026-11-09 | Format and rendering | Asset-catalog PNGs; `render-png.swift`. The round-6 design went into the catalog first ("1 Draft: blue water", "None, lock it", dark "A Draft, transparent", tinted "A Draft grayscale") |
| 2026-11-09 | 7 (after the first validation report) | The user: "I think we should still work on the icon. i want an even more simplified jellyfish that is even more opaque. We can also look to getting rid of the ripples as well." Four solid designs were shown; the user answered with a new brief: "lets make a very opaque jellyfish that has 4 notes as its legs dangling under. I want rounded shapes and no sharp edges to look friendly" |
| 2026-11-09 | 8 (note legs: straight stems, swaying stems, smooth bell, with a face) | "1 Straight stems", and: "I want the jellyfish to be rounded and very very translucent. Or at least not contrast so extreme with the background. Sort of like how Manet's icon looks like. I also want something simple, soft, friendly, and cohesive for the overall design in terms of design and colors." |
| 2026-11-09 | 9 (glass, four palettes) | "2 Lavender to blue"; translucency "More translucent" |
| 2026-11-09 | Dark (white glass, lavender-blue glass, own deep background) | "B Lavender-blue glass". Tinted stays a grayscale of the same drawing (the earlier choice) |
| 2026-11-09 | 10 (after the second report) | The user: "i think the tentacle notes are too long. Lets shorten them by 10% I also want to see what it would look like if the tentacle notes were more spaced out as well. I also want to get rid of the reflective shine on it." Three versions with a wider bell were shown; the user: "none of those are more spaced. You just made the jellyfish wider. I meant to keep the size of the jellyfish the same, but shorten the tentacles but space out the gap between them to start closer to the edges of the jellyfish. Ask me for clarity if there are questions. I also think i like the look of the shine more than no shine. unless we have a way to fill that empty space and the boring matte look without it" |
| 2026-11-09 | 11 (same bell size; legs near the edges or a little less; inside the bell: shine, soft glow, inner dome, plain) | "B A little less" (legs 121 px apart, were 100; corner radius 64, was 46), "1 Shine (as now)". Stems 10 % shorter: 176, 254, 203, 275 px (were 196, 282, 226, 306) |
| 2026-11-10 | 12 (leg-to-body ratio: legs 20 % or 35 % shorter, with the body unchanged or scaled up) | The user: "i feel like the ratio of the legs/note are too long compared to the body." Then, on the sheet: "i want an inbetween from the current and A" (A = legs 20 % shorter, body unchanged). Applied: stems another 10 % shorter, 158, 229, 183, 248 px; the longest leg is now about 0.94 of the bell's height (was 1.03); bell unchanged, moved down 14 px to re-centre |
| 2026-11-10 | 13 (music signal: beamed legs, legs with flags, notes inside the bell, bolder legs) | The user: "i like it but i just feel like it doesnt convey that it is a music app enough"; on the sheet: "i dont like any of these" |
| 2026-11-10 | 14 (notes on a staff, headphones, sound waves, two big notes) | "i like the direction of E with how subtle it is. Lets place the notes to be in actual note locations on the staff. I also want you to draft me jellyfish with just 2 notes sort of like apple music's simple logo but with our jellyfish" |
| 2026-11-10 | 15 (staff with the heads on real positions: true size or compact; two-note drafts: beam under the bell, bell as the beam, tilted bell) | Staff: "E1 True size". Two notes: "Im liking t2 but lets keep the 4 waves on the bottom of the jellyfish and space out the 2 notes towards the edges of the fish like how the current one looks but with the middle 2 notes removed and the outer 2 thick like in your new design." Direction: "Not decided yet" |
| 2026-11-10 | 16 (the two outer notes, thick: as now, left note lower, medium heads) | "u1 but when looking at it, it just looks like a music note with a bowl cut wig on. How can we retain the jellyfish look and characterize it more? should we just use 2 waves rather than 4?" |
| 2026-11-10 | 17 (two waves, thin tentacles between the notes, a face, an inner bell) | "Maybe the face can be no mouth, just 2 cute minimalist eyes that are still the same color as the face design you made. Maybe eyes like cinnamoroll from sanrio." and "V1 Two waves" |
| 2026-11-10 | 18 (eyes only: wide-set ovals, round dots, bigger ovals; two or four waves) | "lets do w3 but make them longer vertically"; skirt: "Four waves" |
| 2026-11-10 | 19 (the W3 eyes at three heights) | "x2 but make the skinnier ends more rounded to be more of an oval rather than pointy." |
| 2026-11-10 | 20 (soft oval, pill, wider ellipse) | "Y1 Soft oval"; "Yes, apply it". Applied: two legs under the skirt's outer low points (stems 42 px wide, 158 and 248 px long; heads 140 × 104 px), the four-wave skirt, two soft-oval eyes (28 × 64 px, 200 px apart), no mouth. The staff (round 15, "E1 True size") belongs to the four-note version and was not applied |

**Other icons the user named as references, and how this one differs.** [I]

- **Manet Music's icon** (`docs/store/RESEARCH.md` § 5.1: a translucent white dome character with
  closed, smiling eyes on pink): named as the feel to aim for in round 8. Shared: the soft glass
  treatment, and since round 20 a face. Different: FinMusic's has open oval eyes and no mouth, two
  music notes as legs, a waved skirt, and a lavender-to-blue background instead of pink; it was
  drawn from its own geometry.
- **Apple Music's double-note symbol:** named in round 14 ("sort of like apple music's simple logo
  but with our jellyfish"). FinMusic's two notes are not beamed (the jellyfish's bell joins them),
  they belong to a character with eyes, and the background is lavender to blue, not red to pink
  (`phases/22-brand-and-store-page.md` › Icon constraints; App Review 5.2.5).
- **Cinnamoroll (Sanrio):** named in round 17 for its eyes. Only the idea of two plain upright
  ovals was taken, which is a common way to draw eyes; nothing else of that character (ears, tail,
  cheeks, mouth, colours) is in the icon.

Residual risk: a reviewer or a rights holder could still see a resemblance to any of these; nobody
was contacted.
