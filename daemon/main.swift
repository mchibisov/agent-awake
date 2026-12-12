// agent-awake service (runs as root, registered by the app with SMAppService).
// Disables system sleep (including lid-close sleep) only while a local AI coding
// agent is actually working: Codex (ChatGPT app / CLI / IDE), Claude Code (Claude
// app / CLI / IDE), OpenCode (desktop / CLI) or Kilo (desktop / CLI). Everything else sleeps normally.
//
// Signals:
//   Codex   sleep assertion "Electron" held by ChatGPT/Codex (prevent_idle_sleep),
//           or the Codex CLI/IDE assertion "Codex is running an active turn",
//           or a running `codex exec` (it holds no assertion)
//   Claude  sleep assertion "Electron" held by Claude ("Keep computer awake while
//           Claude works") AND a live Claude Code process with an active turn
//           in a local transcript, or a tool shell started by claude,
//           which filters out plain chat and dictation; without the desktop app
//           (CLI, IDE), only a shell started by claude counts
//   OpenCode  holds no work assertion itself; our plugin
//           (integrations/opencode) runs `caffeinate -i` while a session executes
//   Kilo    same, through integrations/kilo; Kilo desktop runs its own `kilo serve`
//   CLI     caffeinate spawned by claude/codex/opencode/kilo or wrapping one
//           (caffeinate -i codex exec)
//
// Files, all in the root-owned $STATE folder:
//   config  settings (key=value), written by this service from the app's XPC call
//   mode    auto | pause | force:<epoch-until>[:<fallback>:<preset>], same
//   status  current state for the app (world-readable)
//   owned   present while SleepDisabled 1 was set by this service
// The service never writes to a user-writable location.
import Darwin
import Foundation
import IOKit.pwr_mgt

let env = ProcessInfo.processInfo.environment
func envInt(_ k: String, _ d: Int) -> Int { Int(env[k] ?? "") ?? d }

let STATE = env["AGENT_AWAKE_STATE"] ?? "/Library/Application Support/agent-awake/state"
let LOG = env["AGENT_AWAKE_LOG"] ?? "/var/log/agent-awake.log"
let THERMAL_BIN = env["AGENT_AWAKE_THERMAL"]  // tests only; the service reads ProcessInfo
let INTERVAL = max(1, envInt("AGENT_AWAKE_INTERVAL", 10))
let DRY = env["DRY_RUN"] == "1"                // print decisions, change nothing
let CYCLES = envInt("AGENT_AWAKE_CYCLES", 0)   // >0 = exit after N cycles (tests)
let HOUR = envInt("AGENT_AWAKE_HOUR", 3600)    // seconds per hour, shortened in tests
let claudeWindow: TimeInterval = 420
let thermalEvery = 30
let displayEvery = 60  // re-blank the display this often while the lid stays closed

// MARK: Settings

/// Recommended values, shown in the app too (Defaults in app/Shared.swift). Keep them equal.
struct Config {
    var battery_floor = 15, thermal_protect = 1, ac_only = 0, grace = 90
    var agent_codex = 1, agent_claude = 1, agent_opencode = 1, agent_kilo = 1, max_hours = 8
    var keep_display = 0, display_on_ac = 0, dim_closed_lid = 1, lowpower_lid = 0

    typealias Field = (key: String, min: Int, max: Int, path: WritableKeyPath<Config, Int>)
    static let fields: [Field] = [
        ("battery_floor", 0, 50, \.battery_floor), ("thermal_protect", 0, 1, \.thermal_protect),
        ("ac_only", 0, 1, \.ac_only), ("grace", 30, 300, \.grace),
        ("agent_codex", 0, 1, \.agent_codex), ("agent_claude", 0, 1, \.agent_claude),
        ("agent_opencode", 0, 1, \.agent_opencode), ("agent_kilo", 0, 1, \.agent_kilo),
        ("max_hours", 0, 48, \.max_hours),
        ("keep_display", 0, 1, \.keep_display), ("display_on_ac", 0, 1, \.display_on_ac),
        ("dim_closed_lid", 0, 1, \.dim_closed_lid), ("lowpower_lid", 0, 1, \.lowpower_lid),
    ]

    /// Decimal only, at most 4 digits, clamped; anything else is the default.
    static func intIn(_ v: String, _ lo: Int, _ hi: Int, _ d: Int) -> Int {
        guard !v.isEmpty, v.count <= 4, v.allSatisfy({ $0.isASCII && $0.isNumber }), let n = Int(v) else { return d }
        return min(hi, max(lo, n))
    }

    static func parse(_ text: String) -> Config {
        var c = Config()
        let d = Config()
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            guard let eq = line.firstIndex(of: "=") else { continue }
            let k = String(line[..<eq])
            let v = String(line[line.index(after: eq)...].filter { !$0.isWhitespace })
            if let f = fields.first(where: { $0.key == k }) { c[keyPath: f.path] = intIn(v, f.min, f.max, d[keyPath: f.path]) }
        }
        return c
    }

    var text: String { Config.fields.map { "\($0.key)=\(self[keyPath: $0.path])" }.joined(separator: "\n") + "\n" }
}

