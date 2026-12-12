#!/bin/bash
# Emergency removal from the terminal, for when the app cannot do it (Settings →
# About → Uninstall is the normal way). Restores only the sleep and power settings
# Agent Awake itself changed; a setting made by you or another app stays.
# Usage: sudo bash scripts/uninstall.sh
[ "$(id -u)" = 0 ] || { echo "Run as root (sudo)"; exit 1; }
D="/Library/Application Support/agent-awake"
# The same app under its old name (AgentNoSleep, ru.agentnosleep.*) is removed too.
OLD_D="/Library/Application Support/agentnosleep"
for LABEL in system/io.github.mchibisov.agent-awake.daemon system/ru.agentnosleep.daemon system/com.local.agent-awake; do
  launchctl bootout "$LABEL" 2>/dev/null
  for i in $(seq 1 30); do launchctl print "$LABEL" >/dev/null 2>&1 || break; sleep 0.5; done
  if launchctl print "$LABEL" >/dev/null 2>&1; then echo "Could not stop $LABEL; nothing was removed."; exit 1; fi
done

# The stopped service gives back what it changed; finish it if it could not.
for STATE in "$D/state" "$OLD_D/state"; do
  if [ -f "$STATE/lowpower" ]; then
    read -r k v < "$STATE/lowpower"
    case "$k" in powermode|lowpowermode) case "$v" in ''|*[!0-9]*) v=0;; esac; pmset -b "$k" "$v" ;; esac
  fi
  if [ -f "$STATE/owned" ] && pmset -g | grep -q 'SleepDisabled[[:space:]]*1'; then
    pmset -a disablesleep 0
    if pmset -g | grep -q 'SleepDisabled[[:space:]]*1'; then
      echo "Could not restore sleep (SleepDisabled is still 1). Nothing was removed; run: sudo pmset -a disablesleep 0"; exit 1
    fi
  fi
done

rm -f /Library/LaunchDaemons/com.local.agent-awake.plist /var/log/agent-awake.log /var/log/agentnosleep.log
rm -rf "$D" "$OLD_D" /Users/Shared/agent-awake
U=${SUDO_USER:-$(stat -f %Su /dev/console)}
if [ -n "$U" ] && [ "$U" != root ]; then
  H=$(dscl . -read "/Users/$U" NFSHomeDirectory 2>/dev/null | sed -n 's/^NFSHomeDirectory: //p')
  if [ -n "$H" ] && [ -d "$H" ]; then
    # As the user, so a symlink in their home cannot point root at someone else's files.
    sudo -u "$U" rm -f "$H/Library/LaunchAgents/com.local.agent-awake.menu.plist"
    sudo -u "$U" rm -rf "$H/Library/Application Support/agent-awake" "$H/.config/opencode/plugins/agent-awake" "$H/.config/kilo/plugins/agent-awake.js"
    sudo -u "$U" rm -rf "$H/Library/Application Support/AgentNoSleep" "$H/.config/opencode/plugins/agentnosleep" "$H/.config/kilo/plugins/agentnosleep.js"
    sudo -u "$U" defaults delete io.github.mchibisov.agent-awake >/dev/null 2>&1
    sudo -u "$U" defaults delete ru.agentnosleep.app >/dev/null 2>&1
  fi
fi
pkill -x AgentAwake 2>/dev/null
pkill -x AgentNoSleep 2>/dev/null
rm -rf /Applications/AgentAwake.app /Applications/AgentNoSleep.app
echo "Agent Awake removed (SleepDisabled $(pmset -g | awk '/SleepDisabled/{print $2}'))."
echo "If System Settings → Login Items still lists Agent Awake, it disappears after a restart."
