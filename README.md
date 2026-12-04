<p align="center">
  <img src="assets/logo.png" width="128" height="128" alt="Agent Awake icon">
</p>

<h1 align="center">Agent Awake</h1>

<p align="center">
  Close your MacBook. Your AI agent keeps working.<br>
  The Mac stays awake with the lid closed <b>only while</b> Codex, Claude Code, OpenCode or Kilo actually work.
</p>

<p align="center">
  <img src="https://img.shields.io/badge/macOS-14%2B-111?style=flat-square&logo=apple" alt="macOS 14+">
  <img src="https://img.shields.io/badge/chip-Apple%20silicon-111?style=flat-square" alt="Apple silicon">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-111?style=flat-square" alt="MIT License"></a>
</p>

<p align="center">
  <a href="#install">Install</a> · <a href="#how-it-works">How it works</a> · <a href="#iphone-hotspot">iPhone hotspot</a> · <a href="docs/research.md">Research</a> · <a href="README.ru.md">Русский</a>
</p>

<p align="center">
  <img src="assets/demo.webp" width="440" alt="Demo: the lid closes, the agent keeps working">
  <br><a href="https://agent-awake.vercel.app/?lang=en">Try the interactive demo</a>
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/en/popover-dark.png">
    <img src="docs/screenshots/en/popover-light.png" width="360" alt="Agent Awake">
  </picture>
</p>

## Why

Closing the lid puts a MacBook to sleep, and your agent stops mid-task. `caffeinate`, Amphetamine and the "keep awake" switches in Codex and Claude only block *idle* sleep, so they do not help once the lid is closed. Agent Awake turns sleep off exactly while an agent works and gives it back the moment the work is done.

- **Lid closed**, on power or battery: the screen turns off and the Mac locks, the agent keeps working
- **External display (clamshell)** is respected: Agent Awake never forces sleep while one is connected
- **Only real local work**: an open app, a plain chat or a cloud task do not count
- **Safe**: battery floor, overheat protection, max-time limit, optional Low Power Mode on battery
- Menu bar icon, settings in English and Russian, no telemetry

## Install

**Terminal (recommended).** The installer checks the checksum and signature.

```bash
curl -fsSL https://agent-awake.vercel.app/install.sh | bash
```

**Homebrew**

```bash
brew install --cask mchibisov/tap/agent-awake
```

Open Agent Awake from Applications. To update with Homebrew, run `brew upgrade --cask agent-awake`.