func parseMode(_ raw: String, now: Int) -> String {
    let mode = raw.components(separatedBy: "\n")[0].filter { !$0.isWhitespace }
    return AwakeTimer.effective(mode, now: now)
}

// MARK: Files

let fm = FileManager.default

func log(_ s: String) {
    let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH:mm:ss"; f.locale = Locale(identifier: "en_US_POSIX")
    let line = f.string(from: Date()) + " " + s + "\n"
    if DRY { FileHandle.standardOutput.write(Data(line.utf8)); return }
    if let h = FileHandle(forWritingAtPath: LOG) { h.seekToEndOfFile(); h.write(Data(line.utf8)); h.closeFile() }
    else { fm.createFile(atPath: LOG, contents: Data(line.utf8), attributes: [.posixPermissions: 0o644]) }
}

func exists(_ p: String) -> Bool { var st = stat(); return lstat(p, &st) == 0 }

/// Reads a state file only if it is a regular file (not a symlink) with the state
/// folder's owner, at most 4 KB. Anything else reads as empty.
func stateFile(_ name: String) -> String {
    var st = stat(), dir = stat()
    let p = STATE + "/" + name
    guard lstat(p, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG, lstat(STATE, &dir) == 0, st.st_uid == dir.st_uid,
          let h = FileHandle(forReadingAtPath: p) else { return "" }
    defer { h.closeFile() }
    return String(decoding: h.readData(ofLength: 4096), as: UTF8.self)
}

/// Atomic write into the state folder: a unique temp file, mode 644, then rename.
@discardableResult
func writeState(_ name: String, _ text: String) -> Bool {
    var tmpl = Array((STATE + "/.\(name).XXXXXX").utf8CString)
    let fd = mkstemp(&tmpl)
    guard fd >= 0 else { return false }
    let tmp = String(cString: tmpl)
    let data = Array(text.utf8)
    let ok = data.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) } == data.count && fchmod(fd, 0o644) == 0
    close(fd)
    if ok && rename(tmp, STATE + "/" + name) == 0 { return true }
    unlink(tmp)
    return false
}

func removeState(_ name: String) { unlink(STATE + "/" + name) }
func hasState(_ name: String) -> Bool { exists(STATE + "/" + name) }

/// Home folder of the user at the console, nil at the login window.
func consoleHome() -> String? {
    if let h = env["AGENT_AWAKE_HOME"], !h.isEmpty { return h }
    var st = stat()
    guard stat("/dev/console", &st) == 0, st.st_uid != 0, let pw = getpwuid(st.st_uid) else { return nil }
    return String(cString: pw.pointee.pw_dir)
}

// MARK: Commands

/// Runs a command (looked up in PATH like the shell does) and returns its exit
/// status and stdout. stdin and stderr are /dev/null; no other descriptors leak.
@discardableResult
func sh(_ args: [String]) -> (status: Int32, out: String) {
    guard let name = args.first else { return (127, "") }
    var path = name
    if !name.contains("/") {
        let dirs = (env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin").split(separator: ":")
        guard let hit = dirs.map({ String($0) + "/" + name }).first(where: { (p: String) in access(p, X_OK) == 0 }) else { return (127, "") }
        path = hit
    }
    var fds: [Int32] = [0, 0]
    guard pipe(&fds) == 0 else { return (127, "") }
    var fa: posix_spawn_file_actions_t?
    posix_spawn_file_actions_init(&fa)
    posix_spawn_file_actions_addopen(&fa, 0, "/dev/null", O_RDONLY, 0)
    posix_spawn_file_actions_adddup2(&fa, fds[1], 1)
    posix_spawn_file_actions_addopen(&fa, 2, "/dev/null", O_WRONLY, 0)
    var attr: posix_spawnattr_t?
    posix_spawnattr_init(&attr)
    posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_CLOEXEC_DEFAULT))
    let argv: [UnsafeMutablePointer<CChar>?] = args.map { strdup($0) } + [nil]
    var pid: pid_t = 0
    let rc = posix_spawn(&pid, path, &fa, &attr, argv, environ)
    argv.forEach { free($0) }
    posix_spawn_file_actions_destroy(&fa)
    posix_spawnattr_destroy(&attr)
    close(fds[1])
    guard rc == 0 else { close(fds[0]); return (127, "") }
    var out = Data()
    var buf = [UInt8](repeating: 0, count: 65536)
    while true {
        let n = read(fds[0], &buf, buf.count)
        if n > 0 { out.append(buf, count: n) } else if n < 0 && errno == EINTR { continue } else { break }
    }
    close(fds[0])
    var status: Int32 = 0
    while waitpid(pid, &status, 0) < 0 && errno == EINTR {}
    let code = (status & 0x7f) == 0 ? (status >> 8) & 0xff : 128 + (status & 0x7f)
    return (code, String(decoding: out, as: UTF8.self))
}

