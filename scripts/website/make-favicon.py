#!/usr/bin/env python3
"""Packs the three favicon PNGs written by make-images.swift (16, 32 and 48 px) into one
favicon.ico. An ICO file is a small table followed by the PNG images as they are.

Usage: python3 scripts/website/make-favicon.py <folder with favicon-16.png, -32.png, -48.png> <favicon.ico to write>
Run it through scripts/website/make-images.sh. Standard library only.
"""
import struct
import sys
from pathlib import Path

if len(sys.argv) != 3:
    sys.exit("usage: python3 scripts/website/make-favicon.py <folder with the favicon PNGs> <favicon.ico>")
source, target = Path(sys.argv[1]), Path(sys.argv[2])

images = [(size, (source / f"favicon-{size}.png").read_bytes()) for size in (16, 32, 48)]
header = struct.pack("<HHH", 0, 1, len(images))          # reserved, type 1 = icon, number of images
offset = len(header) + 16 * len(images)
table, data = b"", b""
for size, png in images:
    # width, height, palette size, reserved, colour planes, bits per pixel, byte length, byte offset
    table += struct.pack("<BBBBHHII", size, size, 0, 0, 1, 32, len(png), offset)
    offset += len(png)
    data += png
target.write_bytes(header + table + data)
print(f"wrote {target} ({target.stat().st_size} bytes, {len(images)} images)")
