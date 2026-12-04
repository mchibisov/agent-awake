#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swiftc -swift-version 5 "$ROOT/app/HotspotSession.swift" "$ROOT/tests/hotspot-test.swift" -o "$work/hotspot-test"
"$work/hotspot-test"
