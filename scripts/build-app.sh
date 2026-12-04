#!/bin/bash
# Builds build/AgentAwake.app from source (needs Xcode Command Line Tools).
# Usage: bash scripts/build-app.sh
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VERSION=$(tr -d '[:space:]' < "$ROOT/VERSION")
# Build number: launchd pins the approved service by hash, and only a new bundle
# version lets the user approve a rebuilt one (ad-hoc signing has no Team ID).
BUILD=$(date -u +%y%m%d%H%M)
APP="${AGENT_AWAKE_APP_OUT:-$ROOT/build/AgentAwake.app}"
MIN_MACOS=14.0
TARGET="arm64-apple-macos$MIN_MACOS"
command -v swiftc >/dev/null || { echo "swiftc not found. Install Xcode Command Line Tools: xcode-select --install"; exit 1; }
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Library/LaunchDaemons"
# Update manifest public key: app/UpdateKey.txt; tests pass their own (that build gets the test hooks).
GEN=$(mktemp -d); trap 'rm -rf "$GEN"' EXIT
UPKEY=${AGENT_AWAKE_UPDATE_PUBKEY:-$(tr -d '[:space:]' < "$ROOT/app/UpdateKey.txt")}
[[ "$UPKEY" =~ ^[A-Za-z0-9+/]{43}=$ ]] || { echo "bad update public key"; exit 1; }
printf 'let UPDATE_PUBLIC_KEY = "%s"\n' "$UPKEY" > "$GEN/UpdateKey.swift"
FLAGS=(); [ -n "${AGENT_AWAKE_UPDATE_PUBKEY:-}" ] && FLAGS=(-D TESTING)
swiftc -O -swift-version 5 -target "$TARGET" -parse-as-library ${FLAGS[@]+"${FLAGS[@]}"} -o "$APP/Contents/MacOS/AgentAwake" \
  "$ROOT"/app/*.swift "$ROOT/daemon/XPCProtocol.swift" "$GEN/UpdateKey.swift"
AGENT_AWAKE_BUILD="$BUILD" bash "$ROOT/scripts/build-daemon.sh" "$APP/Contents/MacOS/agent-awake-daemon"
cp "$ROOT/daemon/io.github.mchibisov.agent-awake.daemon.plist" "$APP/Contents/Library/LaunchDaemons/"
cp "$ROOT/scripts/collect-report.sh" "$APP/Contents/Resources/"
cp "$ROOT/LICENSE" "$APP/Contents/Resources/"
cp -R "$ROOT/integrations" "$APP/Contents/Resources/"
[ -d "$ROOT/app/Resources" ] && cp -R "$ROOT/app/Resources/." "$APP/Contents/Resources/"
cat > "$APP/Contents/Info.plist" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>io.github.mchibisov.agent-awake</string>
  <key>CFBundleName</key><string>Agent Awake</string>
  <key>CFBundleDisplayName</key><string>Agent Awake</string>
  <key>CFBundleExecutable</key><string>AgentAwake</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$BUILD</string>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleLocalizations</key><array><string>en</string><string>ru</string></array>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>LSUIElement</key><true/>
  <key>NSLocationUsageDescription</key><string>Agent Awake uses Location Services to identify Wi-Fi networks for iPhone hotspot fallback.</string>
  <key>NSLocationWhenInUseUsageDescription</key><string>Agent Awake uses Location Services to identify Wi-Fi networks for iPhone hotspot fallback.</string>
  <key>LSMinimumSystemVersion</key><string>$MIN_MACOS</string>
  <key>LSArchitecturePriority</key><array><string>arm64</string></array>
</dict></plist>
PL
# Inner code first, then the bundle. Ad-hoc: launchd pins the approved service by its hash.
codesign --force -s - -i io.github.mchibisov.agent-awake.daemon "$APP/Contents/MacOS/agent-awake-daemon"
codesign --force -s - "$APP"
codesign --verify --deep --strict "$APP"
echo "Built $APP (v$VERSION, build $BUILD)"
