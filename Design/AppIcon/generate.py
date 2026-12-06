#!/usr/bin/env python3
"""Generates FinMusic's app icon masters (SVG) from code.

The design (Phase 22, the user's choices of 2026-11-09 and 2026-11-10): a soft, translucent glass
jellyfish with two oval eyes, whose two legs are music notes, on a lavender-to-blue gradient.
Every shape is round: the bell's corners, its softly waved skirt, the stems' ends, the note heads
and the eyes. Everything is drawn here from geometry: no fonts, stock art or traced images.

Writes, next to this file:
  AppIcon.svg         light (default) appearance, full-bleed opaque gradient background
  AppIcon-Dark.svg    dark appearance, transparent background (the system draws it)
  AppIcon-Tinted.svg  tinted appearance, grayscale on a transparent background

Run with `python3 -B Design/AppIcon/generate.py` (-B keeps a __pycache__ folder out of the
repository), then render the PNGs with render-png.swift (see README.md). Standard library only.
"""
import math
import os

HERE = os.path.dirname(os.path.abspath(__file__))
SIZE = 1024

# Bell: one closed outline inside the box TOP..BOTTOM, CX - HALF..CX + HALF.
# R is the radius of the two bottom corners; the skirt between them rises DEPTH between its low points.
CX = 536                # the note heads hang left of their stems, so the figure sits right of centre
TOP, BOTTOM, HALF, R = 207, 515, 246, 64
DEPTH = 22
# Legs: two notes, one under each outer low point of the skirt (where the round corners end).
STEM_W, HEAD_RX, HEAD_RY, HEAD_TILT = 42, 70, 52, -22
LENGTHS = [158, 248]    # left stem, right stem
# Eyes: two soft ovals (superellipses, so the narrow ends stay round), no mouth.
EYE_RX, EYE_RY, EYE_POWER = 14, 32, 2.8
EYE_DX, EYE_Y = 100, 0.61   # half the distance between the eyes; height as a share of the bell, from the top

# Per appearance: background stops (None where the system supplies the background);
# bell fill as (colour, opacity) at the crown and at the skirt; rim, notes, shine and eyes as (colour, opacity).
PALETTES = {
    "light": dict(
        background=("#B9A4F8", "#8FA9F6", "#66B8F4"),
        bell=(("#FFFFFF", 0.40), ("#FFFFFF", 0.15)),
        rim=("#FFFFFF", 0.85), note=("#FFFFFF", 0.70), shine=("#FFFFFF", 0.80), eye=("#4A3DA6", 0.80),
    ),
    "dark": dict(  # the glass is tinted lavender to blue, so the colours survive on the system's dark tile
        background=None,
        bell=(("#C9B6FB", 0.62), ("#7FBDF6", 0.30)),
        rim=("#DDD2FF", 0.90), note=("#BFD3FB", 0.80), shine=("#FFFFFF", 0.75), eye=("#1B1638", 0.85),
    ),
    "tinted": dict(
        background=None,
        bell=(("#FFFFFF", 0.55), ("#FFFFFF", 0.22)),
        rim=("#FFFFFF", 0.90), note=("#FFFFFF", 0.85), shine=("#FFFFFF", 0.85), eye=("#1A1A1A", 0.75),
    ),
}


def fmt(v):
    return f"{v:.1f}".rstrip("0").rstrip(".")


def closed(points):
    return "M " + " L ".join(f"{fmt(x)} {fmt(y)}" for x, y in points) + " Z"


def bell_path():
    """Dome, round corner, waved skirt, round corner: a single outline, so translucency is even.

    The skirt has four low points with soft rises between them. The two outer low points are where
    the round corners end; the two legs hang from them, near the bell's edges.
    """
    base, flat = BOTTOM - R, HALF - R
    height = base - TOP
    dome = []
    for i in range(81):
        a = math.pi - math.pi * i / 80
        dome.append((CX + HALF * math.cos(a), base - height * (math.sin(a) ** 0.82)))
    skirt = []
    for i in range(1, 181):
        t = i / 180
        # low points at t = 0, 1/3, 2/3, 1; sin^2 has smooth turns: a soft wave, never a cusp
        skirt.append((CX + flat - 2 * flat * t, BOTTOM - DEPTH * math.sin(3 * math.pi * t) ** 2))
    return (
        "M " + " L ".join(f"{fmt(x)} {fmt(y)}" for x, y in dome)
        + f" A {R} {R} 0 0 1 {fmt(CX + flat)} {BOTTOM}"
        + " L " + " L ".join(f"{fmt(x)} {fmt(y)}" for x, y in skirt)
        + f" A {R} {R} 0 0 1 {fmt(CX - HALF)} {fmt(base)} Z"
    )


def leg_positions():
    """The two legs: under the skirt's outer low points, left and right."""
    flat = HALF - R
    return [CX - flat, CX + flat]


