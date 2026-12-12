#!/bin/bash
# Builds the service and runs it against fake pmset/ioreg/ps/system_profiler/thermal,
# checking its decisions.
# Usage: bash tests/run.sh
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DAEMON="$ROOT/build/test/agent-awake-daemon"
bash "$ROOT/scripts/build-daemon.sh" "$DAEMON" || { echo "build failed"; exit 1; }
PASS=0; FAIL=0
NOW=$(date +%s)

EL='   pid 101(ChatGPT): [0x1] 00:00:10 NoIdleSleepAssertion named: "Electron"'
CL='   pid 102(Claude): [0x2] 00:00:10 NoIdleSleepAssertion named: "Electron"'
AUDIO='   pid 103(ChatGPT): [0x3] 00:00:10 NoIdleSleepAssertion named: "Playing audio"'
OC_UPD='   pid 104(OpenCode): [0x4] 00:00:00 PreventSystemSleep named: "Preparing update"'
CC=/x/Claude/claude-code/2.1/claude.app/Contents/MacOS/claude

setup() {  # fresh fake world; defaults: AC 100%, lid open, nothing running
  T=$(mktemp -d); export FAKE_DIR="$T/fake"; S="$T/state"
  mkdir -p "$FAKE_DIR" "$S" "$T/home/.claude/projects"
  echo "Now drawing from 'AC Power'
 -InternalBattery-0	100%; charged;" > "$FAKE_DIR/batt"
  : > "$FAKE_DIR/assertions"; : > "$FAKE_DIR/procs"; echo 0 > "$FAKE_DIR/sleepdisabled"
}
batt() { echo "Now drawing from 'Battery Power'
 -InternalBattery-0	$1%; discharging;" > "$FAKE_DIR/batt"; }
assertion() { echo "$1" >> "$FAKE_DIR/assertions"; }
caf() {  # caf <caffeinate pid> <parent pid> <parent comm>: caffeinate started by that process
  assertion "   pid $1(caffeinate): [0x9] 00:00:05 PreventUserIdleSystemSleep named: \"caffeinate command-line tool\""
  echo "$2" > "$FAKE_DIR/ppid_$1"; echo "$3" > "$FAKE_DIR/comm_$2"
}
config() { printf '%s\n' "$@" > "$S/config"; }  # what the service stores from the app's XPC call
mode() { echo "$1" > "$S/mode"; }
owned() { : > "$S/owned"; echo 1 > "$FAKE_DIR/sleepdisabled"; }
run() {  # run N cycles (default 1)
  PATH="$ROOT/tests/fakes:$PATH" AGENT_AWAKE_STATE="$T/state" AGENT_AWAKE_LOG="$T/log" \
  AGENT_AWAKE_THERMAL="$ROOT/tests/fakes/thermal" AGENT_AWAKE_HOME="$T/home" \
  AGENT_AWAKE_CYCLES=${1:-1} AGENT_AWAKE_INTERVAL=${2:-1} AGENT_AWAKE_HOUR=${HOUR:-3600} \
    "$DAEMON" >/dev/null 2>"$T/stderr"
}
st() { sed -n "s/^$1=//p" "$T/state/status"; }
ev() { cat "$FAKE_DIR/events" 2>/dev/null | grep -c "$1"; }
ok() { PASS=$((PASS+1)); echo "ok   $1"; }
bad() { FAIL=$((FAIL+1)); echo "FAIL $1"; }
expect() { if eval "$2"; then ok "$1"; else bad "$1: [$2]"; fi; }  # expect "name" 'shell test'
check() {  # check "name" expected_state expected_reason_prefix [expected_sleepdisabled]
  local s r d; s=$(st state); r=$(st reason); d=$(cat "$FAKE_DIR/sleepdisabled")
  if [ "$s" = "$2" ] && [[ "$r" == "$3"* ]] && [ "$d" = "${4:-$([ "$2" = on ] && echo 1 || echo 0)}" ] && [ ! -s "$T/stderr" ]; then
    ok "$1"
  else
    bad "$1: state=$s reason=$r SleepDisabled=$d (want $2 $3*)"; tail -3 "$T/log" | sed 's/^/     /'; sed 's/^/     stderr: /' "$T/stderr" | head -3
  fi
  rm -rf "$T"
}

# Detection
claude_event() {
  printf '{"type":"%s","timestamp":"%s","message":{"stop_reason":%s}}\n' "$1" "$2" "$3"
}
RECENT_CLAUDE_EVENT=$(date -u '+%Y-%m-%dT%H:%M:%SZ')
CLAUDE_SESSION=01234567-89ab-cdef-0123-456789abcdef
claude_desktop_shell() {
  printf '500 1 0.0 %s %s --resume %s\n501 500 0.0 /bin/zsh /bin/zsh -c make\n' "$CC" "$CC" "$CLAUDE_SESSION" > "$FAKE_DIR/procs"
}
setup; run; check "idle stays off" off idle
setup; assertion "$EL"; run; check "Codex working" on "working:Codex"
setup; assertion "$AUDIO"; run; check "ChatGPT audio is ignored" off idle
setup; assertion "$OC_UPD"; run; check "OpenCode update assertion is ignored" off idle
setup; assertion "$CL"; run; check "Claude chat without Claude Code is ignored" off idle
setup; assertion "$CL"; claude_event user "$RECENT_CLAUDE_EVENT" null > "$T/home/.claude/projects/s.jsonl"; run; check "recent Claude turn without a live Code process is ignored" off idle
setup; assertion "$CL"; echo "500 1 0.0 $CC" > "$FAKE_DIR/procs"; claude_event user "$RECENT_CLAUDE_EVENT" null > "$T/home/.claude/projects/s.jsonl"; run; check "Claude Code active turn" on "working:Claude"
claude_row() {  # claude_row <type> <time> <extra json fields>: one transcript event
  printf '{"type":"%s","timestamp":"%s",%s}\n' "$1" "$2" "$3"
}
setup; assertion "$CL"; claude_desktop_shell; { claude_event assistant "$RECENT_CLAUDE_EVENT" '"tool_use"'; claude_row user "$RECENT_CLAUDE_EVENT" '"message":{"content":[{"type":"text","text":"[Request interrupted by user for tool use]"}]}'; } > "$T/home/.claude/projects/$CLAUDE_SESSION.jsonl"; run; check "interrupted Claude turn with a live shell is ignored" off idle
setup; assertion "$CL"; echo "500 1 0.0 $CC" > "$FAKE_DIR/procs"; { claude_event assistant "$RECENT_CLAUDE_EVENT" '"end_turn"'; claude_row user "$RECENT_CLAUDE_EVENT" '"message":{"content":"[Request interrupted by user]"}'; } > "$T/home/.claude/projects/s.jsonl"; run; check "interrupted Claude turn is ignored" off idle
setup; assertion "$CL"; echo "500 1 0.0 $CC" > "$FAKE_DIR/procs"; { claude_event assistant "$RECENT_CLAUDE_EVENT" '"end_turn"'; claude_row user "$RECENT_CLAUDE_EVENT" '"isCompactSummary":true,"isVisibleInTranscriptOnly":true,"message":{"content":"This session is being continued"}'; claude_row user "$RECENT_CLAUDE_EVENT" '"isMeta":true,"message":{"content":"<local-command-caveat>x</local-command-caveat>"}'; claude_row user "$RECENT_CLAUDE_EVENT" '"message":{"content":"<command-name>/compact</command-name>"}'; claude_row user "$RECENT_CLAUDE_EVENT" '"message":{"content":"<local-command-stdout>Compacted</local-command-stdout>"}'; } > "$T/home/.claude/projects/s.jsonl"; run; check "manual /compact while idle is ignored" off idle
setup; assertion "$CL"; echo "500 1 0.0 $CC" > "$FAKE_DIR/procs"; { claude_event assistant "$RECENT_CLAUDE_EVENT" '"end_turn"'; claude_row user "$RECENT_CLAUDE_EVENT" '"message":{"content":"<command-name>/review</command-name>"}'; } > "$T/home/.claude/projects/s.jsonl"; run; check "a slash command that starts a turn is work" on "working:Claude"
setup; assertion "$CL"; echo "500 1 0.0 $CC" > "$FAKE_DIR/procs"; mkdir "$T/real"; claude_event assistant "$RECENT_CLAUDE_EVENT" '"tool_use"' > "$T/real/s.jsonl"; rmdir "$T/home/.claude/projects"; ln -s "$T/real" "$T/home/.claude/projects"; run; check "symlinked transcripts folder is followed during tool use" on "working:Claude"
setup; assertion "$CL"; echo "500 1 5.0 $CC" > "$FAKE_DIR/procs"; run; check "background Claude Code CPU without a turn is ignored" off idle
setup; assertion "$CL"; echo "500 1 5.0 $CC" > "$FAKE_DIR/procs"; { claude_event user "$RECENT_CLAUDE_EVENT" null; claude_event assistant "$RECENT_CLAUDE_EVENT" '"end_turn"'; claude_event system "$RECENT_CLAUDE_EVENT" null; } > "$T/home/.claude/projects/s.jsonl"; run; check "completed Claude turn with later bookkeeping is ignored" off idle
setup; assertion "$CL"; claude_desktop_shell; claude_event assistant '2020-01-01T00:00:00.000Z' '"tool_use"' > "$T/home/.claude/projects/$CLAUDE_SESSION.jsonl"; touch -t 202001010000 "$T/home/.claude/projects/$CLAUDE_SESSION.jsonl"; run; check "Claude Code running a long tool in its active session" on "working:Claude"
setup; assertion "$CL"; claude_desktop_shell; claude_event assistant "$RECENT_CLAUDE_EVENT" '"stop_sequence"' > "$T/home/.claude/projects/$CLAUDE_SESSION.jsonl"; run; check "orphan shell in a completed Claude desktop session is ignored" off idle
CC_FIXED=/x/Claude/claude-code-fixed/a/claude.app/Contents/MacOS/claude
FORK_SESSION=fedcba98-7654-3210-fedc-ba9876543210
setup; assertion "$CL"; printf '500 1 0.0 %s %s --resume=%s --session-id=%s\n501 500 0.0 /bin/zsh /bin/zsh -c make\n' "$CC" "$CC" "$CLAUDE_SESSION" "$FORK_SESSION" > "$FAKE_DIR/procs"; claude_event user '2020-01-01T00:00:00.000Z' null > "$T/home/.claude/projects/$CLAUDE_SESSION.jsonl"; claude_event assistant "$RECENT_CLAUDE_EVENT" '"end_turn"' > "$T/home/.claude/projects/$FORK_SESSION.jsonl"; run; check "forked desktop session ignores the unfinished source transcript" off idle
setup; assertion "$CL"; CC="$CC_FIXED" claude_desktop_shell; claude_event assistant "$RECENT_CLAUDE_EVENT" '"end_turn"' > "$T/home/.claude/projects/$CLAUDE_SESSION.jsonl"; run; check "orphan shell from a claude-code-fixed desktop session is ignored" off idle
setup; assertion "$CL"; CC="$CC_FIXED" claude_desktop_shell; claude_event assistant "$RECENT_CLAUDE_EVENT" '"tool_use"' > "$T/home/.claude/projects/$CLAUDE_SESSION.jsonl"; run; check "claude-code-fixed desktop session running a tool" on "working:Claude"
setup; assertion "$CL"; printf '500 1 0.0 %s\n501 500 0.0 node node /x/mcp-server-filesystem\n502 500 0.0 /usr/bin/caffeinate caffeinate -i -t 300\n' "$CC" > "$FAKE_DIR/procs"; run; check "MCP server and caffeinate children are not work" off idle
setup; assertion "$CL"; printf '500 1 0.0 /Users/x/.local/share/claude/versions/2.1/claude\n501 500 0.0 /bin/bash /bin/bash -c npm test\n' > "$FAKE_DIR/procs"; run; check "Claude Code CLI/IDE running a tool" on "working:Claude"
setup; assertion "$CL"; printf '500 1 0.0 %s\n' "$CC" > "$FAKE_DIR/procs"; run; check "idle Claude Code process is not work" off idle
CLI=/Users/x/.local/bin/claude
setup; printf '500 1 0.0 %s\n501 500 0.0 /bin/zsh /bin/zsh -c sleep 240\n' "$CLI" > "$FAKE_DIR/procs"; run; check "Claude Code CLI tool without the desktop app" on "working:Claude"
setup; printf '500 1 9.0 %s\n' "$CLI" > "$FAKE_DIR/procs"; touch "$T/home/.claude/projects/s.jsonl"; run; check "CLI CPU and transcript without the desktop app are not enough" off idle
setup; printf '500 1 0.0 %s\n501 500 0.0 /bin/zsh /bin/zsh -c sleep 240\n' "$CLI" > "$FAKE_DIR/procs"; config agent_claude=0; run; check "Claude CLI tool with Claude disabled" off idle
setup; assertion "$CL"; printf '600 1 9.0 /bin/zsh /bin/zsh -c echo claude-code/2.1/claude.app/Contents/MacOS/claude\n' > "$FAKE_DIR/procs"; run; check "a command line mentioning claude is not Claude" off idle
setup; assertion "$CL"; echo "500 1 0.0 $CC" > "$FAKE_DIR/procs"; claude_event user '2020-01-01T00:00:00.000Z' null > "$T/home/.claude/projects/s.jsonl"; run; check "old Claude turn in a recently updated file is ignored" off idle
setup; caf 201 300 opencode; run; check "OpenCode plugin caffeinate" on "working:OpenCode"
setup; assertion "$EL"; caf 201 300 opencode; run; check "OpenCode caffeinate after another assertion" on "working:Codex,OpenCode"
setup; caf 201 300 "/Users/x/Library/Application Support/ai.opencode.desktop/cli/opencode-cli"; run; check "OpenCode desktop server caffeinate" on "working:OpenCode"
setup; caf 201 300 opencode; config agent_opencode=0; run; check "OpenCode disabled in settings" off idle
setup; caf 201 300 /Users/x/.kilo/bin/kilo; run; check "Kilo CLI plugin caffeinate" on "working:Kilo"
setup; caf 201 300 /Applications/Kilo.app/Contents/Resources/kilo/darwin-arm64/bin/kilo; run; check "Kilo desktop server caffeinate" on "working:Kilo"
setup; caf 201 300 kilo; config agent_kilo=0; run; check "Kilo disabled in settings" off idle
setup; caf 201 300 kilocode-helper; run; check "a name containing kilo is not Kilo" off idle
setup; caf 201 300 claude; run; check "Claude CLI caffeinate" on "working:Claude"
setup; caf 201 300 /Users/claude/bin/backup; run; check "a path containing claude is not Claude" off idle
setup; caf 201 300 zsh; run; check "caffeinate from a random shell is ignored" off idle
setup; assertion '   pid 401(codex): [0x5] 00:00:07 PreventUserIdleSystemSleep named: "Codex is running an active turn"'; run; check "Codex CLI/IDE assertion" on "working:Codex"
setup; caf 201 300 zsh; echo 202 > "$FAKE_DIR/children_201"; echo codex > "$FAKE_DIR/comm_202"; run; check "caffeinate wrapping codex exec" on "working:Codex"
setup; caf 201 300 zsh; echo 202 > "$FAKE_DIR/children_201"; echo python3 > "$FAKE_DIR/comm_202"; run; check "caffeinate wrapping something else is ignored" off idle
setup; assertion "$EL"; config agent_codex=0; run; check "Codex disabled in settings" off idle
CX=/x/node_modules/@openai/codex-darwin-arm64/bin/codex
setup; printf '700 1 0.0 %s %s exec --sandbox read-only fix it\n' "$CX" "$CX" > "$FAKE_DIR/procs"; run; check "codex exec without an assertion" on "working:Codex"
setup; printf '700 1 0.0 %s %s e fix it\n' "$CX" "$CX" > "$FAKE_DIR/procs"; run; check "codex e (exec alias)" on "working:Codex"
setup; printf '700 1 0.0 %s %s app-server --listen stdio\n' "$CX" "$CX" > "$FAKE_DIR/procs"; run; check "codex app-server is not work" off idle
setup; printf '700 1 0.0 %s %s -c model="o4" --model gpt-5 --oss exec fix it\n' "$CX" "$CX" > "$FAKE_DIR/procs"; run; check "codex exec after global options" on "working:Codex"
setup; printf '700 1 0.0 %s %s -- exec\n' "$CX" "$CX" > "$FAKE_DIR/procs"; run; check "codex -- exec is a prompt, not exec" off idle
setup; printf '700 1 0.0 %s %s -c features.code_mode_host=true app-server --listen stdio\n701 1 0.0 %s %s -c forced_login_method="chatgpt" exec-server --concurrent-requests 32\n' "$CX" "$CX" "$CX" "$CX" > "$FAKE_DIR/procs"; run; check "ChatGPT app-server and exec-server with options are not work" off idle
setup; printf '701 1 0.0 /usr/bin/rg rg codex exec\n702 1 0.0 /bin/zsh /bin/zsh -c echo codex exec\n' > "$FAKE_DIR/procs"; run; check "a command line mentioning codex exec is not Codex" off idle
setup; printf '700 1 0.0 %s %s exec fix it\n' "$CX" "$CX" > "$FAKE_DIR/procs"; config agent_codex=0; run; check "codex exec with Codex disabled" off idle

# The owned marker goes first: if it cannot be written, sleep is not touched
setup; assertion "$EL"; mkdir "$S/owned"; run; check "owned not writable: SleepDisabled stays 0" error "pmset:failed" 0

# Safety cut-offs (fail closed)
setup; assertion "$EL"; batt 10; run; check "battery below floor" off "battery:floor"
setup; assertion "$EL"; batt 16; run; check "battery above floor" on "working:Codex"
setup; assertion "$EL"; config battery_floor=0; batt 1; run; check "disabled battery floor at low charge" on "working:Codex"
setup; assertion "$EL"; config battery_floor=0; echo "Now drawing from 'Battery Power'
 -InternalBattery-0 (no info)" > "$FAKE_DIR/batt"; run; check "disabled battery floor with unreadable charge" on "working:Codex"
setup; assertion "$EL"; echo "Now drawing from 'Battery Power'
 -InternalBattery-0	(no info)" > "$FAKE_DIR/batt"; run; check "unreadable battery level on battery cuts off" off "battery:unknown"
setup; assertion "$EL"; batt 80; config ac_only=1; run; check "ac_only on battery" off "battery:ac_only"
setup; assertion "$EL"; config battery_floor=999; batt 45; run; check "bad floor value clamped to 50" off "battery:floor"
setup; assertion "$EL"; config battery_floor=abc; batt 16; run; check "garbage floor falls back to 15" on "working:Codex"
setup; assertion "$EL"; config battery_floor=99999999999999999999; batt 3; run; check "oversized floor falls back to 15" off "battery:floor"
setup; assertion "$EL"; config battery_floor=020; batt 18; run; check "zero-padded floor reads as decimal 20" off "battery:floor"
setup; assertion "$EL"; echo serious > "$FAKE_DIR/thermal"; run; check "thermal serious cuts off" off "thermal:serious"
setup; assertion "$EL"; echo serious > "$FAKE_DIR/thermal"; config thermal_protect=0; run; check "thermal protection disabled" on "working:Codex"
setup; assertion "$EL"; echo fair > "$FAKE_DIR/thermal"; run; check "thermal fair is fine" on "working:Codex"
setup; assertion "$EL"; echo garbage > "$FAKE_DIR/thermal"; run; check "unknown thermal state cuts off" off "thermal:unknown"

# Modes
setup; assertion "$EL"; mode pause; run; check "pause wins over agents" off paused
setup; mode force:0; run; check "manual force without agents" on manual
setup; mode "force:$((NOW + 3600))"; run; check "manual force with timer" on manual
setup; mode "force:$((NOW - 10))"; run
  expect "expired force reads as auto, mode file untouched" '[ "$(st mode)" = auto ] && [ "$(cat "$S/mode")" = "force:$((NOW - 10))" ]'
  check "expired force is off" off idle
setup; mode force:12abc; run; check "malformed force reads as auto" off idle

setup; mode "force:$((NOW + 3600)):pause:60"; run
  expect "live timer preserves its fallback and preset" '[ "$(st mode)" = "force:$((NOW + 3600)):pause:60" ]'
  check "live timer overrides Off" on manual
setup; assertion "$EL"; mode "force:$((NOW - 10)):pause:15"; run; run
  expect "timer persists the return to Off across restart" '[ "$(st mode)" = pause ] && [ "$(cat "$S/mode")" = pause ]'
  check "expired timer does not reenable Auto" off paused
setup; assertion "$EL"; mode "force:$((NOW - 10)):auto:custom"; run
  check "expired timer returns to Auto" on working:Codex
setup; mode force:0:pause:forever; run
  check "indefinite timer overrides Off" on manual
setup; mode force:0:pause:15; run
  check "malformed indefinite timer is rejected" off idle
setup; mode force:000; run
  check "legacy zero-padded timer does not become indefinite" off idle

# Display automation
setup; config display_on_ac=1; run
  expect "display assertion requested on AC and open lid" '[ "$(st display_on_ac)" = 1 ]'
  batt 99; run
  expect "display assertion released on battery" '[ "$(st display_on_ac)" = 0 ]'; rm -rf "$T"
setup; config display_on_ac=1; echo serious > "$FAKE_DIR/thermal"; run
  expect "display assertion suppressed by thermal protection" '[ "$(st display_on_ac)" = 0 ]'; rm -rf "$T"
setup; mode force:0; echo Yes > "$FAKE_DIR/lid"; config keep_display=1; run
  expect "closed lid requests dimming while display stays on" '[ "$(st dim_display)" = 1 ]'
  echo No > "$FAKE_DIR/lid"; run
  expect "opening lid clears dimming" '[ "$(st dim_display)" = 0 ]'; rm -rf "$T"
setup; mode force:0; echo Yes > "$FAKE_DIR/lid"; config keep_display=1 dim_closed_lid=0; run
  expect "dimming respects its own setting" '[ "$(st dim_display)" = 0 ]'; rm -rf "$T"

# max_hours
setup; assertion "$EL"; config max_hours=1; HOUR=1 run 3 1; check "max_hours cuts a stuck session" off max_hours
setup; assertion "$EL"; config max_hours=08; HOUR=100 run 3 1; check "zero-padded max_hours does not crash" on "working:Codex"
setup; assertion "$EL"; config max_hours=99; run; expect "max_hours clamps to 48" '[ "$(st max_hours)" = 48 ]'; rm -rf "$T"
setup; assertion "$EL"; config max_hours=1; HOUR=1 run 3 1; HOUR=1 run 1 1; check "max_hours cut-off survives a restart" off max_hours
setup; mode force:0; config max_hours=1; HOUR=1 run 3 1; check "manual mode is exempt from max_hours" on manual

# Ownership: only undo our own SleepDisabled
setup; echo 1 > "$FAKE_DIR/sleepdisabled"; echo Yes > "$FAKE_DIR/lid"; run
  expect "foreign SleepDisabled: no sleepnow" '[ "$(ev slept)" = 0 ]'
  check "foreign SleepDisabled is left alone" foreign idle 1
setup; echo 1 > "$FAKE_DIR/sleepdisabled"; assertion "$EL"; run; : > "$FAKE_DIR/assertions"; run 1
  check "foreign SleepDisabled survives our work ending" foreign idle 1
setup; owned; echo Yes > "$FAKE_DIR/lid"; run
  expect "lid closed after work: sleepnow" '[ "$(ev slept)" = 1 ]'
  check "lid closed after work: sleep restored" off idle
setup; owned; echo Yes > "$FAKE_DIR/lid"; touch "$FAKE_DIR/external"; run
  expect "external display: no sleepnow" '[ "$(ev slept)" = 0 ]'
  check "external display: sleep restored" off idle
setup; assertion "$EL"; run; expect "owned marker written when we turn sleep off" '[ -f "$T/state/owned" ]'; rm -rf "$T"

# pmset failures are reported, not hidden
setup; assertion "$EL"; echo disablesleep > "$FAKE_DIR/fail"; run
  expect "failed enable leaves no owned marker" '[ ! -f "$T/state/owned" ]'
  check "failed enable is an error" error "pmset:failed" 0
setup; owned; mode pause; echo Yes > "$FAKE_DIR/lid"; echo disablesleep > "$FAKE_DIR/fail"; run 2 1
  expect "failed restore: no sleepnow" '[ "$(ev slept)" = 0 ]'
  expect "failed restore logged once" '[ "$(grep -c ERROR "$T/log")" = 1 ]'
  check "failed restore is an error" error "pmset:failed" 1
setup; owned; mode pause; echo "disablesleep read" > "$FAKE_DIR/fail"; run
  expect "unreadable sleep state keeps the owned marker" '[ -f "$S/owned" ]'
  echo > "$FAKE_DIR/fail"; run; check "owned marker restores sleep once pmset reads again" off paused 0
setup; assertion "$EL"; echo 1 > "$FAKE_DIR/sleepdisabled"; echo "disablesleep read" > "$FAKE_DIR/fail"; run
  expect "unreadable state does not claim a foreign SleepDisabled" '[ ! -e "$S/owned" ]'
  check "unreadable state is an error" error "pmset:failed" 1
setup; owned; mode pause; echo Yes > "$FAKE_DIR/lid"; echo read > "$FAKE_DIR/fail"; run; echo > "$FAKE_DIR/fail"; run
  expect "restore finished after an unreadable check sleeps the closed Mac" '[ "$(ev slept)" = 1 ]'
  check "restore finished after an unreadable check" off paused 0

# Lid closed while awake: screen and Low Power Mode
setup; assertion "$EL"; echo Yes > "$FAKE_DIR/lid"; run; expect "lid closed: display blanked" '[ "$(ev blanked)" = 1 ]'; check "lid closed: still awake" on "working:Codex"
setup; assertion "$EL"; echo Yes > "$FAKE_DIR/lid"; config keep_display=1; run; expect "keep_display: display stays on" '[ "$(ev blanked)" = 0 ]'; rm -rf "$T"
setup; assertion "$EL"; echo Yes > "$FAKE_DIR/lid"; touch "$FAKE_DIR/external"; run; expect "external display: never blanked" '[ "$(ev blanked)" = 0 ] && [ "$(st display)" = external ]'; rm -rf "$T"
setup; assertion "$EL"; echo Yes > "$FAKE_DIR/lid"; run 3 1; expect "display blanked once per lid close" '[ "$(ev blanked)" = 1 ]'; rm -rf "$T"
setup; assertion "$EL"; batt 60; echo 0 > "$FAKE_DIR/powermode"; echo Yes > "$FAKE_DIR/lid"; config lowpower_lid=1; run
  expect "low power on with lid closed on battery" '[ "$(cat "$FAKE_DIR/powermode")" = 1 ] && [ "$(st lowpower)" = 1 ]'
  echo No > "$FAKE_DIR/lid"; run
  expect "low power restored when the lid opens" '[ "$(cat "$FAKE_DIR/powermode")" = 0 ] && [ ! -f "$T/state/lowpower" ]'; rm -rf "$T"
setup; assertion "$EL"; batt 60; echo 0 > "$FAKE_DIR/powermode"; echo Yes > "$FAKE_DIR/lid"; run; expect "low power off by default" '[ "$(cat "$FAKE_DIR/powermode")" = 0 ]'; rm -rf "$T"
setup; assertion "$EL"; echo 0 > "$FAKE_DIR/powermode"; echo Yes > "$FAKE_DIR/lid"; config lowpower_lid=1; run; expect "low power not used on AC" '[ "$(cat "$FAKE_DIR/powermode")" = 0 ]'; rm -rf "$T"
setup; assertion "$EL"; batt 60; echo 2 > "$FAKE_DIR/powermode"; echo Yes > "$FAKE_DIR/lid"; config lowpower_lid=1; run; : > "$FAKE_DIR/assertions"; mode pause; run
  expect "user's own power mode (high) is restored" '[ "$(cat "$FAKE_DIR/powermode")" = 2 ]'; rm -rf "$T"

# Never write to user-controlled places; never follow symlinks
setup; assertion "$EL"; touch "$T/home/.claude/projects/s.jsonl"; before=$(ls -lAR "$T/home" | md5); run; expect "home folder is never written" '[ "$(ls -lAR "$T/home" | md5)" = "$before" ]'; rm -rf "$T"
setup; assertion "$EL"; echo pause > "$T/elsewhere"; ln -s "$T/elsewhere" "$S/mode"; run; check "symlinked mode file is ignored" on "working:Codex"
setup; assertion "$EL"; echo agent_codex=0 > "$T/elsewhere"; ln -s "$T/elsewhere" "$S/config"; run; check "symlinked config file is ignored" on "working:Codex"
setup; mkdir "$T/target"; rm -rf "$S"; ln -s "$T/target" "$S"; run; expect "symlinked state dir is refused" '[ ! -e "$T/target/status" ]'; rm -rf "$T"
setup; run; expect "status is world-readable, state dir root-style 755" '[ "$(stat -f %Lp "$T/state/status")" = 644 ] && [ "$(stat -f %Lp "$T/state")" = 755 ]'; rm -rf "$T"

# Grace period: agent stops, the Mac stays awake for `grace` seconds.
setup; assertion "$EL"; config grace=30
  ( sleep 1.5; : > "$FAKE_DIR/assertions" ) & run 3 1; check "grace keeps it on after work stops" on grace

# Stopping the service (launchd sends TERM) must restore sleep and power mode at once.
for sig in TERM HUP; do
  setup; assertion "$EL"; batt 60; echo 0 > "$FAKE_DIR/powermode"; echo Yes > "$FAKE_DIR/lid"; config lowpower_lid=1
  PATH="$ROOT/tests/fakes:$PATH" AGENT_AWAKE_STATE="$T/state" AGENT_AWAKE_LOG="$T/log" \
  AGENT_AWAKE_THERMAL="$ROOT/tests/fakes/thermal" AGENT_AWAKE_HOME="$T/home" AGENT_AWAKE_INTERVAL=30 \
    "$DAEMON" >/dev/null 2>&1 & P=$!
  sleep 1.5; t0=$(date +%s); kill -$sig $P; wait $P 2>/dev/null
  expect "$sig restores sleep and power mode immediately" '[ "$(cat "$FAKE_DIR/sleepdisabled")" = 0 ] && [ "$(cat "$FAKE_DIR/powermode")" = 0 ] && [ $(( $(date +%s) - t0 )) -le 2 ]'
  rm -rf "$T"
done

echo; echo "passed: $PASS  failed: $FAIL"
echo; echo "iPhone hotspot:"; bash "$ROOT/tests/hotspot-test.sh" || FAIL=$((FAIL + 1))
echo; echo "updater:"; bash "$ROOT/tests/update-test.sh" || FAIL=$((FAIL + 1))
[ "$FAIL" = 0 ]
