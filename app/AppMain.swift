// Agent Awake menu bar app: status icon, quick mode switching, settings window.
import AppKit
import SwiftUI

@main
struct AgentAwakeMain {
    static func main() {
        let app = NSApplication.shared
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--screenshots"), i + 1 < args.count {
            app.setActivationPolicy(.prohibited)
            if let lang = args.firstIndex(of: "--lang").map({ args[$0 + 1] }) { L10n.language = lang }
            Screenshots.render(to: args[i + 1])
            exit(0)
        }
        #if TESTING
        if let i = args.firstIndex(of: "--update-test"), i + 1 < args.count { Updater.runTest(args[i + 1]) }
        #endif
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    let menu = NSMenu()
    let settings = Settings()
    let ui = UIState()
    var settingsWindow: NSWindow?
    var timer: Timer?
    var updateTimer: Timer?
    var lastState: Bool?
    /// Settings go to the service whenever it becomes reachable (install, approval, restart).
    var serviceWasReachable = false
    private var serviceStartDeadline = Date.distantPast
    private var didRetryServiceStart = false
    // The daemon publishes status on launch and every 10 seconds thereafter.
    private let serviceStartTimeout: TimeInterval = 18
    /// nil = unknown; checked at launch and whenever the settings window opens.
    var lockImmediate: Bool?

