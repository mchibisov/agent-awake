#!/bin/bash
# Agent Awake installer: https://github.com/mchibisov/agent-awake
# Downloads the app, checks its SHA-256, puts it in /Applications and opens it.
# Needs no sudo (except once, to remove an old AgentNoSleep service). Run: curl -fsSL https://agent-awake.vercel.app/install.sh | bash
set -euo pipefail

BASE="${AGENT_AWAKE_BASE:-https://github.com/mchibisov/agent-awake/releases/latest/download}"
APP="AgentAwake.app"

say() { printf '\033[1m%s\033[0m\n' "$*"; }
fail() { printf 'Ошибка: %s\n' "$*" >&2; exit 1; }

[ "$(uname -s)" = Darwin ] || fail "Agent Awake работает только на macOS."
[ "$(uname -m)" = arm64 ] || fail "Нужен Mac на Apple silicon (M1 и новее)."
major=$(sw_vers -productVersion | cut -d. -f1)
[ "$major" -ge 14 ] || fail "Нужна macOS 14 или новее, у вас $(sw_vers -productVersion)."

TMP=$(mktemp -d "${TMPDIR:-/tmp}/agent-awake.XXXXXX")
trap 'rm -rf -- "$TMP"' EXIT

say "Скачиваю Agent Awake…"
curl -fsSL "$BASE/AgentAwake.zip" -o "$TMP/AgentAwake.zip"
curl -fsSL "$BASE/AgentAwake.zip.sha256" -o "$TMP/AgentAwake.zip.sha256"

say "Проверяю контрольную сумму…"
expected=$(awk '{print $1}' "$TMP/AgentAwake.zip.sha256")
actual=$(shasum -a 256 "$TMP/AgentAwake.zip" | awk '{print $1}')
[ -n "$expected" ] && [ "$expected" = "$actual" ] || fail "контрольная сумма не совпала. Ничего не установлено."

ditto -x -k "$TMP/AgentAwake.zip" "$TMP/x"
[ -d "$TMP/x/$APP" ] || fail "в архиве нет $APP."
codesign --verify --deep --strict "$TMP/x/$APP" 2>/dev/null || fail "подпись приложения повреждена. Ничего не установлено."

DEST="${AGENT_AWAKE_DEST:-/Applications}"
[ -w "$DEST" ] || fail "нет прав на запись в /Applications. Войдите под администратором или установите .zip вручную."

# One-time cleanup of the same app under its old name (AgentNoSleep, ru.agentnosleep.*).
# Stopping its service gives back the sleep setting it made; the password is asked only
# when that service or its root-owned folder is still there.
OLD_LABEL=system/ru.agentnosleep.daemon OLD_D="/Library/Application Support/agentnosleep"
if launchctl print "$OLD_LABEL" >/dev/null 2>&1 || [ -d "$OLD_D" ]; then
  say "Удаляю старую службу AgentNoSleep (macOS спросит пароль)."
  sudo launchctl bootout "$OLD_LABEL" 2>/dev/null || true
  for i in $(seq 1 30); do launchctl print "$OLD_LABEL" >/dev/null 2>&1 || break; sleep 0.5; done
  if [ -f "$OLD_D/state/owned" ] && [ "$(pmset -g | awk '/SleepDisabled/{print $2}')" = 1 ]; then sudo pmset -a disablesleep 0; fi
  sudo rm -rf "$OLD_D" /var/log/agentnosleep.log
fi
pkill -x AgentNoSleep 2>/dev/null || true
rm -rf /Applications/AgentNoSleep.app "$HOME/Library/Application Support/AgentNoSleep" \
  "$HOME/.config/opencode/plugins/agentnosleep" "$HOME/.config/kilo/plugins/agentnosleep.js"
defaults delete ru.agentnosleep.app >/dev/null 2>&1 || true
if pgrep -xq AgentAwake; then
  osascript -e 'quit app id "io.github.mchibisov.agent-awake"' >/dev/null 2>&1 || pkill -x AgentAwake || true
  sleep 1
fi
# Copy next to the destination first: a failed copy leaves the installed app in place.
STAGE=$(mktemp -d "$DEST/.agent-awake-install.XXXXXX")
NEW="$STAGE/$APP"
trap 'rm -rf -- "$TMP" "$STAGE"' EXIT
ditto "$TMP/x/$APP" "$NEW"
if [ -d "$DEST/$APP" ]; then mv "$DEST/$APP" "$TMP/old.app"; fi
mv "$NEW" "$DEST/$APP" || { [ ! -d "$TMP/old.app" ] || mv "$TMP/old.app" "$DEST/$APP"; fail "не удалось заменить $APP."; }

say "Готово. Открываю Agent Awake."
[ -n "${AGENT_AWAKE_NO_OPEN:-}" ] || open "$DEST/$APP"
echo "Дальше: нажмите «Установить службу» и включите Agent Awake в"
echo "Системные настройки → Основные → Объекты входа."
