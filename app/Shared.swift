// Shared state between the app and the root service: paths, settings, status, strings.
import Foundation

enum Paths {
    /// The user's own settings folder. The app sends its settings and mode to the service
    /// over XPC; the service keeps a validated copy in its root-owned state folder.
    static let userDir = NSHomeDirectory() + "/Library/Application Support/agent-awake"
    static let config = userDir + "/config"
    static let mode = userDir + "/mode"
    static let opencodeHeartbeat = userDir + "/opencode-plugin"
    static let kiloHeartbeat = userDir + "/kilo-plugin"
    /// Written only by the root service.
    static let serviceDir = "/Library/Application Support/agent-awake"
    static let status = serviceDir + "/state/status"
    static let log = "/var/log/agent-awake.log"
    /// Pre-1.0 login item; replaced by SMAppService.mainApp.
    static let legacyLoginAgent = NSHomeDirectory() + "/Library/LaunchAgents/com.local.agent-awake.menu.plist"
    static let opencodePlugin = NSHomeDirectory() + "/.config/opencode/plugins/agent-awake"
    /// Kilo loads single-file plugins only (OpenCode 1.x format).
    static let kiloPlugin = NSHomeDirectory() + "/.config/kilo/plugins/agent-awake.js"
    static let codexConfig = NSHomeDirectory() + "/.codex/config.toml"
    static let downloads = NSHomeDirectory() + "/Downloads"
    /// Pre-1.0 shared folder (world-writable). Read once for migration, removed on uninstall.
    static let legacyDir = "/Users/Shared/agent-awake"
    static let legacyConfig = legacyDir + "/config"
}

/// Recommended values. Keep equal to `Config` in daemon/main.swift.
enum Defaults {
    static let batteryFloor = 15
    static let thermalProtect = true
    static let acOnly = false
    static let grace = 90
    static let agentCodex = true
    static let agentClaude = true
    static let agentOpenCode = true
    static let agentKilo = true
    static let maxHours = 8
    static let maxHoursLimit = 48
    static let keepDisplay = false
    static let displayOnAC = false
    static let dimClosedLid = true
    static let lowPowerLid = false
    static let notifications = false
    static let language = "system"
    static let launchAtLogin = true
}

/// Reads and writes ~/Library/Application Support/agent-awake/config (key=value).
final class Settings: ObservableObject {
    @Published var batteryFloor = Defaults.batteryFloor
    @Published var thermalProtect = Defaults.thermalProtect
    @Published var acOnly = Defaults.acOnly
    @Published var grace = Defaults.grace
    @Published var agentCodex = Defaults.agentCodex
    @Published var agentClaude = Defaults.agentClaude
    @Published var agentOpenCode = Defaults.agentOpenCode
    @Published var agentKilo = Defaults.agentKilo
    @Published var maxHours = Defaults.maxHours
    @Published var keepDisplay = Defaults.keepDisplay
    @Published var displayOnAC = Defaults.displayOnAC
    @Published var dimClosedLid = Defaults.dimClosedLid
    @Published var lowPowerLid = Defaults.lowPowerLid
    @Published var notifications = Defaults.notifications
    @Published var language = Defaults.language
    /// false after a failed save, shown in the settings window.
    @Published var saved = true

    var onChange: (() -> Void)?

    init() {
        load()
        // First run after 0.1: keep the old settings in the user's own folder.
        let fm = FileManager.default
        if !Screenshots.active && !fm.fileExists(atPath: Paths.config) && fm.fileExists(atPath: Paths.legacyConfig) {
            _ = KV.write(text, to: Paths.config)
        }
    }

    func load() {
        var kv = KV.read(Paths.config)
        if kv.isEmpty && !FileManager.default.fileExists(atPath: Paths.config) {
            kv = KV.read(Paths.legacyConfig)  // migrate settings from the 0.1 shared folder
        }
        func int(_ k: String, _ d: Int) -> Int { Int(kv[k] ?? "") ?? d }
        func bool(_ k: String, _ d: Bool) -> Bool { kv[k].map { $0 == "1" } ?? d }
        batteryFloor = min(50, max(0, int("battery_floor", Defaults.batteryFloor)))
        thermalProtect = bool("thermal_protect", Defaults.thermalProtect)
        acOnly = bool("ac_only", Defaults.acOnly)
        grace = min(300, max(30, int("grace", Defaults.grace)))
        agentCodex = bool("agent_codex", Defaults.agentCodex)
        agentClaude = bool("agent_claude", Defaults.agentClaude)
        agentOpenCode = bool("agent_opencode", Defaults.agentOpenCode)
        agentKilo = bool("agent_kilo", Defaults.agentKilo)
        maxHours = min(Defaults.maxHoursLimit, max(0, int("max_hours", Defaults.maxHours)))
        keepDisplay = bool("keep_display", Defaults.keepDisplay)
        displayOnAC = bool("display_on_ac", Defaults.displayOnAC)
        dimClosedLid = bool("dim_closed_lid", Defaults.dimClosedLid)
        lowPowerLid = bool("lowpower_lid", Defaults.lowPowerLid)
        notifications = bool("notifications", Defaults.notifications)
        language = kv["language"] ?? Defaults.language
    }

