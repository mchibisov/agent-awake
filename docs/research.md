# Research: keeping a closed MacBook awake for AI agents

[Русская версия](research.ru.md) · [Back to README](../README.md)

Question: how to keep an Apple silicon MacBook (tested: M4 Pro, macOS 27.2) awake with the lid fully closed and no external display, so that Codex, Claude Code and OpenCode keep working, ideally only while they work. Research done in November 2026.

## Short answer

- Apple supports lid-closed use only in clamshell mode: external display plus power.
- Without a display, closing the lid triggers "Clamshell Sleep". Power assertions (`caffeinate`, keep-awake apps, Codex `prevent_idle_sleep`, Claude "Keep computer awake") only block idle sleep and do not stop it.
- The only free switch that works without a display is the undocumented `sudo pmset -a disablesleep 1` (shown as `SleepDisabled 1` in `pmset -g`; present on macOS 27.2). Every working closed-lid tool uses it under the hood.
- Its danger is that it is global and easy to forget. AgentAwake turns it on only while an agent works and back off afterwards (with `pmset sleepnow` if the lid is still closed, because lid-close sleep fires only at the moment the lid closes).

## Comparison of approaches

Scores out of 10 for this use case (desktop apps Codex and Claude, plus OpenCode).

| Approach | Open source | ★ | Lid closed, no display | Only while agent works | GUI | Overheat guard | Score |
|---|---|---|---|---|---|---|---|
| **Agent Awake** (this repo) | proprietary | new | yes (`disablesleep`) | yes: Codex and Claude by their own assertions, OpenCode by plugin; verified on 7 days of history | menu + settings | yes | **8.5** |
| Adrafinil | MIT | 532 | yes (helper, `disablesleep`) | via agent hooks (CLI focused; desktop apps not documented); Esc behavior not documented | yes | yes | 7.5 |
| Hook scripts (`UserPromptSubmit` / `Stop`) | varies | <10 | yes | yes for CLI, but Esc skips `Stop`, so it can stay on until a timeout | no | rarely | 6 |
| `sudo pmset -a disablesleep 1` by hand | built in | n/a | yes | no, easy to forget | no | no | 6 |
| Amphetamine + Power Protect | no (free) | Enhancer 1.16k | yes, needs an extra script on Apple silicon | only "while app is open" | yes | no | 5 |
| Toggle apps for `disablesleep` (Sleepless, Capsomnia, caffeinate-disablesleep) | MIT | 58 to 452 | yes | no, manual | yes | some | 5.5 |
| `caffeinate -si <cmd>` | built in | n/a | disputed: on power only, via DarkWake, unreliable | yes | no | no | 4 |
| KeepingYouAwake | MIT | 7k | no (its README says lid open only) | no | yes | no | 3 |
| Codex `prevent_idle_sleep`, Claude "Keep computer awake" | built in | n/a | no | yes | built in | no | 2.5 |
| External display or HDMI dummy plug | n/a | n/a | yes (official) | no | n/a | n/a | not free, out of scope |

`pmset sleep 0` and "Prevent automatic sleeping when the display is off" do not affect lid-close sleep.

## `caffeinate` flags

| Flag or combo | Purpose | Lid closed, no display | Limits |
|---|---|---|---|
| none or `-i` | block idle system sleep | no | lid open only |
| `-d` | keep the display on | no | the built-in display turns off with the lid anyway |
| `-m` | block disk idle sleep | no | useless on SSD |
| `-s` | block system sleep | disputed, mostly no | AC only, silently ignored on battery |
| `-u` | declare user activity | no | 5 s default timeout |
| `-t N` | timeout | n/a | ignored when a command is given |
| `-w PID` | hold while PID lives | n/a | ignored when a command is given |
| `caffeinate -i codex` | hold while the command runs | no | lid open only |
| `-dimsu` | everything | like `-s` | does not override lid-close sleep |

## How accurate is the "agent is working" signal

Checked against this Mac's `pmset -g log` history (7 days) and local session files.

