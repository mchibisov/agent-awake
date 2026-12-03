// Actions that touch the system: service install/uninstall, login item,
// agent setup (Codex, Claude, OpenCode, Kilo), screen lock check, problem report.
import AppKit
import ServiceManagement
import UserNotifications

enum Services {
    static var resources: String { Bundle.main.resourcePath ?? "" }
    static var appVersion: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0" }
    static var appBuild: String { Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "0" }

    // MARK: Root service

    /// The service binary ships inside this bundle (Contents/Library/LaunchDaemons) and is
    /// registered with launchd through SMAppService; the user approves it in Login Items.
    static let daemon = SMAppService.daemon(plistName: ServiceID.plistName)

    /// Last known `daemon.status`. Reading it asks Background Task Management over XPC, so
    /// the Store refreshes it off the main thread and views read this copy.
    static var cachedDaemon: SMAppService.Status = .notRegistered

    static var serviceInstalled: Bool { Screenshots.active || cachedDaemon == .enabled }
    /// Registered, but the user has not allowed it yet (or must allow a new version again).
    static var serviceNeedsApproval: Bool { !Screenshots.active && cachedDaemon == .requiresApproval }

    /// The running service is older or newer than this app: it needs a reinstall.
    static func serviceOutdated(_ st: Status) -> Bool { serviceInstalled && !st.isStale && !serviceMatches(st) }
    /// The running service came from this exact build (services before 1.3 report no build).
    static func serviceMatches(_ st: Status) -> Bool { st.version == appVersion && (st.build == appBuild || st.build == "?") }