func lines(_ s: String) -> [Substring] { s.split(separator: "\n") }
func fields(_ s: Substring) -> [Substring] { s.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" }) }
func matches(_ s: Substring, _ pattern: String) -> Bool { String(s).range(of: pattern, options: .regularExpression) != nil }
func basename(_ s: String) -> String { s.split(separator: "/").last.map(String.init) ?? s }

/// "pid rest-of-line" (ps output with a numeric first column).
func splitFirst(_ l: Substring) -> (String, String)? {
    let t = l.drop(while: { $0 == " " })
    guard let sp = t.firstIndex(of: " ") else { return nil }
    return (String(t[..<sp]), String(t[sp...].drop(while: { $0 == " " })))
}

// MARK: Detection

/// Claude Code processes (desktop app, CLI, IDE): the executable is named "claude".
func isClaude(_ comm: String) -> Bool { comm == "claude" || comm.hasSuffix("/claude") }

/// The desktop app keeps Claude Code in Application Support/Claude/claude-code*/
/// (claude-code, claude-code-fixed, claude-code-vm, ...), depending on its version.
func isDesktopClaude(_ executable: String) -> Bool { matches(Substring(executable), "/Claude/claude-code[^/]*/") }

func claudeProcesses() -> [String: String] {
    var processes: [String: String] = [:]
    for line in lines(sh(["ps", "-axo", "pid=,comm="]).out) {
        if let (pid, executable) = splitFirst(line), isClaude(executable) { processes[pid] = executable }
    }
    return processes
}

/// A shell started by Claude Code is the Bash tool running a command (a build,
/// tests). Desktop shells must match a session that is still in progress.
func claudeTools(_ processes: [String: String]) -> (cli: Bool, sessions: Set<UUID>) {
    guard !processes.isEmpty else { return (false, []) }
    let rows = lines(sh(["ps", "-axo", "pid=,ppid=,args="]).out)
    var parents: Set<String> = []
    for row in rows {
        let f = fields(row)
        if f.count >= 4 && processes[String(f[1])] != nil && matches(f[2], "^(/bin/)?(zsh|bash|sh)$") && f[3] == "-c" {
            parents.insert(String(f[1]))
        }
    }
    let cli = parents.contains { processes[$0].map(isDesktopClaude) == false }
    var sessions: Set<UUID> = []
    for row in rows {
        guard let (pid, command) = splitFirst(row), parents.contains(pid),
              processes[pid].map(isDesktopClaude) == true else { continue }
        let args = fields(Substring(command))
        var ids: [Substring: UUID] = [:]
        for (index, arg) in args.enumerated() {
            let option = arg.split(separator: "=", maxSplits: 1)
            guard let name = option.first, name == "--resume" || name == "--session-id" else { continue }
            let value = option.count == 2 ? option[1] : args.dropFirst(index + 1).first
            if let value, let id = UUID(uuidString: String(value)) { ids[name] = id }
        }
        // A fork resumes one session into a new --session-id; the source transcript is not this turn.
        if let id = ids["--session-id"] ?? ids["--resume"] { sessions.insert(id) }
    }
    return (cli, sessions)
}

private struct ClaudeTurnEvent: Decodable {
    struct Message: Decodable {
        let stop_reason: String?
        /// The text of a string content or of its first text block; nil for anything else.
        let text: String?
        private struct Block: Decodable { let type: String?; let text: String? }
        private enum Keys: String, CodingKey { case stop_reason, content }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Keys.self)
            stop_reason = try? c.decode(String.self, forKey: .stop_reason)
            text = (try? c.decode(String.self, forKey: .content))
                ?? (try? c.decode([Block].self, forKey: .content))?.first(where: { $0.type == "text" })?.text
        }
    }
    let type: String
    let timestamp: String?
    let message: Message?
    let isMeta: Bool?
    let isSidechain: Bool?
    let isCompactSummary: Bool?
    let isVisibleInTranscriptOnly: Bool?
}

private let claudeEventTime: ISO8601DateFormatter = {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions.insert(.withFractionalSeconds)
    return formatter
}()
private let claudeEventTimeWithoutFraction = ISO8601DateFormatter()

