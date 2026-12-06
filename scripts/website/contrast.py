#!/usr/bin/env python3
"""WCAG 2 contrast of the FinMusic website's colour pairs, read from the custom properties at the
top of website/style.css (the light values, and the dark ones in the prefers-color-scheme block).

Text needs 4.5:1 (3:1 when large: 24 px, or 18.66 px bold); focus rings and other non-text parts
need 3:1. The tinted box's colours are composited over the page colour first. If a colour pair is
added to the stylesheet, add it to PAIRS below.

Usage, from the repository root:
  python3 scripts/website/contrast.py                     (reads website/style.css)
  python3 scripts/website/contrast.py <path to style.css>

The exit status is 0 when every pair passes. Standard library only.
"""
import re
import sys

path = sys.argv[1] if len(sys.argv) > 1 else "website/style.css"
css = open(path, encoding="utf-8").read()
dark_start = css.index("@media (prefers-color-scheme: dark)")
dark_end = css.index("*, *::before", dark_start)


def parse(block):
    found = {}
    for name, value in re.findall(r"--([a-z0-9-]+):\s*([^;]+);", block):
        value = value.strip()
        if value.startswith("#") and len(value) == 7:
            found[name] = tuple(int(value[i:i + 2], 16) for i in (1, 3, 5)) + (1.0,)
        elif value.startswith("rgba("):
            found[name] = tuple(float(x) for x in value[5:-1].split(","))
    return found


def over(top, bottom):
    alpha = top[3]
    return tuple(top[i] * alpha + bottom[i] * (1 - alpha) for i in range(3)) + (1.0,)


def luminance(colour):
    def channel(v):
        v /= 255
        return v / 12.92 if v <= 0.03928 else ((v + 0.055) / 1.055) ** 2.4
    r, g, b = (channel(v) for v in colour[:3])
    return 0.2126 * r + 0.7152 * g + 0.0722 * b


def ratio(a, b):
    hi, lo = sorted((luminance(a), luminance(b)), reverse=True)
    return (hi + 0.05) / (lo + 0.05)


light = parse(css[:dark_start])
dark = dict(light)
dark.update(parse(css[dark_start:dark_end]))

PAIRS = [
    # (what, foreground, background, minimum)
    ("body text on the page", "text", "bg", 4.5),
    ("body text on a panel (the notice, a question box)", "text", "panel", 4.5),
    ("muted text on the page (footer, placeholders)", "muted", "bg", 4.5),
    ("muted text on a panel", "muted", "panel", 4.5),
    ("link on the page", "accent", "bg", 4.5),
    ("link on a panel", "accent", "panel", 4.5),
    ("header text on the gradient, top", "on-sky", "sky-0", 4.5),
    ("header text on the gradient, middle", "on-sky", "sky-1", 4.5),
    ("captions and note on the gradient, bottom", "on-sky", "sky-2", 4.5),
    ("text on the tinted box, lavender end", "text", "tint-0/bg", 4.5),
    ("text on the tinted box, blue end", "text", "tint-1/bg", 4.5),
    ("muted placeholder on the tinted box, lavender end", "muted", "tint-0/bg", 4.5),
    ("muted placeholder on the tinted box, blue end", "muted", "tint-1/bg", 4.5),
    ("link on the tinted box, lavender end", "accent", "tint-0/bg", 4.5),
    ("link on the tinted box, blue end", "accent", "tint-1/bg", 4.5),
    ("focus ring on the page (non-text)", "focus", "bg", 3.0),
    ("focus ring on a panel (non-text)", "focus", "panel", 3.0),
    ("focus ring on the tinted box (non-text)", "focus", "tint-0/bg", 3.0),
    ("focus ring on the gradient, top (non-text)", "on-sky", "sky-0", 3.0),
    ("focus ring on the gradient, bottom (non-text)", "on-sky", "sky-2", 3.0),
]

failures, worst = 0, None
for name, tokens in (("light", light), ("dark", dark)):
    print(f"--- {name} ---")
    for what, fg, bg, minimum in PAIRS:
        if "/" in bg:
            top, bottom = bg.split("/")
            background = over(tokens[top], tokens[bottom])
        else:
            background = tokens[bg]
        r = ratio(tokens[fg], background)
        passed = r >= minimum
        failures += not passed
        if worst is None or r - minimum < worst[0]:
            worst = (r - minimum, name, what, r, minimum)
        print(f"{r:5.2f}:1  (min {minimum})  {'ok' if passed else 'FAIL'}  {what}  [{fg} on {bg}]")
print(f"{2 * len(PAIRS) - failures} of {2 * len(PAIRS)} pairs pass; "
      f"smallest margin: {worst[3]:.2f}:1 against {worst[4]} ({worst[1]}, {worst[2]})")
sys.exit(1 if failures else 0)
