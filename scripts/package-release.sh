#!/bin/bash
# Builds the app and packs it into build/dist/AgentAwake-<version>.zip.
# Usage: bash scripts/package-release.sh
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VERSION=$(tr -d '[:space:]' < "$ROOT/VERSION")
APP="$ROOT/build/AgentAwake.app"
bash "$ROOT/scripts/build-app.sh"
bash "$ROOT/tests/run.sh" >/dev/null || { echo "tests failed"; exit 1; }
# Every binary must run on the macOS version the app promises.
MIN=$(plutil -extract LSMinimumSystemVersion raw "$APP/Contents/Info.plist")
for b in "$APP/Contents/MacOS/AgentAwake" "$APP/Contents/MacOS/agent-awake-daemon"; do
  m=$(vtool -show-build "$b" | awk '/minos/ {print $2; exit}')
  [ "$m" = "$MIN" ] || { echo "$(basename "$b") needs macOS $m, Info.plist says $MIN"; exit 1; }
done
codesign --verify --deep --strict "$APP" || { echo "bundle signature broken"; exit 1; }
mkdir -p "$ROOT/build/dist"
OUT="$ROOT/build/dist/AgentAwake-$VERSION.zip"
rm -f "$OUT"
(cd "$ROOT/build" && ditto -c -k --sequesterRsrc --keepParent AgentAwake.app "$OUT")
(cd "$ROOT/build/dist" && shasum -a 256 "AgentAwake-$VERSION.zip" | tee "AgentAwake-$VERSION.zip.sha256")
# GitHub Release assets: the versioned zip (named in the manifest), the same zip under a fixed
# name for site/install.sh (releases/latest/download/AgentAwake.zip) and the signed manifest.
D="$ROOT/build/dist"
cp "$OUT" "$D/AgentAwake.zip"
(cd "$D" && shasum -a 256 AgentAwake.zip > AgentAwake.zip.sha256)
# Notes: scripts/release-notes.json. Key: ~/.config/agent-awake/update-private.key (never in the repo).
BUILD=$(plutil -extract CFBundleVersion raw "$APP/Contents/Info.plist")
node "$ROOT/scripts/sign-update.js" "${UPDATE_KEY:-$HOME/.config/agent-awake/update-private.key}" "$OUT" \
  "$VERSION" "$BUILD" "$MIN" "https://github.com/mchibisov/agent-awake/releases/download/v$VERSION/AgentAwake-$VERSION.zip" \
  "$ROOT/scripts/release-notes.json" "$D/latest.json"
echo "$OUT"
