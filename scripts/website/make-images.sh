#!/usr/bin/env bash
# Rebuilds the website's icon files and its link-preview image from the approved app icon:
#   website/favicon.ico, website/assets/icon-96.png, website/assets/icon-336.jpg, website/assets/preview.jpg
# The source is the 1024 px light icon in the app's asset catalog, which is only read.
# website/assets/icon.png (512 px) and the screenshots are not made here: see Design/AppIcon/README.md
# and docs/WEBSITE.md, § 7.
#
# Usage: scripts/website/make-images.sh            (from anywhere inside the repository)
#        scripts/website/make-images.sh <folder>   (write into <folder> instead, to compare without changing website/)
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/../.."
ICON="FinMusic/Assets.xcassets/AppIcon.appiconset/AppIcon.png"
[ -f "$ICON" ] || { echo "not found: $ICON" >&2; exit 1; }

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

swift scripts/website/make-images.swift "$ICON" "$WORK"

if [ $# -ge 1 ]; then
  SITE="$1"
  ASSETS="$1/assets"
else
  SITE="website"
  ASSETS="website/assets"
fi
mkdir -p "$ASSETS"
python3 -I -B scripts/website/make-favicon.py "$WORK" "$SITE/favicon.ico"
cp "$WORK/icon-96.png" "$WORK/icon-336.jpg" "$WORK/preview.jpg" "$ASSETS/"
echo "copied icon-96.png, icon-336.jpg and preview.jpg into $ASSETS"