private func claudeTranscriptActive(_ url: URL, owner: uid_t, since: Date, now: Date) -> Bool {
    let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
    guard fd >= 0 else { return false }
    let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    defer { try? file.close() }
    var info = stat()
    guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG, info.st_uid == owner else { return false }
    let limit = 128 * 1024
    let offset = max(0, info.st_size - off_t(limit))
    guard (try? file.seek(toOffset: UInt64(offset))) != nil,
          let data = try? file.read(upToCount: limit) else { return false }
    let rows = data.split(separator: 0x0A, omittingEmptySubsequences: false)
    let decoder = JSONDecoder()
    var afterLocalCommand = false
    for row in rows.dropFirst(offset > 0 ? 1 : 0).reversed() {
        guard let event = try? decoder.decode(ClaudeTurnEvent.self, from: Data(row)),
              event.type == "user" || event.type == "assistant",
              event.isMeta != true, event.isSidechain != true,
              event.isCompactSummary != true, event.isVisibleInTranscriptOnly != true,
              let time = event.timestamp,
              let timestamp = claudeEventTime.date(from: time) ?? claudeEventTimeWithoutFraction.date(from: time)
        else { continue }
        if event.type == "user", let text = event.message?.text {
            // Stop or Esc ends the turn with this marker; no reply follows.
            if text.hasPrefix("[Request interrupted by user") { return false }
            // A local command (/compact, /model, ...) writes its echo and output, not a turn.
            if text.hasPrefix("<local-command-stdout>") || text.hasPrefix("<local-command-stderr>") {
                afterLocalCommand = true; continue
            }
            if afterLocalCommand && text.hasPrefix("<command-name>") { afterLocalCommand = false; continue }
        }
        afterLocalCommand = false
        guard timestamp >= since && timestamp <= now else { return false }
        // A final assistant response ends the turn. Tool use or a paused turn can resume.
        guard let reason = event.message?.stop_reason, event.type == "assistant" else { return true }
        return reason == "tool_use" || reason == "pause_turn"
    }
    return false
}

/// File modification times only narrow the scan. A resumed session can update an
/// old file without any new work. Read only the end of each candidate and use
/// event metadata without logging or retaining transcript text.
func claudeHasActiveTurn(_ home: String, allowRecent: Bool, toolSessions: Set<UUID>) -> Bool {
    var homeInfo = stat()
    guard stat(home, &homeInfo) == 0 else { return false }
    let root = URL(fileURLWithPath: home + "/.claude/projects").resolvingSymlinksInPath()
    guard let e = fm.enumerator(at: root, includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
                                options: [], errorHandler: { _, _ in true }) else { return false }
    let now = Date()
    let since = now.addingTimeInterval(-claudeWindow)
    for case let u as URL in e {
        if e.level >= 3 { e.skipDescendants() }
        guard e.level <= 3, u.pathExtension == "jsonl",
              let v = try? u.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey]),
              v.isRegularFile == true, let d = v.contentModificationDate else { continue }
        let hasTool = UUID(uuidString: u.deletingPathExtension().lastPathComponent).map(toolSessions.contains) ?? false
        if (hasTool || (allowRecent && d >= since))
            && claudeTranscriptActive(u, owner: homeInfo.st_uid, since: hasTool ? .distantPast : since, now: now) { return true }
    }
    return false
}

/// `codex exec` (and its alias `codex e`) runs one task and exits, but holds no sleep
/// assertion (Codex 0.170). A running one is work. Only the executable's own first
/// argument counts, so a command line that mentions "codex exec" does not.
func codexExecRunning() -> Bool {
    var comms: [String: String] = [:]
    for l in lines(sh(["ps", "-axo", "pid=,comm="]).out) {
        if let (pid, comm) = splitFirst(l), basename(comm) == "codex" { comms[pid] = comm }
    }
    guard !comms.isEmpty else { return false }
    return lines(sh(["ps", "-axo", "pid=,ppid=,args="]).out).contains { l in
        guard let (pid, rest) = splitFirst(l), let comm = comms[pid], let (_, args) = splitFirst(Substring(rest)) else { return false }
        // args starts with argv[0], which may contain spaces; skip past it.
        let tail = args.hasPrefix(comm) ? String(args.dropFirst(comm.count)) : String(args.drop(while: { $0 != " " }))
        // Global options come before the subcommand (the desktop app passes `-c key=value`).
        var tokens = tail.split(separator: " ")[...]
        while let token = tokens.first, token.hasPrefix("-") {
            if token == "--" { return false }  // what follows is a prompt, not a subcommand
            tokens = tokens.dropFirst(codexValueOptions.contains(String(token)) ? 2 : 1)
        }
        let first = tokens.first.map(String.init) ?? ""
        return first == "exec" || first == "e"
    }
}

/// Codex CLI global options that take a separate value (codex-cli 0.172).
let codexValueOptions: Set<String> = [
    "-c", "--config", "--enable", "--disable", "--remote", "--remote-auth-token-env", "-i", "--image",
    "-m", "--model", "--local-provider", "-p", "--profile", "-s", "--sandbox", "-C", "--cd",
    "--add-dir", "-a", "--ask-for-approval",
]

