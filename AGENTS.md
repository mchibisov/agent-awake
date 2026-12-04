# agent-awake: repo map

Keeps an Apple silicon MacBook awake with the lid closed (via `pmset disablesleep`)
only while a local AI coding agent is working: Codex, Claude Code, OpenCode, Kilo.
Free and open source (MIT), no accounts, no servers of its own.

## Layout
- `daemon/main.swift`: the root service. Detection, safety cut-offs, status file, XPC listener. Calls `pmset`/`ioreg`/`ps`/`pgrep`/`system_profiler` through PATH, so tests swap in fakes.
- `daemon/XPCProtocol.swift`: the app/service interface, compiled into both.
- `daemon/io.github.mchibisov.agent-awake.daemon.plist`: goes to `Contents/Library/LaunchDaemons`; the app registers it with `SMAppService.daemon`, the user allows it in Login Items.
- `app/`: menu bar app `AgentAwake.app` (status item + SwiftUI popover and settings window), built with plain `swiftc`, no Xcode project. Bundle id `io.github.mchibisov.agent-awake`. `Store.swift` reads status and `SMAppService` off main (folder watcher + 60 s timer, 3 s only while a window is open); `DesignKit.swift` holds the shared views (Card, Row, Pill, Banner, Segmented); `Report.swift` is "Report a problem" (`collect-report.sh --text`, preview, prefilled GitHub issue).
- `app/Updater.swift`: self-updater. `latest.json` (GitHub Releases) = `{"manifest": token}`, an Ed25519 token (`t:"update"`) signed with the update key (public `app/UpdateKey.txt`, private `~/.config/agent-awake/update-private.key`, never in the repo); checks sha256, codesign, no downgrade, swaps the bundle with `renamex_np` and relaunches with rollback; after the update the service is re-registered and the user allows it again. Test hooks (`AGENT_AWAKE_UPDATE_*`) exist only in builds with a test key (`-D TESTING`).
- `scripts/signing/`: Ed25519 token tools (`token.js`, `keygen.js`, `sign.js`) used by `scripts/sign-update.js` and `tests/update-test.sh`.
- `app/Resources/{en,ru}.lproj/Localizable.strings`: UI strings. Every new string goes into both.
- `app/HotspotSettings.swift` and `app/HotspotSession.swift`: opt-in iPhone fallback in the login session. CoreWLAN requires Location Services, the password stays in Keychain, and the daemon provides lid protection status.
- `scripts/`: `build-app.sh`, `build-daemon.sh`, `install.sh` (from source), `uninstall.sh` (emergency, root), `collect-report.sh`, `package-release.sh` (zip, sha256 and signed `latest.json` in `build/dist/` for a GitHub Release).
- `integrations/opencode/agent-awake/`: OpenCode plugin. OpenCode has no work assertion; the plugin runs `caffeinate -i` while a session executes (2.x `session.execution.*` events; 1.x is not supported) and writes a heartbeat to `~/Library/Application Support/agent-awake/opencode-plugin`.
- `integrations/kilo/agent-awake.js`: Kilo plugin (CLI and Kilo desktop, which runs its own `kilo serve`). Kilo 7.x loads only single-file plugins in the OpenCode 1.x format (`~/.config/kilo/plugins/*.js`, `event` hook, `session.status` busy/idle), so it is a separate file, not the OpenCode plugin. Heartbeat `kilo-plugin`.
- `tests/run.sh`: daemon checks with command fakes, hotspot policy checks, and signed updater tests (needs Node).
- `tests/live-lid-test.sh` and `tests/live-hotspot-test.sh`: hardware diagnostics (`start`, then `report`); hotspot scenarios are `wifi-loss` and `upstream-loss`.
- `docs/`: `DESIGN.md` (visual rules), `PRODUCT.md` (what it is and for whom), `research*.md` (research and comparison, EN and RU).
- `assets/`: `logo-master.png` (1024, full-bleed square, no transparency, or macOS 26 frames it) -> `bash scripts/make-icon.sh` builds `app/Resources/AppIcon.icns`; `logo.png` (512, rounded, transparent margin) is the README logo, copied to `app/Resources/Logo.png`. README screenshots: `build/AgentAwake.app/Contents/MacOS/AgentAwake --screenshots docs/screenshots/<lang> --lang en|ru` renders the popover and every settings tab offscreen, light and dark.
- `site/`: static landing, no build step, hosted on Vercel (`site/vercel.json`). Files: `index.html`, `styles.css`, `main.js`, `install.sh` (curl installer, downloads from GitHub Releases, no sudo). Preview: `cd site && python3 -m http.server 4321`; `?scene=open|closed|done|asleep` freezes the hero for screenshots.

## Commands
- Test the daemon, hotspot policy, and updater: `bash tests/run.sh`
- Build the app: `bash scripts/build-app.sh` (output in `build/`)
- Install locally: `bash scripts/install.sh` (asks for sudo only to remove an old AgentNoSleep service)
- Release: bump `VERSION`, edit `scripts/release-notes.json`, run `bash scripts/package-release.sh`, and attach the matching ZIPs, checksums, and signed manifest to the GitHub Release. `.github/workflows/homebrew.yml` syncs the stable release to the Homebrew tap.

## Contracts and traps
- Settings UI: no `Form` (it re-flows rows on macOS) and no `@State`/`@Observable` (their macro plugins ship only with Xcode); use `UIState` and the `Card`/`Row` views. Screenshots use `cacheDisplay`, and AppKit switches render gray there, hence `PillToggle` and `Segmented`.
- Popover: `.applicationDefined` with our own outside-click and Esc monitors, a fresh `NSHostingController` per open. Run every `NSAlert` through `raise(_:)` (else it can open behind a window). `Settings.save()` is debounced; call `flush()` before reading the file.
- macOS 26+ shows the ad-hoc `.icns` inside a gray frame (no `actool` without Xcode), so in-app views use `Logo.png`.
- App -> service: XPC (`setMode`, `setConfig`, `uninstall`), callers checked against the designated requirement of the bundle the service ships in. The service validates and stores `config`/`mode` in root-owned `/Library/Application Support/agent-awake/state/`, and writes `state/status` (key=value) for the app. The app keeps its own copy in `~/Library/Application Support/agent-awake/` and re-sends it when the service appears. The daemon must never write a user-writable path. Change both sides together.
- Ad-hoc signing: launchd pins the approved service by cdhash. Every build gets a new `CFBundleVersion` (UTC time stamp), so a rebuilt service can be approved again in Login Items (`installService` unregisters and registers). Callers are checked per connection, so a replaced app works with the running service.
- Daemon reason codes (`working:Codex`, `battery:floor`, `thermal:serious`, ...) are localized in the app; add new codes there too.
- Recommended defaults live in two places: `Config` in `daemon/main.swift` and `Defaults` in the app. Keep them equal.
- Never leave `SleepDisabled 1` behind, and never reset one we did not set: `state/owned` marks ours; every stop path (trap, install, uninstall) restores only when it exists. Same for Low Power Mode (`state/lowpower` holds the user's value).
- Lid-close sleep fires only at the moment the lid closes, so turning protection off with the lid closed calls `pmset sleepnow`, except when an external display is online.
- The update token format is shared by `scripts/signing/token.js` and `app/Updater.swift` (audience `agent-awake`): change both.
- Bump the root `VERSION` file; app and service read it at build time.
