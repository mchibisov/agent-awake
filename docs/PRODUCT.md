# Product

<!-- impeccable:product-schema 1 -->

## Platform

web

## Stack
Static HTML/CSS/JS in `site/`, no framework and no build step. Hosted on Vercel. The app is downloaded from GitHub Releases.

## Users
Developers and vibe coders on Apple silicon MacBooks who run local AI coding agents (Claude Code, Codex, OpenCode, Kilo) and want to close the lid, put the laptop away, and have the agent finish the task.

## Audience Behaviour
Vibe coders who decide in about three seconds. The page must be short, visual, obvious without reading, and impressive.

## Product Purpose
Agent Awake is a free, open source (MIT) macOS menu bar app with a root service. It keeps the MacBook awake with the lid closed only while a local agent actually works, then gives sleep back. No accounts, no license keys, no servers of its own. Success for the site: a visitor understands this in seconds, installs it with one command, and stars the repository.

## Positioning
- Lid closed and only while real local agent work happens; an open app, a plain chat or a cloud task do not count. No timers: other tools (caffeinate, Raycast Coffee, Insomnia, Amphetamine) work by timer, process or open lid; Agent Awake follows the agent's actual work and sleeps 90 s after it ends.
- No sudoers edits or terminal sudo for the user; a service inside the app, approved in Login Items.
- Honest sleep restore: never leaves SleepDisabled on, restores only what it changed.
- Safety: battery floor, overheat protection, max-time limit, optional Low Power Mode.
- Open code: anyone can read what the root service does.

## Operating Context
Install: curl one-liner (no quarantine, no Gatekeeper) or zip with the "Open Anyway" step; then approve the service in System Settings, General, Login Items. Agents set up in Settings, Agents. macOS 14+, Apple silicon.

## Capabilities and Constraints
- Supported agents: Claude Code (app and CLI), Codex (app and CLI), OpenCode (app and CLI via plugin), Kilo (app and CLI via plugin). VS Code and Cursor are beta.
- External display (clamshell) respected. Battery floor default 15%, max 8 hours.
- Not notarized by Apple (ad-hoc signature). Updates are signed and checked by the app.

## Brand Commitments
- Name: Agent Awake (repository `agent-awake`). Icon: silver closed MacBook lid with an amber glow from the gap (assets/logo.png).
- English and Russian. Voice: short statements ending with a period, plain, no hype.
- Never mention VPN anywhere near the product. No Claude/Anthropic mascot or logos as decoration; agent names as text only.
- Support and bug reports: GitHub issues.

## Evidence on Hand
- App screenshots: assets/screenshots/*.png (settings, dark, en/ru).
- Automated daemon and updater tests; real closed-lid runs with Claude Desktop, Claude Code CLI, Codex, OpenCode.
- No testimonials, download counts or press yet. Do not invent any.

## Product Principles
- Show the mechanism, do not claim it.
- Safety first: the Mac always gets its sleep back.
- Respect the visitor: no dark patterns, no nags, no fake scarcity.
- One quiet link to star or support the project, never a pop-up.