    func applicationDidFinishLaunching(_ n: Notification) {
        L10n.language = settings.language
        settings.onChange = { [weak self] in self?.refresh(); self?.updateWindowTitle() }
        menu.delegate = self
        item.menu = menu
        Services.migrateLoginAgent()
        // First run: create the login item with the recommended default.
        if !UserDefaults.standard.bool(forKey: "didFirstRun") {
            UserDefaults.standard.set(true, forKey: "didFirstRun")
            if Defaults.launchAtLogin && !Services.launchAtLogin { Services.setLaunchAtLogin(true) }
            if !Services.serviceInstalled && !Services.serviceNeedsApproval {
                DispatchQueue.main.async { self.offerServiceInstall() }
            }
        }
        checkLock()
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in self?.refresh() }
        startUpdates()
    }

    // MARK: Status icon

    func refresh() {
        let st = Status.read()
        let installed = Services.serviceInstalled
        func startedAfter(_ date: Date) -> Bool {
            installed && !st.isStale && Services.serviceMatches(st) &&
                st.updated > floor(date.timeIntervalSince1970)
        }
        if case .waiting(let started) = ui.serviceInstall {
            if startedAfter(started) {
                ui.serviceInstall = .idle
            } else if Services.serviceNeedsApproval {
                serviceStartDeadline = Date().addingTimeInterval(serviceStartTimeout)
            } else if Date() >= serviceStartDeadline {
                if installed && !didRetryServiceStart {
                    didRetryServiceStart = true
                    registerService(retryingAfter: started)
                    return
                }
                ui.serviceInstall = .timedOut(since: started)
            }
        } else if case .timedOut(let started) = ui.serviceInstall, startedAfter(started) {
            ui.serviceInstall = .idle
        }
        let reachable = installed && !st.isStale && !ui.serviceInstall.inProgress
        if reachable && !serviceWasReachable { Services.syncService() }
        serviceWasReachable = reachable
        // The service keeps its own copy of the mode; repair it if they differ (for example after a reinstall).
        if reachable && st.mode != Mode.effective { ServiceClient.setMode(Mode.current) }
        updateTick(st)
        if ui.tab == 3 { ui.refresh += 1 }
        let icon: MenuBarIcon
        let tip: String
        if let key = ui.serviceInstall.waitingKey {
            icon = .waiting; tip = L10n.t(key)
        } else if !reachable {
            icon = .warning; tip = L10n.t("status.service_down")
        } else if st.isError {
            icon = .warning; tip = st.reasonText
        } else if Mode.effective == "pause" {
            icon = .paused; tip = L10n.t("reason.paused")
        } else if st.isOn {
            icon = st.mode.hasPrefix("force") ? .manual : .working
            tip = L10n.t("status.awake") + ": " + st.reasonText
        } else if st.isForeign {
            icon = .external; tip = L10n.t("status.foreign")
        } else {
            icon = .sleep; tip = L10n.t("status.sleep_ok")
        }
        item.button?.image = NSImage(systemSymbolName: icon.symbol, accessibilityDescription: tip)
        item.button?.image?.isTemplate = true
        item.button?.toolTip = tip

        if !st.isStale {
            if let last = lastState, last != st.isOn, settings.notifications {
                Services.notify(st.isOn ? L10n.t("notify.on") : L10n.t("notify.off"), st.reasonText)
            }
            lastState = st.isOn
        }
    }

    // MARK: Menu

    func menuNeedsUpdate(_ m: NSMenu) {
        m.removeAllItems()
        let st = Status.read()
        func info(_ t: String) { let i = NSMenuItem(title: t, action: nil, keyEquivalent: ""); i.isEnabled = false; m.addItem(i) }
        func warn(_ t: String) { info("⚠️ " + t) }

        if let key = ui.serviceInstall.waitingKey {
            info(L10n.t(key))
        } else if Services.serviceNeedsApproval {
            warn(L10n.t("status.needs_approval"))
            add(m, L10n.t("about.open_login_items"), #selector(openLoginItems))
            add(m, L10n.t("about.reinstall"), #selector(installService))
        } else if ui.serviceInstall.needsRecovery(st) {
            warn(L10n.t("status.service_down"))
            add(m, L10n.t("about.open_login_items"), #selector(openLoginItems))
            add(m, L10n.t(Services.serviceInstalled ? "about.reinstall" : "about.install"), #selector(installService))
        } else if !Services.serviceInstalled {
            warn(L10n.t("status.not_installed"))
            add(m, L10n.t("about.install"), #selector(installService))
        } else {
            if st.isForeign { info(L10n.t("status.foreign")) } else {
                info(st.isOn ? L10n.t("status.awake_long") : L10n.t("status.sleep_ok_long"))
            }
            info(L10n.t("status.reason") + ": " + st.reasonText)
            if st.battery == "?" { info(L10n.t("status.battery_unknown")) } else {
                let key = st.onBattery ? "status.battery_bat" : "status.battery_ac"
                let floor = settings.batteryFloor == 0 ? L10n.t("status.floor.disabled") : "\(settings.batteryFloor)%"
                info(L10n.f(key, st.battery, floor))
            }
            var line = L10n.t(st.lidClosed ? "status.lid_closed" : "status.lid_open")
            if settings.thermalProtect { line += " · " + L10n.t("thermal." + st.thermal) }
            if st.lowPower { line += " · " + L10n.t("status.lowpower") }
            info(line)
            if Services.serviceOutdated(st) {
                warn(L10n.f("status.outdated", st.version, Services.appVersion))
                add(m, L10n.t("about.reinstall"), #selector(installService))
            }
            if !settings.keepDisplay, lockImmediate == false {
                warn(L10n.t("status.lock_delay"))
                add(m, L10n.t("lock.open_settings"), #selector(openLockSettings))
            }
        }
        if !settings.saved { warn(L10n.t("error.save")) }
        m.addItem(.separator())

        let mode = Mode.effective
        add(m, L10n.t("menu.auto"), #selector(setAuto), on: mode == "auto")
        add(m, L10n.t("menu.pause"), #selector(setPause), on: mode == "pause")
        var forceTitle = L10n.t("menu.force")
        if mode.hasPrefix("force:"), let until = Double(mode.dropFirst(6)) {
            if until == 0 { forceTitle += " (" + L10n.t("menu.force.forever_short") + ")" } else {
                let f = DateFormatter(); f.dateFormat = "HH:mm"
                forceTitle += " (" + L10n.f("menu.force.until", f.string(from: Date(timeIntervalSince1970: until))) + ")"
            }
        }
        let force = NSMenuItem(title: forceTitle, action: nil, keyEquivalent: "")
        force.state = mode.hasPrefix("force") ? .on : .off
        let sub = NSMenu()
        add(sub, L10n.t("menu.force.1h"), #selector(force1h))
        add(sub, L10n.t("menu.force.3h"), #selector(force3h))
        add(sub, L10n.t("menu.force.forever"), #selector(forceForever))
        force.submenu = sub
        m.addItem(force)

        m.addItem(.separator())
        if let u = ui.update {
            add(m, L10n.f("menu.update.install", u.version), #selector(installUpdateNow))
        }
        add(m, L10n.t("menu.update.check"), #selector(checkUpdatesNow))
        add(m, L10n.t("menu.settings"), #selector(openSettings), key: ",")
        add(m, L10n.t("menu.report"), #selector(report))
        add(m, L10n.t("menu.log"), #selector(openLog))
        m.addItem(.separator())
        add(m, L10n.t("menu.quit"), #selector(quit), key: "q")
    }

    func add(_ m: NSMenu, _ t: String, _ s: Selector, on: Bool = false, key: String = "") {
        let i = NSMenuItem(title: t, action: s, keyEquivalent: key)
        i.target = self
        i.state = on ? .on : .off
        m.addItem(i)
    }

    func writeMode(_ v: String) {
        if !Mode.set(v) { alert(L10n.t("error.mode"), L10n.t("error.save")) }
        refresh()
    }

    @objc func setAuto() { writeMode("auto") }
    @objc func setPause() { writeMode("pause") }
    @objc func force1h() { writeMode("force:\(Int(Date().timeIntervalSince1970) + 3600)") }
    @objc func force3h() { writeMode("force:\(Int(Date().timeIntervalSince1970) + 3 * 3600)") }
    @objc func forceForever() { writeMode("force:0") }
    @objc func openLog() { NSWorkspace.shared.open(URL(fileURLWithPath: Paths.log)) }
    @objc func openLockSettings() { Services.openLockSettings() }
    @objc func openLoginItems() { Services.openLoginItems() }
    @objc func report() {
        Services.reportProblem { zip in
            if zip == nil { self.alert(L10n.t("report.failed"), "") }
        }
    }
    @objc func quit() { NSApp.terminate(nil) }

    @objc func installService() {
        guard !ui.serviceInstall.showsWaiting else { return }
        didRetryServiceStart = false
        registerService()
    }

    private func registerService(retryingAfter previous: Date? = nil) {
        ui.serviceInstall = previous == nil ? .registering : .retrying
        refresh()
        Services.installService { started, error in
            if let started = started {
                self.serviceStartDeadline = Date().addingTimeInterval(self.serviceStartTimeout)
                self.ui.serviceInstall = .waiting(since: started)
                if Services.serviceNeedsApproval { Services.openLoginItems() }
            } else if let previous = previous {
                self.ui.serviceInstall = .timedOut(since: previous)
            } else {
                self.ui.serviceInstall = .idle
                if let error = error { self.alert(L10n.t("error.install"), error) }
            }
            self.refresh()
        }
    }

    func offerServiceInstall() {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = L10n.t("onboarding.title")
        a.informativeText = L10n.t("onboarding.text")
        a.addButton(withTitle: L10n.t("about.install"))
        a.addButton(withTitle: L10n.t("common.later"))
        if a.runModal() == .alertFirstButtonReturn { installService() }
    }

    // MARK: Settings window

    func checkLock() {
        DispatchQueue.global().async {
            let v = Services.screenLockImmediate()
            DispatchQueue.main.async { self.lockImmediate = v; self.ui.lockImmediate = v }
        }
    }

    @objc func openSettings() {
        settings.load()
        checkLock()
        if settingsWindow == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(s: settings, ui: ui) {
                [weak self] in self?.installService()
            }))
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            w.delegate = self
            settingsWindow = w
        }
        updateWindowTitle()
        settingsWindow?.center()
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    func updateWindowTitle() {
        settingsWindow?.title = "Agent Awake · " + L10n.t("menu.settings").replacingOccurrences(of: "…", with: "")
    }

    func alert(_ title: String, _ text: String) {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert(); a.messageText = title; a.informativeText = text; a.runModal()
    }
}
