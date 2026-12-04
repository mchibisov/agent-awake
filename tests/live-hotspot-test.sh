#!/bin/bash
# Collects lid state, protection, HTTPS reachability and private-data-free hotspot events.
# Usage: bash tests/live-hotspot-test.sh start|report wifi-loss|upstream-loss
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
LOG_ROOT="$ROOT/build/hotspot/live"
STATUS='/Library/Application Support/agent-awake/state/status'
APP='/Applications/AgentAwake.app/Contents/Info.plist'

collect() {
    local run=$1 end lid state http
    end=$(( $(date +%s) + 240 ))
    while [[ $(date +%s) -lt $end && ! -e "$run/stop" ]]; do
        lid=$(/usr/sbin/ioreg -r -k AppleClamshellState -d 1 | awk '/"AppleClamshellState" =/ {print $3}')
        state=$(awk -F= '/^(state|owner|lid|updated)=/ {printf "%s ", $0}' "$STATUS" 2>/dev/null || true)
        http=$(/usr/bin/curl -s --max-time 5 -o /dev/null -w '%{http_code}' https://captive.apple.com/hotspot-detect.html || true)
        if [[ ! $http =~ ^[2345][0-9][0-9]$ ]]; then
            http=$(/usr/bin/curl -s --max-time 5 -o /dev/null -w '%{http_code}' https://api.github.com/zen || true)
        fi
        printf '%s hardware_lid=%s %shttps=%s\n' "$(date '+%T')" "${lid:-unknown}" "$state" "$http"
        sleep 4
    done
}

case "${1:-}" in
    collect) collect "$2"; exit ;;
    start|report) ;;
    *) echo 'Usage: bash tests/live-hotspot-test.sh start|report wifi-loss|upstream-loss' >&2; exit 2 ;;
esac
case "${2:-}" in
    wifi-loss|upstream-loss) scenario=$2 ;;
    *) echo 'Choose wifi-loss or upstream-loss.' >&2; exit 2 ;;
esac
if [[ $1 == start ]]; then
    build=$(/usr/libexec/PlistBuddy -c 'Print CFBundleVersion' "$APP")
    status_build=$(awk -F= '$1 == "build" {print $2}' "$STATUS" 2>/dev/null || true)
    updated=$(awk -F= '$1 == "updated" {print $2}' "$STATUS" 2>/dev/null || true)
    if [[ $build != "$status_build" || ! $updated =~ ^[0-9]+$ ]] || (( $(date +%s) - updated > 40 )); then
        echo 'Open Agent Awake → About and make sure the service for this build is running.' >&2
        exit 1
    fi
    mkdir -p "$LOG_ROOT/$scenario"
    run=$(mktemp -d "$LOG_ROOT/$scenario/run.XXXXXX")
    if [[ -f "$LOG_ROOT/$scenario/latest/start" ]]; then touch "$LOG_ROOT/$scenario/latest/stop"; fi
    ln -sfn "$run" "$LOG_ROOT/$scenario/latest"
    date '+%Y-%m-%d %H:%M:%S' > "$run/start"
    printf '%s\n' "$build" > "$run/build"
    nohup /bin/bash "$ROOT/tests/live-hotspot-test.sh" collect "$run" </dev/null > "$run/samples.log" 2>&1 &
    printf 'Recording %s for up to 4 minutes. Build %s.\n' "$scenario" "$build"
else
    run="$LOG_ROOT/$scenario/latest"
    [[ -f "$run/start" ]] || { echo "No recording for $scenario." >&2; exit 1; }
    touch "$run/stop"
    /usr/bin/log show --start "$(cat "$run/start")" --style compact \
        --predicate 'subsystem == "io.github.mchibisov.agent-awake" AND category == "hotspot"' > "$run/hotspot.log"
    printf 'Scenario %s, build %s\n' "$scenario" "$(cat "$run/build")"
    cat "$run/samples.log" "$run/hotspot.log"
fi