    /// Registers the service (again). A new registration, and every new version of an
    /// ad-hoc signed app, must be allowed by the user in System Settings → Login Items.
    static func installService(completion: @escaping (_ registeredAfter: Date?, _ error: String?) -> Void) {
        guard inApplications else { completion(nil, L10n.t("error.not_in_applications")); return }
        func register(retriesRemaining: Int) {
            let started = Date()
            do {
                try daemon.register()
            } catch {
                let status = daemon.status
                let failure = error as NSError
                // Background Task Management can still be settling after unregister.
                if retriesRemaining > 0 && status == .notRegistered && failure.code == Int(EPERM) &&
                    (failure.domain == "SMAppServiceErrorDomain" || failure.domain == NSPOSIXErrorDomain) {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                        register(retriesRemaining: retriesRemaining - 1)
                    }
                    return
                }
                if status != .requiresApproval { completion(nil, error.localizedDescription); return }
            }
            completion(started, nil)
        }
        let current = daemon.status
        guard current == .enabled || current == .requiresApproval else { register(retriesRemaining: 0); return }
        // The synchronous API can return while the old process is still exiting.
        daemon.unregister { error in
            DispatchQueue.main.async {
                if let error = error { completion(nil, error.localizedDescription) }
                else { register(retriesRemaining: 3) }
            }
        }
    }

    static func openLoginItems() {
        let workspace = NSWorkspace.shared
        let pane = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension")!
        guard let settings = workspace.urlForApplication(withBundleIdentifier: "com.apple.systempreferences") else {
            SMAppService.openSystemSettingsLoginItems()
            return
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        workspace.open([pane], withApplicationAt: settings, configuration: configuration) { _, error in
            guard error != nil else { return }
            DispatchQueue.main.async { SMAppService.openSystemSettingsLoginItems() }
        }
    }

    /// Sends the user's settings and mode to the service (it keeps its own validated copy).
    static func syncService() {
        ServiceClient.setConfig((try? String(contentsOfFile: Paths.config, encoding: .utf8)) ?? "")
        ServiceClient.setMode(Mode.current)
    }

    /// Removes everything: the service restores what it changed and deletes its state and
    /// log, then it is unregistered; then the user's files go and the app moves to the Trash.
    static func uninstallAll(completion: @escaping (_ error: String?) -> Void) {
        let finish = {
            if daemon.status != .notRegistered && daemon.status != .notFound {
                do { try daemon.unregister() } catch { completion(error.localizedDescription); return }
            }
            let fm = FileManager.default
            setLaunchAtLogin(false)
            for p in [Paths.userDir, Paths.opencodePlugin, Paths.kiloPlugin, Paths.legacyDir, Paths.legacyLoginAgent] { try? fm.removeItem(atPath: p) }
            UserDefaults.standard.removePersistentDomain(forName: Bundle.main.bundleIdentifier ?? "")
            if inApplications { try? fm.trashItem(at: Bundle.main.bundleURL, resultingItemURL: nil) }
            completion(nil)
        }
        guard daemon.status == .enabled else { finish(); return }
        // nil: the service did not answer; unregistering still stops it, and its stop
        // handler gives back sleep and power mode.
        ServiceClient.uninstall { err in
            if let err = err, !err.isEmpty { completion(err) } else { finish() }
        }
    }

    // MARK: Login item (the app itself, registered with SMAppService; shown by name in Login Items)

    static var launchAtLogin: Bool { Screenshots.active || SMAppService.mainApp.status == .enabled }

    /// Reads the login item state off the main thread.
    static func setLaunchAtLoginRead(done: @escaping (Bool) -> Void) {
        DispatchQueue.global(qos: .utility).async {
            let now = launchAtLogin
            DispatchQueue.main.async { done(now) }
        }
    }

    /// Changes the login item off the main thread and answers with the new state.
    static func setLaunchAtLogin(_ on: Bool, done: @escaping (Bool) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            setLaunchAtLogin(on)
            let now = launchAtLogin
            DispatchQueue.main.async { done(now) }
        }
    }

    /// A login item may only point at a stable copy of the app, not at Downloads or
    /// a quarantine translocation path that is gone after a reboot.
    static var inApplications: Bool { Screenshots.active || Bundle.main.bundlePath.hasPrefix("/Applications/") }

    static func setLaunchAtLogin(_ on: Bool) {
        if on {
            guard inApplications else { return }
            try? SMAppService.mainApp.register()
        } else {
            try? SMAppService.mainApp.unregister()
        }
    }

    /// Before 1.0 the login item was a LaunchAgent plist, listed as an anonymous
    /// "exec" item in Login Items. Replace it with the app's own login item.
    static func migrateLoginAgent() {
        guard FileManager.default.fileExists(atPath: Paths.legacyLoginAgent) else { return }
        try? FileManager.default.removeItem(atPath: Paths.legacyLoginAgent)
        setLaunchAtLogin(true)
    }

    // MARK: Agents

    static func exists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: path) }
    static func cli(_ name: String) -> Bool {
        let home = NSHomeDirectory()
        return ["\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", "\(home)/.opencode/bin", "\(home)/.kilo/bin", "\(home)/.npm-global/bin"]
            .contains { exists("\($0)/\(name)") } || nvmBin(name)
    }
    private static func nvmBin(_ name: String) -> Bool {
        let dir = NSHomeDirectory() + "/.nvm/versions/node"
        let versions = (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []
        return versions.contains { exists("\(dir)/\($0)/bin/\(name)") }
    }

    // Codex: `prevent_idle_sleep = true` in the [features] table of ~/.codex/config.toml.

    static var codexInstalled: Bool { exists("/Applications/ChatGPT.app") || exists("/Applications/Codex.app") || cli("codex") || exists(Paths.codexConfig) }

    static var codexConfigured: Bool {
        guard let s = try? String(contentsOfFile: Paths.codexConfig, encoding: .utf8) else { return false }
        return CodexConfig.preventSleep(in: s) == true
    }

    /// Turns the Codex setting on, keeping a backup of the old file next to it.
    static func configureCodex() -> Bool {
        let fm = FileManager.default
        let old = (try? String(contentsOfFile: Paths.codexConfig, encoding: .utf8)) ?? ""
        try? fm.createDirectory(atPath: (Paths.codexConfig as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        if !old.isEmpty {
            let stamp = Int(Date().timeIntervalSince1970)
            guard (try? old.write(toFile: Paths.codexConfig + ".agent-awake-backup-\(stamp)", atomically: true, encoding: .utf8)) != nil else { return false }
        }
        guard (try? Data(CodexConfig.enablePreventSleep(in: old).utf8).write(to: URL(fileURLWithPath: Paths.codexConfig), options: .atomic)) != nil else { return false }
        return codexConfigured
    }

    // Claude: the "Keep computer awake while Claude works" switch lives inside the
    // Claude app and cannot be read; it counts as confirmed once the service has seen Claude work.

    static var claudeInstalled: Bool { exists("/Applications/Claude.app") || cli("claude") }
    static func claudeConfirmed(_ st: Status) -> Bool { st.seen.contains("Claude") }
    static func openClaude() {
        if exists("/Applications/Claude.app") { NSWorkspace.shared.open(URL(fileURLWithPath: "/Applications/Claude.app")) }
    }

    // OpenCode: our plugin, confirmed when it has written its heartbeat after install.

    static var opencodeInstalled: Bool { exists("/Applications/OpenCode.app") || cli("opencode") || exists(NSHomeDirectory() + "/.config/opencode") }
    static var opencodePluginInstalled: Bool { exists(Paths.opencodePlugin + "/index.ts") }

    static var opencodePluginCurrent: Bool {
        let bundled = FileManager.default.contents(atPath: resources + "/integrations/opencode/agent-awake/index.ts")
        return bundled != nil && bundled == FileManager.default.contents(atPath: Paths.opencodePlugin + "/index.ts")
    }

    static var opencodePluginLoaded: Bool {
        let fm = FileManager.default
        guard let hb = try? fm.attributesOfItem(atPath: Paths.opencodeHeartbeat)[.modificationDate] as? Date,
              let pl = try? fm.attributesOfItem(atPath: Paths.opencodePlugin + "/index.ts")[.modificationDate] as? Date else { return false }
        return hb >= pl
    }

    static func installOpenCodePlugin() -> Bool {
        let src = resources + "/integrations/opencode/agent-awake"
        let fm = FileManager.default
        try? fm.createDirectory(atPath: (Paths.opencodePlugin as NSString).deletingLastPathComponent,
                                withIntermediateDirectories: true)
        try? fm.removeItem(atPath: Paths.opencodePlugin)
        return (try? fm.copyItem(atPath: src, toPath: Paths.opencodePlugin)) != nil
    }

    static func removeOpenCodePlugin() { try? FileManager.default.removeItem(atPath: Paths.opencodePlugin) }

    // Kilo (CLI and Kilo desktop, which runs its own `kilo serve`): one plugin file,
    // confirmed when it has written its heartbeat after install.

    static var kiloInstalled: Bool { exists("/Applications/Kilo.app") || cli("kilo") || exists(NSHomeDirectory() + "/.config/kilo") }
    static var kiloPluginInstalled: Bool { exists(Paths.kiloPlugin) }

    static var kiloPluginCurrent: Bool {
        let bundled = FileManager.default.contents(atPath: resources + "/integrations/kilo/agent-awake.js")
        return bundled != nil && bundled == FileManager.default.contents(atPath: Paths.kiloPlugin)
    }

    static var kiloPluginLoaded: Bool {
        let fm = FileManager.default
        guard let hb = try? fm.attributesOfItem(atPath: Paths.kiloHeartbeat)[.modificationDate] as? Date,
              let pl = try? fm.attributesOfItem(atPath: Paths.kiloPlugin)[.modificationDate] as? Date else { return false }
        return hb >= pl
    }

    static func installKiloPlugin() -> Bool {
        let fm = FileManager.default
        try? fm.createDirectory(atPath: (Paths.kiloPlugin as NSString).deletingLastPathComponent,
                                withIntermediateDirectories: true)
        try? fm.removeItem(atPath: Paths.kiloPlugin)
        return (try? fm.copyItem(atPath: resources + "/integrations/kilo/agent-awake.js", toPath: Paths.kiloPlugin)) != nil
    }

    // MARK: Screen lock

    /// true when macOS asks for the password right after the display turns off,
    /// so a blanked display with the lid closed means a locked Mac.
    static func screenLockImmediate() -> Bool? {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/sbin/sysadminctl")
        task.arguments = ["-screenLock", "status"]
        let pipe = Pipe(); task.standardOutput = pipe; task.standardError = pipe
        do { try task.run() } catch { return nil }
        task.waitUntilExit()
        let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        if out.contains("immediate") { return true }
        if out.contains("screenLock") { return false }
        return nil
    }

    static func openLockSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Lock-Screen-Settings.extension")!)
    }

    // MARK: Problem report

    /// Builds a diagnostics zip in ~/Downloads (off the main thread) and reveals it.
    /// Calls back with the zip path, or nil if it could not be created.
    static func reportProblem(completion: @escaping (String?) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/bin/bash")
            task.arguments = [resources + "/collect-report.sh", Paths.downloads]
            let pipe = Pipe(); task.standardOutput = pipe; task.standardError = FileHandle.nullDevice
            var zip: String?
            if (try? task.run()) != nil {
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                task.waitUntilExit()
                let last = String(data: data, encoding: .utf8)?.split(separator: "\n").last.map(String.init) ?? ""
                if task.terminationStatus == 0, FileManager.default.fileExists(atPath: last) { zip = last }
            }
            DispatchQueue.main.async {
                if let zip = zip { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: zip)]) }
                completion(zip)
            }
        }
    }

    // MARK: Notifications

    static func requestNotificationPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) { _, _ in }
    }

    static func notify(_ title: String, _ body: String) {
        let c = UNMutableNotificationContent()
        c.title = title; c.body = body
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: c, trigger: nil))
    }
}