    private var pendingSave: DispatchWorkItem?
    private static let io = DispatchQueue(label: "agent-awake.settings", qos: .utility)

    /// Applies the change at once (language, icon) and writes the file and the XPC call
    /// 0.4 s after the last change, off the main thread: a stepper held down or
    /// "Restore defaults" makes one write, not ten.
    func save() {
        L10n.language = language
        onChange?()
        pendingSave?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.persist() }
        pendingSave = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    /// Writes a pending change now (on quit).
    func flush() {
        guard let work = pendingSave, !work.isCancelled else { return }
        work.cancel(); pendingSave = nil
        let text = self.text
        // Same queue as persist(), so an older queued write cannot land after this one.
        Settings.io.sync { _ = KV.write(text, to: Paths.config) }
        ServiceClient.setConfig(text)
    }

    private func persist() {
        pendingSave = nil
        guard !Screenshots.active else { return }
        let text = self.text
        Settings.io.async {
            let ok = KV.write(text, to: Paths.config)
            DispatchQueue.main.async {
                if self.saved != ok { self.saved = ok }
                ServiceClient.setConfig(text)
            }
        }
    }

    var text: String {
        func b(_ v: Bool) -> String { v ? "1" : "0" }
        return """
        # Agent Awake settings. Edited by the Agent Awake app; the service re-reads it every cycle.
        battery_floor=\(batteryFloor)
        thermal_protect=\(b(thermalProtect))
        ac_only=\(b(acOnly))
        grace=\(grace)
        agent_codex=\(b(agentCodex))
        agent_claude=\(b(agentClaude))
        agent_opencode=\(b(agentOpenCode))
        agent_kilo=\(b(agentKilo))
        max_hours=\(maxHours)
        keep_display=\(b(keepDisplay))
        display_on_ac=\(b(displayOnAC))
        dim_closed_lid=\(b(dimClosedLid))
        lowpower_lid=\(b(lowPowerLid))
        notifications=\(b(notifications))
        language=\(language)

        """
    }

    func restoreDefaults() {
        batteryFloor = Defaults.batteryFloor; thermalProtect = Defaults.thermalProtect
        acOnly = Defaults.acOnly; grace = Defaults.grace
        agentCodex = Defaults.agentCodex; agentClaude = Defaults.agentClaude
        agentOpenCode = Defaults.agentOpenCode; agentKilo = Defaults.agentKilo; maxHours = Defaults.maxHours
        displayOnAC = Defaults.displayOnAC; dimClosedLid = Defaults.dimClosedLid
        keepDisplay = Defaults.keepDisplay; lowPowerLid = Defaults.lowPowerLid
        notifications = Defaults.notifications; language = Defaults.language
        save()
    }
}

/// The mode the user picked (auto | pause | force:<epoch>[:<fallback>:<preset>]), from the user's own file.
enum Mode {
    static var current: String {
        let s = (try? String(contentsOfFile: Paths.mode, encoding: .utf8)) ?? ""
        return s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "auto" : s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func effective(_ mode: String) -> String {
        AwakeTimer.effective(mode, now: Int(Date().timeIntervalSince1970))
    }

    @discardableResult
    static func set(_ v: String) -> Bool {
        guard KV.write(v + "\n", to: Paths.mode) else { return false }
        ServiceClient.setMode(v)
        return true
    }
}

/// Menu bar icon: a main glyph for "can the Mac sleep" and an optional small badge.
enum MenuBarIcon: String, CaseIterable {
    case working, manual, timer, sleep, external, paused, waiting, warning, missing

    var symbol: String {
        switch self {
        case .working: return "cup.and.saucer.fill"
        case .manual, .timer: return "sun.max.fill"
        case .external: return "sun.max"
        case .sleep: return "moon.zzz.fill"
        case .paused: return "pause.circle"
        case .waiting, .warning, .missing: return "moon.zzz"
        }
    }

    var badge: String? {
        switch self {
        case .manual: return "infinity"
        case .timer: return "timer"
        case .waiting: return "hourglass"
        case .warning: return "exclamationmark"
        default: return nil
        }
    }
}

/// Snapshot of the status file written by the root service. Two snapshots are equal
/// when they differ only in the write time, so a rewrite of the same state redraws nothing.
struct Status: Equatable {
    var kv: [String: String]
    static func == (a: Status, b: Status) -> Bool {
        var x = a.kv, y = b.kv
        x["updated"] = nil; y["updated"] = nil
        return x == y
    }
    static func read() -> Status { Status(kv: KV.read(Paths.status)) }

