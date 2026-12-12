#!/bin/bash
# One-step install from source: builds the app, installs it to /Applications and
# opens it. The app registers its service; macOS asks you to allow it in Login Items.
# Usage: bash scripts/install.sh
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
[ "$(uname -m)" = arm64 ] || echo "Warning: only Apple silicon Macs are supported; Intel is untested."
bash "$ROOT/scripts/build-app.sh"
# One-time cleanup of the same app under its old name (AgentNoSleep, ru.agentnosleep.*).
# Stopping its service gives back the sleep setting it made; the password is asked only
# when that service or its root-owned folder is still there.
OLD_LABEL=system/ru.agentnosleep.daemon OLD_D="/Library/Application Support/agentnosleep"
if launchctl print "$OLD_LABEL" >/dev/null 2>&1 || [ -d "$OLD_D" ]; then
  echo "Removing the old AgentNoSleep service (macOS asks for your password)."
  sudo launchctl bootout "$OLD_LABEL" 2>/dev/null || true
  for i in $(seq 1 30); do launchctl print "$OLD_LABEL" >/dev/null 2>&1 || break; sleep 0.5; done
  if [ -f "$OLD_D/state/owned" ] && [ "$(pmset -g | awk '/SleepDisabled/{print $2}')" = 1 ]; then sudo pmset -a disablesleep 0; fi
  sudo rm -rf "$OLD_D" /var/log/agentnosleep.log
fi
pkill -x AgentNoSleep 2>/dev/null || true
rm -rf /Applications/AgentNoSleep.app "$HOME/Library/Application Support/AgentNoSleep" \
  "$HOME/.config/opencode/plugins/agentnosleep" "$HOME/.config/kilo/plugins/agentnosleep.js"
defaults delete ru.agentnosleep.app >/dev/null 2>&1 || true
# Replace the app only after the new build exists.
pkill -x AgentAwake 2>/dev/null || true
STAGE=$(mktemp -d /Applications/.agent-awake-install.XXXXXX)
trap 'rm -rf -- "$STAGE"' EXIT
ditto "$ROOT/build/AgentAwake.app" "$STAGE/AgentAwake.app"
rm -rf /Applications/AgentAwake.app
mv "$STAGE/AgentAwake.app" /Applications/AgentAwake.app
# Keep installed OpenCode and Kilo plugins current; new installs go through the app (Agents tab).
P="$HOME/.config/opencode/plugins/agent-awake"
[ -d "$P" ] && cp -R "$ROOT/integrations/opencode/agent-awake/." "$P/"
K="$HOME/.config/kilo/plugins/agent-awake.js"
[ -f "$K" ] && cp "$ROOT/integrations/kilo/agent-awake.js" "$K"
open /Applications/AgentAwake.app
echo "Done. Install or reinstall the service from the Agent Awake menu, then allow it in"
echo "System Settings → General → Login Items. Set up your agents in Settings → Agents."
