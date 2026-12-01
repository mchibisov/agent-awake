#!/bin/bash
# Collects a diagnostics zip for a problem report. Runs as the user, sends
# nothing anywhere. The user name is replaced with <user>; only Agent Awake,
# agent and sleep related lines of the last 6 hours of power logs are kept.
# Usage: bash scripts/collect-report.sh [folder]   (default ~/Downloads; prints the zip path last)
#        bash scripts/collect-report.sh --text     (prints the same report as text, shorter logs)
set -u
TEXT=0; [ "${1:-}" = "--text" ] && { TEXT=1; shift; }
DEST=${1:-$HOME/Downloads}
TS=$(date +%Y%m%d-%H%M%S)
NAME="agent-awake-report-$TS"
WORK=$(mktemp -d) || exit 1
TMP="$WORK/$NAME"; mkdir -p "$TMP"
trap 'rm -rf "$WORK"' EXIT
U=$(id -un); H=$HOME
UD="$H/Library/Application Support/agent-awake"
ST="/Library/Application Support/agent-awake/state"

{
  echo "date: $(date)"
  sw_vers
  echo "arch: $(uname -m)  cpu: $(sysctl -n machdep.cpu.brand_string 2>/dev/null)"
  echo "app: $(defaults read /Applications/AgentAwake.app/Contents/Info CFBundleShortVersionString 2>/dev/null || echo n/a)"
  for c in claude codex opencode kilo; do echo "$c: $(command -v $c >/dev/null && $c --version 2>/dev/null | head -1 || echo n/a)"; done
  echo "opencode plugin: $([ -f "$H/.config/opencode/plugins/agent-awake/index.ts" ] && echo installed || echo missing), heartbeat: $(cat "$UD/opencode-plugin" 2>/dev/null | head -1)"
  echo "kilo plugin: $([ -f "$H/.config/kilo/plugins/agent-awake.js" ] && echo installed || echo missing), heartbeat: $(cat "$UD/kilo-plugin" 2>/dev/null | head -1)"
  echo "codex prevent_idle_sleep: $(grep -E '^\s*prevent_idle_sleep' "$H/.codex/config.toml" 2>/dev/null || echo not set)"
  echo "service: $(launchctl print system/io.github.mchibisov.agent-awake.daemon 2>/dev/null | awk -F" = " '/^\tstate =/ {print $2; exit}' | grep . || echo not loaded)"
  echo "legacy 0.1 service plist: $([ -f /Library/LaunchDaemons/com.local.agent-awake.plist ] && echo present || echo absent)"
  echo "screen lock: $(sysadminctl -screenLock status 2>&1 | sed -n 's/.*\] //p')"
} > "$TMP/system.txt" 2>&1

cp "$UD/config" "$TMP/config.txt" 2>/dev/null
cp "$UD/mode" "$TMP/mode.txt" 2>/dev/null
cp "$ST/config" "$TMP/service-config.txt" 2>/dev/null
cp "$ST/mode" "$TMP/service-mode.txt" 2>/dev/null
cp "$ST/status" "$TMP/status.txt" 2>/dev/null
tail -n 2000 /var/log/agent-awake.log > "$TMP/agent-awake.log" 2>/dev/null
{ pmset -g; pmset -g batt; pmset -g therm; } > "$TMP/pmset.txt" 2>&1
pmset -g assertions | grep -iE 'caffeinate|claude|chatgpt|codex|opencode|kilo|Summary|SleepDisabled|PreventSystemSleep|PreventUserIdleSystemSleep +[0-9]' > "$TMP/assertions-now.txt" 2>&1
SINCE=$(date -v-6H '+%Y-%m-%d %H:%M:%S')
pmset -g log | awk -v s="$SINCE" 'substr($0,1,19) >= s' \
  | grep -E ' (Sleep|Wake|DarkWake) |Clamshell|caffeinate|\((Claude|ChatGPT|Codex|codex|claude|opencode|OpenCode|kilo|Kilo)\)' > "$TMP/pmset-log-6h.txt" 2>/dev/null

# Remove the user name from every file (BSD sed: [[:<:]] [[:>:]] are word boundaries).
for f in "$TMP"/*; do
  sed -i '' -e "s#$H#~#g" -e "s#/Users/$U#/Users/<user>#g" -e "s#[[:<:]]$U[[:>:]]#<user>#g" "$f" 2>/dev/null
done

if [ "$TEXT" = 1 ]; then
  for f in system.txt status.txt config.txt mode.txt service-config.txt service-mode.txt pmset.txt assertions-now.txt agent-awake.log pmset-log-6h.txt; do
    [ -f "$TMP/$f" ] || continue
    echo "===== $f ====="
    case $f in *.log|pmset-log-6h.txt) tail -n 300 "$TMP/$f" ;; *) cat "$TMP/$f" ;; esac
    echo
  done
  exit 0
fi

mkdir -p "$DEST" || { echo "Cannot create $DEST" >&2; exit 1; }
OUT="$DEST/$NAME.zip"
(cd "$WORK" && zip -qr "$OUT" "$NAME") || { echo "Could not write $OUT" >&2; exit 1; }
[ -s "$OUT" ] || exit 1
echo "$OUT"