/// Comma-separated list of agents that are working right now.
func detectAgents(_ c: Config, home: String?) -> String {
    var who: [String] = []
    func add(_ a: String) { if !who.contains(a) { who.append(a) } }
    let a = lines(sh(["pmset", "-g", "assertions"]).out).filter {
        matches($0, "NoIdleSleepAssertion|PreventUserIdleSystemSleep|PreventSystemSleep")
    }

    if c.agent_codex == 1 {
        // ChatGPT app: Electron power blocker; Codex CLI/IDE: its own IOKit assertion.
        if a.contains(where: { matches($0, "pid [0-9]+\\((ChatGPT|Codex)") && $0.contains("\"Electron\"") })
            || a.contains(where: { $0.contains("\"Codex is running an active turn\"") })
            || codexExecRunning() {
            add("Codex")
        }
    }

    if c.agent_claude == 1 {
        let processes = claudeProcesses()
        let tools = claudeTools(processes)
        let desktopAssertion = a.contains { matches($0, "pid [0-9]+\\(Claude\\)") && $0.contains("\"Electron\"") }
        let desktopTurn = !processes.isEmpty && (desktopAssertion || !tools.sessions.isEmpty)
            && (home.map { claudeHasActiveTurn($0, allowRecent: desktopAssertion, toolSessions: tools.sessions) } ?? false)
        if desktopTurn || tools.cli {
            add("Claude")
        }
    }

    // caffeinate started BY an agent (Claude Code CLI, our OpenCode and Kilo plugins) or
    // wrapping one (`caffeinate -i codex exec ...`). Only executable names count.
    for assertion in a {
        let line = String(assertion)
        guard let r = line.range(of: "pid ([0-9]+)\\(caffeinate\\)", options: .regularExpression) else { continue }
        let pid = String(line[r].dropFirst(4).prefix(while: { $0.isNumber }))
        var names: [String] = []
        let ppid = sh(["ps", "-o", "ppid=", "-p", pid]).out.trimmingCharacters(in: .whitespacesAndNewlines)
        if !ppid.isEmpty { names.append(sh(["ps", "-o", "comm=", "-p", ppid]).out) }
        for cpid in lines(sh(["pgrep", "-P", pid]).out) {
            names.append(sh(["ps", "-o", "comm=", "-p", String(cpid).trimmingCharacters(in: .whitespaces)]).out)
        }
        let n = Set(names.flatMap { lines($0) }.map { basename(String($0)).lowercased() })
        if n.contains("claude") { if c.agent_claude == 1 { add("Claude") } }
        else if n.contains("codex") { if c.agent_codex == 1 { add("Codex") } }
        else if n.contains("opencode") || n.contains("opencode-cli") { if c.agent_opencode == 1 { add("OpenCode") } }
        else if n.contains("kilo") { if c.agent_kilo == 1 { add("Kilo") } }
    }
    return who.joined(separator: ",")
}

// MARK: Power

/// ("AC", "100"), ("BAT", "57") or ("BAT", "?") when the level is unreadable.
func batteryInfo() -> (src: String, pct: String) {
    let b = sh(["pmset", "-g", "batt"]).out
    let src = b.contains("'AC Power'") ? "AC" : "BAT"
    if let r = b.range(of: "[0-9]+%", options: .regularExpression) { return (src, String(b[r].dropLast())) }
    return (src, src == "AC" ? "100" : "?")
}

func thermalState() -> String {  // nominal | fair | serious | critical | unknown
    var t = "unknown"
    if let bin = THERMAL_BIN {
        if access(bin, X_OK) == 0 { t = sh([bin]).out.trimmingCharacters(in: .whitespacesAndNewlines) }
    } else {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: t = "nominal"; case .fair: t = "fair"; case .serious: t = "serious"; case .critical: t = "critical"
        @unknown default: t = "unknown"
        }
    }
    return ["nominal", "fair", "serious", "critical"].contains(t) ? t : "unknown"
}

func lidClosed() -> Bool { sh(["ioreg", "-r", "-k", "AppleClamshellState", "-d", "1"]).out.contains("\"AppleClamshellState\" = Yes") }

/// `pmset -g` value of a key ("SleepDisabled", "powermode"), "" if absent.
func pmsetValue(_ key: String, exact: Bool = false) -> String {
    for l in lines(sh(["pmset", "-g"]).out) {
        let f = fields(l)
        guard f.count >= 2 else { continue }
        if exact ? f[0] == key : l.contains(key) { return String(f[1]) }
    }
    return ""
}

func sleepDisabled() -> String { pmsetValue("SleepDisabled") }

/// An external (or AirPlay/Sidecar) display is online: the user is working in
/// clamshell mode, so never force sleep or blank the screen.
func externalDisplay() -> Bool {
    var on = false, inn = false, ext = false
    for l in lines(sh(["system_profiler", "SPDisplaysDataType"]).out) {
        if matches(l, "^        [^ ].*:$") { if on && !inn { ext = true }; on = false; inn = false }
        if l.contains("Online: Yes") { on = true }
        if l.contains("Connection Type: Internal") { inn = true }
    }
    return ext || (on && !inn)
}

@discardableResult
func pm(_ args: String...) -> Bool {  // every pmset change goes through here
    if DRY { log("DRY: pmset " + args.joined(separator: " ")); return true }
    return sh(["pmset"] + args).status == 0
}

/// Low Power Mode key: "powermode" (1 = low) on newer macOS, "lowpowermode" before.
func lpmKey() -> String {
    for l in lines(sh(["pmset", "-g"]).out) {
        let f = fields(l)
        if let k = f.first, k == "powermode" || k == "lowpowermode" { return String(k) }
    }
    return ""
}