    var updated: Double { Double(kv["updated"] ?? "") ?? 0 }
    var isStale: Bool { Date().timeIntervalSince1970 - updated > 40 }
    var state: String { kv["state"] ?? "off" }
    var isOn: Bool { state == "on" }
    var isForeign: Bool { state == "foreign" || kv["owner"] == "foreign" }
    var isError: Bool { state == "error" }
    var mode: String { kv["mode"] ?? "auto" }
    var reason: String { kv["reason"] ?? "" }
    var onBattery: Bool { kv["source"] == "BAT" }
    var battery: String { kv["battery"] ?? "?" }
    var lidClosed: Bool { kv["lid"] == "closed" }
    var thermal: String { kv["thermal"] ?? "unknown" }
    var externalDisplay: Bool { kv["display"] == "external" }
    var lowPower: Bool { kv["lowpower"] == "1" }
    var version: String { kv["version"] ?? "?" }
    var build: String { kv["build"] ?? "?" }
    var seen: [String] { (kv["seen"] ?? "").split(separator: ",").map(String.init) }

    /// Human-readable reason, localized.
    var reasonText: String {
        let r = reason
        if r.hasPrefix("working:") {
            return L10n.f("reason.working", String(r.dropFirst(8)).replacingOccurrences(of: ",", with: ", "))
        }
        switch r {
        case "grace": return L10n.t("reason.grace")
        case "idle": return L10n.t("reason.idle")
        case "paused": return L10n.t("reason.paused")
        case "manual": return L10n.t("reason.manual")
        case "battery:floor": return L10n.t("reason.battery_floor")
        case "battery:ac_only": return L10n.t("reason.ac_only")
        case "battery:unknown": return L10n.t("reason.battery_unknown")
        case "thermal:unknown": return L10n.t("reason.thermal_unknown")
        case "max_hours": return L10n.t("reason.max_hours")
        case "pmset:failed": return L10n.t("reason.pmset_failed")
        default:
            if r.hasPrefix("thermal:") { return L10n.t("reason.thermal") }
            return r
        }
    }
}

enum KV {
    static func read(_ path: String) -> [String: String] {
        guard let s = try? String(contentsOfFile: path, encoding: .utf8) else { return [:] }
        var d: [String: String] = [:]
        for line in s.split(separator: "\n") where !line.hasPrefix("#") {
            let p = line.split(separator: "=", maxSplits: 1).map { String($0).trimmingCharacters(in: .whitespaces) }
            if p.count == 2 { d[p[0]] = p[1] }
        }
        return d
    }

    /// Atomic write into the user's own folder (a unique temp file, then rename).
    static func write(_ text: String, to path: String) -> Bool {
        let dir = (path as NSString).deletingLastPathComponent
        let fm = FileManager.default
        do {
            try fm.createDirectory(atPath: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755])
            if let t = try? fm.attributesOfItem(atPath: dir)[.type] as? FileAttributeType, t != .typeDirectory { return false }
            try Data(text.utf8).write(to: URL(fileURLWithPath: path), options: .atomic)
            return true
        } catch { return false }
    }
}

/// Localization with an in-app language override (system / ru / en).
enum L10n {
    static var language = Defaults.language { didSet { cache.removeAll() } }
    private static var cache: [String: [String: String]] = [:]

    static var effective: String {
        if language == "ru" || language == "en" { return language }
        let pref = Locale.preferredLanguages.first ?? "en"
        return pref.hasPrefix("ru") ? "ru" : "en"
    }

    private static func table(_ lang: String) -> [String: String] {
        if let t = cache[lang] { return t }
        var t: [String: String] = [:]
        if let path = Bundle.main.path(forResource: "Localizable", ofType: "strings", inDirectory: nil, forLocalization: lang),
           let dict = NSDictionary(contentsOfFile: path) as? [String: String] { t = dict }
        cache[lang] = t
        return t
    }

    static func t(_ key: String) -> String { table(effective)[key] ?? table("en")[key] ?? key }
    static func f(_ key: String, _ args: CVarArg...) -> String { String(format: t(key), arguments: args) }
}

/// Public links. `support` is a placeholder until the donation platform is picked (S3).
enum Links {
    static let repo = URL(string: "https://github.com/mchibisov/agent-awake")!
    static let newIssue = "https://github.com/mchibisov/agent-awake/issues/new"
    static let support = URL(string: "https://github.com/mchibisov/agent-awake#support")!
}
