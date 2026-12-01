#!/bin/bash
# Builds app/Resources/AppIcon.icns from a full-bleed square PNG (1024+ px, no
# transparency): macOS 26+ masks such an icon itself, but puts an icon with a
# transparent margin inside a gray frame. assets/logo.png (512, rounded shape with a
# transparent margin) is the README logo and is copied to app/Resources/Logo.png.
# Usage: bash scripts/make-icon.sh [path/to/full-bleed.png]
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC=${1:-$ROOT/assets/logo-master.png}
SET=$(mktemp -d)/AppIcon.iconset; mkdir -p "$SET"
for s in 16 32 128 256 512; do
  sips -z $s $s "$SRC" --out "$SET/icon_${s}x${s}.png" >/dev/null
  sips -z $((s*2)) $((s*2)) "$SRC" --out "$SET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$SET" -o "$ROOT/app/Resources/AppIcon.icns"
# The About tab shows this file: macOS 26+ draws legacy .icns icons inside a gray frame.
cp "$ROOT/assets/logo.png" "$ROOT/app/Resources/Logo.png"
echo "app/Resources/AppIcon.icns and app/Resources/Logo.png updated"