func lowpowerOn() {
    guard !hasState("lowpower") else { return }
    let k = lpmKey()
    guard !k.isEmpty else { return }
    let v = pmsetValue(k, exact: true)
    if v == "1" { return }
    guard writeState("lowpower", "\(k) \(v.isEmpty ? "0" : v)\n") else { return }
    if pm("-b", k, "1") { log("low power mode on (lid closed, battery)") } else { removeState("lowpower") }
}

func lowpowerRestore() {
    guard hasState("lowpower") else { return }
    let f = fields(Substring(stateFile("lowpower")))
    let k = f.first.map(String.init) ?? ""
    guard k == "powermode" || k == "lowpowermode" else { removeState("lowpower"); return }
    var v = f.count > 1 ? String(f[1]) : ""
    if v.isEmpty || !v.allSatisfy({ $0.isASCII && $0.isNumber }) { v = "0" }
    if pm("-b", k, v) { removeState("lowpower"); log("low power mode restored (\(k) \(v))") }
}

/// Turns sleep off, verified. False if macOS did not take it. The `owned` marker goes first:
/// if it cannot be written, sleep is not touched, so a SleepDisabled 1 is never left unmarked.
func enableAwake() -> Bool {
    guard DRY || writeState("owned", "") else { return false }
    pm("-a", "disablesleep", "1")
    if DRY { return true }
    let now = sleepDisabled()
    guard now == "1" else { if now == "0" { removeState("owned") }; return false }  // unreadable: keep the marker
    return true
}

/// Restores sleep set by this service, verified; then, with the lid closed and no
/// external display, puts the Mac to sleep (lid-close sleep fires only on closing).
func restoreSleep(_ why: String) -> Bool {
    pm("-a", "disablesleep", "0")
    // Only a read that shows 0 releases the marker; a failed read keeps it for the next try.
    if !DRY && sleepDisabled() != "0" { return false }
    removeState("owned")
    log("OFF: sleep restored (\(why))")
    if lidClosed() && !externalDisplay() {
        log("lid closed: sleeping now")
        pm("sleepnow")
    }
    return true
}

// MARK: Service

final class Daemon {
    var activeSince = 0, lastBusy = 0, lastThermal = 0, lastBlank = 0, cycle = 0
    var seen: [String] = []
    var thermal = "unknown", prevLid = "open", prevState = "", lastDisplay = "unknown"
    private var displayAssertion: IOPMAssertionID = 0
    var cleaned = false
    /// Set by an uninstall: the service waits for launchd to stop it and changes nothing.
    var stopped = false

    init() {
        let s = stateFile("active_since").trimmingCharacters(in: .whitespacesAndNewlines)
        activeSince = s.allSatisfy({ $0.isASCII && $0.isNumber }) ? Int(s) ?? 0 : 0
        seen = stateFile("seen").filter { $0.isASCII && ($0.isLetter || $0 == ",") }.split(separator: ",").map(String.init)
    }