**Or download** `AgentAwake.zip` from [Releases](https://github.com/mchibisov/agent-awake/releases/latest), move the app to Applications and open it. It is not notarized by Apple, so the first time open System Settings → Privacy & Security → **Open Anyway**.

After installation, open Agent Awake and click **Install service…**. In System Settings → General → **Login Items & Extensions**, enable **AgentAwake** under **Background App Activity**. macOS may ask for approval again after an update.

**Or build from source** (needs only `xcode-select --install`):

```bash
git clone https://github.com/mchibisov/agent-awake.git && cd agent-awake && bash scripts/install.sh
```

Then open Settings → **Agents** and press **Set up** next to each agent. Agent Awake does what it can by itself; a switch stays off until its agent is set up.

| Agent | App | Terminal | VS Code, Cursor | Setup |
|---|---|---|---|---|
| Codex | ✓ | ✓ | beta | **Set up** turns on `prevent_idle_sleep` (backup kept) |
| Claude Code | ✓ | ✓ | beta | turn on **Keep computer awake while Claude works** in Claude; confirmed after the first task |
| OpenCode (2.x) | ✓ | ✓ | | **Install plugin**, then restart OpenCode |
| Kilo (7.x) | ✓ | ✓ | | **Install plugin**, then restart Kilo |

Agent Awake detects one-shot `codex exec` and `codex e` runs directly.

## How it works

- ☕ an agent is working: sleep is off, you can close the lid
- 🌙 nothing is working: normal sleep
- ❗ the service needs attention: open Agent Awake for the next step
- ☀️ / ⏸ manual "stay awake" or pause from the menu

The menu bar offers preset durations and an **Until…** timer with a calendar, day-first dates, and 24-hour time. When the timer ends, Agent Awake returns to the previous mode. Settings also let you keep the display on while plugged in and dim the built-in display with the lid closed when lid protection and **Keep the screen on** are active.

A small root service checks every 10 s whether Codex, Claude Code, OpenCode or Kilo is doing local work (from the signals the agents themselves raise, see [research](docs/research.md)) and flips `pmset disablesleep`. With the lid closed it turns the screen off (the Mac locks if macOS asks for the password right away). When the work ends it waits 90 s, restores sleep, and puts the Mac to sleep right away if the lid is closed and no external display is connected. It only ever undoes the sleep setting it changed itself.

<details>
<summary><b>Settings</b></summary>

| Setting | Recommended |
|---|---|
| Battery floor (sleep below this on battery) | 15% |
| Overheat protection | On |
| Only on power adapter | Off |
| Wait after work ends | 90 s |
| Max continuous awake time (any value up to 48 h; manual mode is exempt) | 8 h |
| Keep the screen on with the lid closed (for Computer Use and browser agents) | Off |
| Low Power Mode on battery with the lid closed | Off |

Settings show their recommended values when they differ from your selection. **Restore defaults** resets them all.

<p><picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/en/settings-safety-dark.png">
    <img src="docs/screenshots/en/settings-safety-light.png" width="560" alt="Safety settings">
  </picture></p>
</details>

## iPhone hotspot

Enable **Settings → General → iPhone hotspot → Use iPhone as a fallback** to let Agent Awake try your iPhone’s Personal Hotspot when it is keeping your Mac awake with the lid closed and Wi-Fi disappears or loses internet access. This feature is off by default.

1. On your iPhone, open **Settings → Personal Hotspot** and turn on **Allow Others to Join**. Keep this screen open during setup so the network is discoverable.
2. On your Mac, keep Wi-Fi on and allow Agent Awake to use Location Services when prompted. In **iPhone hotspot**, click **Scan for networks**, choose your iPhone’s Wi-Fi network, and save its hotspot password.
3. Connect your Mac to its usual Wi-Fi. When Agent Awake switches to the hotspot, it checks internet access and tries to return to the previous Wi-Fi after the protection session ends, if that network is available and you have not changed networks in the meantime.

The hotspot must be discoverable when Agent Awake tries to connect. The password stays in your Mac’s Keychain. The fallback uses your iPhone’s mobile data.

<details>
<summary><b>Safety and limitations</b></summary>

- A closed MacBook cools worse. Do not put it in a bag while an agent works.
- `pmset disablesleep` is undocumented. It works on macOS 14 to 27, a future update could change that.
- Settings live in your own `~/Library/Application Support/agent-awake/`; the root service only reads them and keeps its state in a root-only folder.
- Apple silicon only; Intel Macs are untested.
</details>

<details>
<summary><b>Check it, report a problem, uninstall</b></summary>

- **Check**: start a 10-minute task, close the lid, open it later. The menu → **Open log** shows `ON: working:...` and no `OFF` mid-task.
- **Report**: menu → **Save a problem report…** puts a zip in Downloads: settings, the service log and recent sleep events, user name removed. Nothing is sent anywhere.
- **Uninstall**: Settings → About → **Uninstall completely**, or, if the app cannot run, `sudo bash scripts/uninstall.sh` from the source folder.
</details>

## Star and support

Agent Awake is free and open source (MIT), with no accounts and no servers. If it saved you a night, a [star on GitHub](https://github.com/mchibisov/agent-awake) helps people find it. Bugs and ideas: [issues](https://github.com/mchibisov/agent-awake/issues), or **Report a problem** in the app menu.

---

<sub>Contributors: repo map in [AGENTS.md](AGENTS.md), tests with `bash tests/run.sh`. MIT, see [LICENSE](LICENSE).</sub>
