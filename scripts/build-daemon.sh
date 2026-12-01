#!/bin/bash
# Builds the root service binary (needs Xcode Command Line Tools).
# Usage: bash scripts/build-daemon.sh <output path>
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT=${1:?output path}
VERSION=$(tr -d '[:space:]' < "$ROOT/VERSION")
GEN=$(mktemp -d); trap 'rm -rf "$GEN"' EXIT
# Build number: the app's CFBundleVersion (build-app.sh passes it), so the app can tell an old service.
BUILD=${AGENT_AWAKE_BUILD:-0}
[[ "$BUILD" =~ ^[0-9]+$ ]] || { echo "bad build number"; exit 1; }
printf 'let VERSION = "%s"\nlet BUILD = "%s"\n' "$VERSION" "$BUILD" > "$GEN/Version.swift"
mkdir -p "$(dirname "$OUT")"
swiftc -O -swift-version 5 -target arm64-apple-macos14.0 -o "$OUT" \
  "$ROOT/daemon/main.swift" "$ROOT/daemon/XPCProtocol.swift" "$GEN/Version.swift"