    private func holdDisplay(_ hold: Bool) {
        guard !DRY, CYCLES == 0 else { return }
        if hold && displayAssertion == 0 {
            var id: IOPMAssertionID = 0
            if IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
                                           IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                           "Agent Awake: display on AC" as CFString, &id) == kIOReturnSuccess {
                displayAssertion = id
            }
        } else if !hold && displayAssertion != 0 {
            if IOPMAssertionRelease(displayAssertion) == kIOReturnSuccess { displayAssertion = 0 }
        }
    }

    /// Gives back everything this service changed (on any stop).
    func cleanup() {
        if cleaned { return }
        cleaned = true
        holdDisplay(false)
        lowpowerRestore()
        if hasState("owned") && sleepDisabled() == "1" { _ = restoreSleep("service stopped") }
    }

    func runCycle() {
        if stopped { return }
        let now = Int(Date().timeIntervalSince1970)
        let home = consoleHome()
        let c = Config.parse(stateFile("config"))
        let savedMode = stateFile("mode")
        let mode = parseMode(savedMode, now: now)
        let rawMode = savedMode.trimmingCharacters(in: .whitespacesAndNewlines)
        if rawMode != mode, let timer = AwakeTimer(rawMode), !timer.preset.isEmpty, timer.deadline > 0 {
            writeState("mode", mode + "\n")
        }
        let (src, pct) = batteryInfo()
        let lid = lidClosed() ? "closed" : "open"
        if c.thermal_protect == 1 && now - lastThermal >= thermalEvery { thermal = thermalState(); lastThermal = now }
        let agents = detectAgents(c, home: home)
        for a in agents.split(separator: ",").map(String.init) where !seen.contains(a) {
            seen.append(a); writeState("seen", seen.joined(separator: ",") + "\n")
        }

        // Demand: what the mode and the agents ask for.
        var demand = false, reason = "idle"
        switch mode {
        case "pause": reason = "paused"
        case "auto":
            if !agents.isEmpty { lastBusy = now }
            if now - lastBusy < c.grace { demand = true; reason = agents.isEmpty ? "grace" : "working:" + agents }
        default: demand = true; reason = "manual"  // force:*
        }
        // The max-time clock runs while agents keep asking; only the end of that demand
        // (or another mode) resets it, so restarts and other cut-offs do not.
        let oldSince = activeSince
        if mode == "auto" && demand { if activeSince == 0 { activeSince = now } } else { activeSince = 0 }
        if activeSince != oldSince { writeState("active_since", "\(activeSince)\n") }

        // Safety cut-offs, in priority order. They fail closed.
        var want = demand
        if want {
            if src == "BAT" && c.ac_only == 1 { want = false; reason = "battery:ac_only" }
            else if src == "BAT" && c.battery_floor > 0 && pct == "?" { want = false; reason = "battery:unknown" }
            else if src == "BAT", let p = Int(pct), p < c.battery_floor { want = false; reason = "battery:floor" }
            else if c.thermal_protect == 1 && thermal != "nominal" && thermal != "fair" { want = false; reason = "thermal:" + thermal }
            else if mode == "auto" && c.max_hours > 0 && activeSince > 0 && now - activeSince >= c.max_hours * HOUR {
                want = false; reason = "max_hours"
            }
        }

        // Apply. Only a SleepDisabled set by this service is ever undone.
        let cur = sleepDisabled()
        var owner = hasState("owned") ? "self" : "none"
        // Someone turned our setting back while we still want it: start over. Without work the
        // restore below finishes it (a restore whose check could not read pmset ends there too).
        if cur == "0" && owner == "self" && want { removeState("owned"); owner = "none" }
        if cur == "1" && owner == "none" { owner = "foreign" }
        var state = "off"
        if want {
            if cur == "1" { state = "on" }
            else if cur == "0" && enableAwake() { state = "on"; owner = "self"; log("ON: " + reason) }
            else { state = "error"; reason = "pmset:failed"; if prevState != "error" { log("ERROR: macOS did not disable sleep") } }
        } else if owner == "self" {
            if restoreSleep(reason) { owner = "none"; state = "off" }
            else { state = "error"; reason = "pmset:failed"; if prevState != "error" { log("ERROR: macOS did not restore sleep") } }
        } else if owner == "foreign" {
            state = "foreign"
        }
        if DRY { log("want=\(want ? 1 : 0) state=\(state) reason=\(reason) mode=\(mode) \(src) \(pct)% lid=\(lid) thermal=\(thermal)") }

        // Lid closed while awake: blank the screen (the lock follows the system's
        // "require password" setting) and optionally switch to Low Power Mode.
        let keepDisplayOnAC = c.display_on_ac == 1 && src == "AC"
            && (lid == "open" || (state == "on" && c.keep_display == 1))
            && (c.thermal_protect == 0 || thermal == "nominal" || thermal == "fair")
        holdDisplay(keepDisplayOnAC)
        let dimDisplay = state == "on" && lid == "closed" && c.keep_display == 1 && c.dim_closed_lid == 1
        var display = "unknown"
        if state == "on" && lid == "closed" {
            if prevLid == "open" || now - lastBlank >= displayEvery {
                display = externalDisplay() ? "external" : "internal"
                lastDisplay = display
                if display == "internal" && c.keep_display == 0 { pm("displaysleepnow") }
                lastBlank = now
            } else {
                display = lastDisplay
            }
            if c.lowpower_lid == 1 && src == "BAT" && display != "external" { lowpowerOn() } else { lowpowerRestore() }
        } else {
            lowpowerRestore()
        }
        prevLid = lid; prevState = state

        writeState("status", """
        state=\(state)
        mode=\(mode)
        agents=\(agents)
        reason=\(reason)
        owner=\(owner)
        source=\(src)
        battery=\(pct)
        lid=\(lid)
        thermal=\(thermal)
        display=\(display)
        dim_display=\(dimDisplay ? 1 : 0)
        display_on_ac=\(keepDisplayOnAC ? 1 : 0)
        lowpower=\(hasState("lowpower") ? 1 : 0)
        active_since=\(activeSince)
        max_hours=\(c.max_hours)
        seen=\(seen.joined(separator: ","))
        version=\(VERSION)
        build=\(BUILD)
        updated=\(Int(Date().timeIntervalSince1970))

        """)
    }

    /// Uninstall from the app: restore, then remove the state folder and the log.
    func uninstall() -> String {
        lowpowerRestore()
        if hasState("lowpower") { return "Could not restore the power mode." }
        if hasState("owned") && sleepDisabled() == "1" && !restoreSleep("uninstall") {
            return "Could not restore sleep (SleepDisabled is still 1). Run: sudo pmset -a disablesleep 0"
        }
        stopped = true
        holdDisplay(false)
        cleaned = true
        if let items = try? fm.contentsOfDirectory(atPath: STATE) { items.forEach { unlink(STATE + "/" + $0) } }
        rmdir(STATE)
        rmdir((STATE as NSString).deletingLastPathComponent)  // only if nothing else is left there
        unlink(LOG)
        return ""
    }
}

// MARK: Legacy (0.1.x)