- **Codex (ChatGPT app).** 55 of 56 "Electron" assertions from ChatGPT overlapped local Codex activity (`~/.codex/sessions`). The one miss coincided with a system event.
- **Claude app.** 103 of 116 assertions overlapped Claude Code activity (`~/.claude/projects`). The other 13 (often exactly 5 minutes) had no Claude Code activity: plain chat or dictation. Rule "assertion AND a transcript write within 7 minutes or CPU on the Claude Code process" kept about 94% of real work time and cut 99.6% of false time in a replay. The rest of real work is covered by the 90 s grace period and the CPU check.
- **OpenCode.** It holds no assertion while working (only "Preparing update", "Playing audio"). A heuristic on `opencode.db-wal` writes plus CPU gave false positives just from opening the desktop app (14 of 29 idle seconds), so it was dropped. A plugin listening to `session.execution.started/succeeded/failed/interrupted` (OpenCode 2.x) runs `caffeinate -i` exactly while a session executes. Verified live: caffeinate appeared for the 11 s of a run and disappeared on `session.execution.succeeded`.
- **Claude Code in the Claude app loads user hooks** (`--setting-sources=user,project,local`), but hook-based detection was not needed.

Known issue upstream: Claude Code's own sleep inhibitor restarts `caffeinate -i -t 300` every 240 s with a short gap ([anthropics/claude-code#81832](https://github.com/anthropics/claude-code/issues/81832)). Irrelevant with AgentAwake on, because `disablesleep` also blocks idle sleep.

## Thermal guard

`ProcessInfo.processInfo.thermalState` (public API, no root) reports nominal, fair, serious, critical. AgentAwake checks it every 30 s through a tiny helper and restores sleep at serious or critical. macOS itself also sleeps in a thermal emergency regardless of assertions.

## Key sources

- Apple: [Connect an external display to MacBook Pro](https://support.apple.com/guide/macbook-pro/connect-an-external-display-apd8cdd74f57/mac), [dual displays with the lid closed](https://support.apple.com/en-us/117373), [PowerManagement sources (pmset, caffeinate)](https://github.com/apple-oss-distributions/PowerManagement)
- `man caffeinate`, `pmset -g` on macOS 27.2
- Anthropic: [Claude Code Desktop docs](https://code.claude.com/docs/en/desktop) ("Closing the lid counts as sleep"), [claude-code#81832](https://github.com/anthropics/claude-code/issues/81832)
- OpenAI Codex: [`PreventIdleSleep` feature](https://github.com/openai/codex/blob/main/codex-rs/features/src/lib.rs), [issue #21703](https://github.com/openai/codex/issues/21703) (closed lid, hotspot disconnects)
- OpenCode: [plugin docs](https://github.com/anomalyco/opencode/blob/dev/services/site/src/docs/content/build/plugins/server.mdx), [session status schema](https://github.com/anomalyco/opencode/blob/dev/packages/schema/src/session-status-event.ts)
- Tools: [KeepingYouAwake](https://github.com/newmarcel/KeepingYouAwake), [Amphetamine Enhancer](https://github.com/x74353/Amphetamine-Enhancer), [Amphetamine Power Protect](https://github.com/x74353/Amphetamine-Power-Protect), [Adrafinil](https://github.com/kageroumado/adrafinil), [Capsomnia](https://github.com/fuji-mak/Capsomnia), [Sleepless](https://github.com/Aboudjem/Sleepless), [caffeinate-disablesleep](https://github.com/demiaochen/caffeinate-disablesleep)
- Discussion: [Hacker News: lid-close sleep fires once, use sleepnow](https://news.ycombinator.com/item?id=50213717), [Macworld: clamshell mode and disablesleep](https://www.macworld.com/article/673295/how-to-use-macbook-with-lid-closed-stop-closed-mac-sleeping.html)

Many 2026 blog posts on this topic come from vendors of paid keep-awake apps; they were weighed accordingly.