/// Minimal line-based editing of the [features] table in Codex's config.toml.
enum CodexConfig {
    private static func isTable(_ l: Substring) -> Bool { l.trimmingCharacters(in: .whitespaces).hasPrefix("[") }
    private static func isFeatures(_ l: Substring) -> Bool { l.trimmingCharacters(in: .whitespaces).hasPrefix("[features]") }
    private static func isKey(_ l: Substring) -> Bool {
        let t = l.trimmingCharacters(in: .whitespaces)
        return t.hasPrefix("prevent_idle_sleep") && t.dropFirst("prevent_idle_sleep".count).trimmingCharacters(in: .whitespaces).hasPrefix("=")
    }

    /// The value of features.prevent_idle_sleep, or nil when it is not set.
    static func preventSleep(in s: String) -> Bool? {
        var inFeatures = false
        for l in s.split(separator: "\n", omittingEmptySubsequences: false) {
            if isTable(l) { inFeatures = isFeatures(l); continue }
            if inFeatures, isKey(l) {
                let v = l.split(separator: "=", maxSplits: 1).last.map { $0.split(separator: "#").first ?? "" } ?? ""
                return v.trimmingCharacters(in: .whitespaces) == "true"
            }
        }
        return nil
    }

    static func enablePreventSleep(in s: String) -> String {
        var lines = s.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var inFeatures = false, featuresAt: Int?
        for (i, l) in lines.enumerated() {
            if isTable(Substring(l)) { inFeatures = isFeatures(Substring(l)); if inFeatures { featuresAt = i }; continue }
            if inFeatures, isKey(Substring(l)) { lines[i] = "prevent_idle_sleep = true"; return lines.joined(separator: "\n") }
        }
        if let i = featuresAt {
            lines.insert("prevent_idle_sleep = true", at: i + 1)
            return lines.joined(separator: "\n")
        }
        var out = s
        if !out.isEmpty && !out.hasSuffix("\n") { out += "\n" }
        return out + (out.isEmpty ? "" : "\n") + "[features]\nprevent_idle_sleep = true\n"
    }
}