/// 0.1.x ran a bash script from a launchd plist under another label; stop it and
/// remove its root-owned files. Its own trap restores the sleep setting it made.
func removeLegacyService() {
    let plist = "/Library/LaunchDaemons/com.local.agent-awake.plist"
    guard exists(plist) else { return }
    let label = "system/com.local.agent-awake"
    sh(["/bin/launchctl", "bootout", label])
    for _ in 0..<30 where sh(["/bin/launchctl", "print", label]).status == 0 { usleep(500_000) }
    if sh(["/bin/launchctl", "print", label]).status == 0 { log("legacy service did not stop; left in place"); return }
    unlink(plist)
    let dir = "/Library/Application Support/agent-awake/"
    ["agent-awake.sh", "agent-awake-thermal", "uninstall.sh"].forEach { unlink(dir + $0) }
    log("removed the 0.1.x service")
}

// MARK: XPC

/// The code requirement a caller must meet: the designated requirement of the app
/// bundle this service ships in (for an ad-hoc signature, its exact cdhash).
func clientRequirement() -> String? {
    let url = Bundle.main.bundleURL
    guard url.pathExtension == "app" else { return nil }
    var code: SecStaticCode?, req: SecRequirement?, text: CFString?
    guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code = code,
          SecStaticCodeCheckValidity(code, [], nil) == errSecSuccess,
          SecCodeCopyDesignatedRequirement(code, [], &req) == errSecSuccess, let req = req,
          SecRequirementCopyString(req, [], &text) == errSecSuccess, let text = text else { return nil }
    return text as String
}

final class Service: NSObject, AgentAwakeXPC, NSXPCListenerDelegate {
    let d: Daemon, q: DispatchQueue, poke: () -> Void
    init(_ d: Daemon, _ q: DispatchQueue, poke: @escaping () -> Void) { self.d = d; self.q = q; self.poke = poke }

    func listener(_ l: NSXPCListener, shouldAcceptNewConnection c: NSXPCConnection) -> Bool {
        // Read for every connection: the app may have been replaced while the service runs.
        guard let requirement = clientRequirement() else {
            log("ERROR: cannot read the app's signature; connection refused")
            return false
        }
        c.setCodeSigningRequirement(requirement)  // messages from any other code are refused
        c.exportedInterface = NSXPCInterface(with: AgentAwakeXPC.self)
        c.exportedObject = self
        c.resume()
        return true
    }

    func setMode(_ mode: String, reply: @escaping (Bool) -> Void) {
        let m = mode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard m == "auto" || m == "pause" || AwakeTimer(m) != nil else { reply(false); return }
        let ok = q.sync { writeState("mode", m + "\n") }
        reply(ok)
        if ok { poke() }
    }

    func setConfig(_ text: String, reply: @escaping (Bool) -> Void) {
        guard text.utf8.count <= 4096 else { reply(false); return }
        let ok = q.sync { writeState("config", Config.parse(text).text) }
        reply(ok)
        if ok { poke() }
    }

    func uninstall(reply: @escaping (String) -> Void) {
        let r = q.sync { d.uninstall() }
        reply(r)
    }

    func version(reply: @escaping (String) -> Void) { reply(VERSION) }
}

// MARK: Main

umask(022)
signal(SIGPIPE, SIG_IGN)
var dst = stat()
if lstat(STATE, &dst) == 0 && (dst.st_mode & S_IFMT) == S_IFLNK {
    FileHandle.standardError.write(Data("refusing symlinked state dir \(STATE)\n".utf8)); exit(1)
}
do { try fm.createDirectory(atPath: STATE, withIntermediateDirectories: true) } catch { exit(1) }
guard chmod(STATE, 0o755) == 0 else { exit(1) }

let asService = env["XPC_SERVICE_NAME"] == ServiceID.label
if asService && getuid() == 0 { removeLegacyService() }

let q = DispatchQueue(label: "agent-awake")
let daemon = Daemon()
log("start v\(VERSION)")
let timer = DispatchSource.makeTimerSource(queue: q)
timer.setEventHandler {
    daemon.runCycle()
    daemon.cycle += 1
    if CYCLES > 0 && daemon.cycle >= CYCLES { exit(0) }  // tests: keep state as it is
    timer.schedule(deadline: .now() + .seconds(INTERVAL))
}
timer.schedule(deadline: .now())
timer.resume()

// Stopping the service (launchd sends TERM) gives everything back at once.
var signalSources: [DispatchSourceSignal] = []
for sig in [SIGTERM, SIGINT, SIGHUP] {
    signal(sig, SIG_IGN)
    let s = DispatchSource.makeSignalSource(signal: sig, queue: q)
    s.setEventHandler { daemon.cleanup(); exit(0) }
    s.resume()
    signalSources.append(s)
}

var listener: NSXPCListener?
var service: Service?
if asService {
    service = Service(daemon, q) { q.async { timer.schedule(deadline: .now()) } }
    listener = NSXPCListener(machServiceName: ServiceID.label)
    listener?.delegate = service
    listener?.resume()
}
dispatchMain()
