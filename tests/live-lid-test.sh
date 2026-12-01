#!/bin/bash
# Live lid-closed test helper.
#   bash tests/live-lid-test.sh start [minutes]   start a background logger (default 15 min)
#   bash tests/live-lid-test.sh report            analyse the latest run
# Every 5 s the logger records the lid state, SleepDisabled, the service reason and
# whether the network answers. If the Mac sleeps, the log has a time gap.
DIR="$HOME/agent-awake-lidtest"
cmd=${1:-report}

if [ "$cmd" = start ]; then
  mins=${2:-15}
  RUN="$DIR/$(date +%Y%m%d-%H%M%S)"; mkdir -p "$RUN"; ln -sfn "$RUN" "$DIR/latest"
  date +%s > "$RUN/start"
  nohup bash -c '
    end=$(( $(date +%s) + '"$mins"' * 60 ))
    while [ $(date +%s) -lt $end ]; do
      lid=$(ioreg -r -k AppleClamshellState -d 1 | grep -q "\"AppleClamshellState\" = Yes" && echo closed || echo open)
      sd=$(pmset -g | awk "/SleepDisabled/ {print \$2}")
      rs=$(sed -n "s/^reason=//p" "/Library/Application Support/agent-awake/state/status" 2>/dev/null)
      http=$(curl -s -m 4 -o /dev/null -w "%{http_code}" https://api.github.com/zen)
      echo "$(date +%s) $(date +%T) lid=$lid sleepdisabled=$sd http=$http reason=$rs"
      sleep 5
    done; date +%s > "'"$RUN"'/end"' > "$RUN/net.log" 2>&1 &
  echo "Logging to $RUN for $mins min. Start the agent task, then close the lid."
  exit 0
fi

RUN="$DIR/latest"
[ -f "$RUN/net.log" ] || { echo "No test run found. Start one with: bash tests/live-lid-test.sh start"; exit 1; }
start=$(cat "$RUN/start"); end=$(cat "$RUN/end" 2>/dev/null || date +%s)
echo "Run: $(readlink "$RUN")  ($(date -r "$start" +%T) to $(date -r "$end" +%T))"
awk '
  { t=$1; if (prev && t-prev > 20) { gaps++; printf "  GAP %ds before %s (the Mac was asleep)\n", t-prev, $2 }
    prev=t; n++
    if ($3=="lid=closed") closed++
    if ($5=="http=000") { fail++; if ($3=="lid=closed") failc++ } }
  END { printf "samples: %d, lid closed: %d (~%d min), network failures: %d (%d with lid closed), gaps: %d\n", n, closed, closed*5/60, fail, failc, gaps }
' "$RUN/net.log"
echo "Reasons seen:"; sed -n 's/.*reason=//p' "$RUN/net.log" | sort | uniq -c | sed 's/^/  /'
S=$(date -r "$start" '+%Y-%m-%d %H:%M:%S'); E=$(date -r "$end" '+%Y-%m-%d %H:%M:%S')
echo "System sleep events in this window:"
pmset -g log | awk -v s="$S" -v e="$E" 'substr($0,1,19) >= s && substr($0,1,19) <= e' \
  | grep -E 'Entering Sleep|Clamshell Sleep|DarkWake from' | cut -c1-140 | sed 's/^/  /' | head -20
echo "agent-awake log in this window:"
awk -v s="$S" -v e="$E" 'substr($0,1,19) >= s && substr($0,1,19) <= e' /var/log/agent-awake.log | sed 's/^/  /' | tail -20