def note_path(x, length):
    """A note as one path: the stem (a stadium) and the head (a tilted ellipse).

    Both subpaths run clockwise, so the nonzero fill is their union and the overlap of stem
    and head is not painted twice (which would show at this translucency).
    """
    r = STEM_W / 2
    y0, y1 = BOTTOM + r - 3, BOTTOM + length
    stem = [(x + r * math.cos(math.pi + math.pi * i / 12), y0 + r * math.sin(math.pi + math.pi * i / 12)) for i in range(13)]
    stem += [(x + r * math.cos(math.pi * i / 12), y1 + r * math.sin(math.pi * i / 12)) for i in range(13)]
    tilt = math.radians(HEAD_TILT)
    reach = math.hypot(HEAD_RX * math.cos(tilt), HEAD_RY * math.sin(tilt))
    hx, hy = x - reach + r, y1 + 6  # the stem meets the head's right side, as in notation
    head = []
    for i in range(72):
        a = 2 * math.pi * i / 72
        ex, ey = HEAD_RX * math.cos(a), HEAD_RY * math.sin(a)
        head.append((hx + ex * math.cos(tilt) - ey * math.sin(tilt), hy + ex * math.sin(tilt) + ey * math.cos(tilt)))
    return closed(stem) + " " + closed(head)


def shine_path():
    h = BOTTOM - TOP
    return (f"M {fmt(CX - 0.62 * HALF)} {fmt(TOP + 0.52 * h)} "
            f"C {fmt(CX - 0.62 * HALF)} {fmt(TOP + 0.31 * h)} {fmt(CX - 0.36 * HALF)} {fmt(TOP + 0.18 * h)} "
            f"{fmt(CX - 0.04 * HALF)} {fmt(TOP + 0.16 * h)}")


def eye_path(cx):
    """A soft oval: a superellipse, fuller at its narrow ends than an ellipse of the same size."""
    cy = TOP + EYE_Y * (BOTTOM - TOP)
    points = []
    for i in range(96):
        t = 2 * math.pi * i / 96
        c, s = math.cos(t), math.sin(t)
        points.append((cx + EYE_RX * math.copysign(abs(c) ** (2 / EYE_POWER), c),
                       cy + EYE_RY * math.copysign(abs(s) ** (2 / EYE_POWER), s)))
    return closed(points)


def icon(appearance):
    p = PALETTES[appearance]
    (c0, o0), (c1, o1) = p["bell"]
    # userSpaceOnUse: the gradient runs from the crown to the skirt whatever the path's bounding box is
    defs = (f'<linearGradient id="bell" gradientUnits="userSpaceOnUse" x1="0" y1="{TOP}" x2="0" y2="{BOTTOM}">'
            f'<stop offset="0" stop-color="{c0}" stop-opacity="{o0}"/>'
            f'<stop offset="1" stop-color="{c1}" stop-opacity="{o1}"/></linearGradient>')
    body = []
    if p["background"]:
        b0, b1, b2 = p["background"]
        defs += (f'<linearGradient id="background" x1="0" y1="0" x2="1" y2="1">'
                 f'<stop offset="0" stop-color="{b0}"/><stop offset="0.5" stop-color="{b1}"/>'
                 f'<stop offset="1" stop-color="{b2}"/></linearGradient>')
        body.append(f'<rect width="{SIZE}" height="{SIZE}" fill="url(#background)"/>')
    body.append("<!-- two legs: music notes -->")
    note_color, note_opacity = p["note"]
    for x, length in zip(leg_positions(), LENGTHS):
        body.append(f'<path d="{note_path(x, length)}" fill="{note_color}" fill-opacity="{note_opacity}" fill-rule="nonzero"/>')
    body.append("<!-- bell -->")
    rim_color, rim_opacity = p["rim"]
    body.append(f'<path d="{bell_path()}" fill="url(#bell)" stroke="{rim_color}" stroke-opacity="{rim_opacity}" '
                f'stroke-width="9" stroke-linejoin="round"/>')
    shine_color, shine_opacity = p["shine"]
    body.append(f'<path d="{shine_path()}" fill="none" stroke="{shine_color}" stroke-opacity="{shine_opacity}" '
                f'stroke-width="26" stroke-linecap="round"/>')
    body.append("<!-- eyes -->")
    eye_color, eye_opacity = p["eye"]
    for cx in (CX - EYE_DX, CX + EYE_DX):
        body.append(f'<path d="{eye_path(cx)}" fill="{eye_color}" fill-opacity="{eye_opacity}"/>')
    return (f'<svg xmlns="http://www.w3.org/2000/svg" width="{SIZE}" height="{SIZE}" viewBox="0 0 {SIZE} {SIZE}">\n'
            f'<!-- FinMusic app icon, {appearance} appearance. Generated by generate.py; edit that, not this file. -->\n'
            f'<defs>{defs}</defs>\n' + "\n".join(body) + "\n</svg>\n")


if __name__ == "__main__":
    for appearance, name in [("light", "AppIcon.svg"), ("dark", "AppIcon-Dark.svg"), ("tinted", "AppIcon-Tinted.svg")]:
        with open(os.path.join(HERE, name), "w") as f:
            f.write(icon(appearance))
        print("wrote", name)
