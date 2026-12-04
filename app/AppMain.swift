// Agent Awake menu bar app: status icon, popover, settings window.
import AppKit
import SwiftUI

@main
struct AgentAwakeMain {
    static func main() {
        let args = CommandLine.arguments
        if args.contains("--display-brightness-helper") { DisplayBrightness.run(); return }
        let app = NSApplication.shared
        if let i = args.firstIndex(of: "--screenshots"), i + 1 < args.count {
            app.setActivationPolicy(.prohibited)
            if let j = args.firstIndex(of: "--lang"), j + 1 < args.count { L10n.language = args[j + 1] }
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

/// Brings an alert in front of every window before it runs. An accessory app's alert
/// otherwise can open behind the settings window or the popover and look like a hang.
@discardableResult
func raise(_ alert: NSAlert) -> NSApplication.ModalResponse {
    NSApp.activate(ignoringOtherApps: true)
    alert.layout()
    alert.window.level = .modalPanel
    alert.window.orderFrontRegardless()
    return alert.runModal()
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSPopoverDelegate {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    let popover = NSPopover()
    let settings = Settings()
    let ui = UIState()
    let store = Store()
    var settingsWindow: NSWindow?
    var reportWindow: NSWindow?
    var updateTimer: Timer?
    var lastState: Bool?
    /// Settings go to the service whenever it becomes reachable (install, approval, restart).
    var serviceWasReachable = false
    private var serviceStartDeadline = Date.distantPast
    private var didRetryServiceStart = false
    // The daemon publishes status on launch and every 10 seconds thereafter.
    private let serviceStartTimeout: TimeInterval = 18
    private let pendingStarOfferKey = "firstInstallStarOfferPending"
    /// nil = unknown; checked at launch and whenever the settings window opens.
    var lockImmediate: Bool?
    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var iconKey = ""
    private var keyMonitor: Any?
    private var brightnessHelper: FileHandle?

    func applicationDidFinishLaunching(_ n: Notification) {
        L10n.language = settings.language
        settings.onChange = { [weak self] in self?.evaluate(); self?.updateWindowTitle() }
        if let b = item.button {
            b.target = self
            b.action = #selector(togglePopover)
            b.setAccessibilityTitle("Agent Awake")
        }
        popover.behavior = .applicationDefined
        popover.animates = false
        popover.delegate = self
        store.onUpdate = { [weak self] in self?.evaluate() }
        NotificationCenter.default.addObserver(self, selector: #selector(probeAgents), name: .agentsChanged, object: nil)
        Services.migrateLoginAgent()
        // An accessory app has no main menu, so Cmd+W does nothing by itself.
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            guard e.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
                  e.charactersIgnoringModifiers == "w", let w = NSApp.keyWindow, w.styleMask.contains(.closable) else { return e }
            w.performClose(nil)
            return nil
        }
        updateIcon(.waiting, tip: "Agent Awake")
        store.start { [weak self] in self?.firstRun() }
        checkLock()
        brightnessHelper = DisplayBrightness.launch()
        ui.hotspot.start()
        startUpdates()
    }

    func applicationWillTerminate(_ n: Notification) {
        try? brightnessHelper?.close()
        settings.flush()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        closePopover()
        if !Health.of(store, ui).reachable { ui.tab = 3 }
        openSettings()
        return false
    }

    /// After the first background read, so the service state is known.
    private func firstRun() {
        guard !UserDefaults.standard.bool(forKey: "didFirstRun") else { return }
        UserDefaults.standard.set(true, forKey: "didFirstRun")
        if !Services.serviceInstalled { UserDefaults.standard.set(true, forKey: pendingStarOfferKey) }
        if Defaults.launchAtLogin { Services.setLaunchAtLogin(true) { [weak self] in self?.ui.login = $0 } }
        if !Services.serviceInstalled && !Services.serviceNeedsApproval {
            DispatchQueue.main.async { self.offerServiceInstall() }
        }
    }

    // MARK: State and icon (no I/O here: the Store has already read everything)

    func evaluate() {
        let st = store.status
        let installed = Services.serviceInstalled
        func startedAfter(_ date: Date) -> Bool {
            installed && !store.stale && Services.serviceMatches(st) && st.updated > floor(date.timeIntervalSince1970)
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
        store.setFast("install", ui.serviceInstall.inProgress)
        let reachable = installed && !store.stale && !ui.serviceInstall.inProgress
        if reachable && !serviceWasReachable { Services.syncService() }
        serviceWasReachable = reachable
        let effective = store.effectiveMode
        if effective != store.mode, Mode.set(effective) { store.setMode(effective) }
        // The service keeps its own copy of the mode; repair it if they differ (for example after a reinstall).
        if reachable && st.mode != effective { ServiceClient.setMode(effective) }
        updateTick(st)

        let health = Health.of(store, ui)
        let tip: String
        switch health {
        case .installing(let key): tip = L10n.t(key)
        case .needsApproval: tip = L10n.t("status.needs_approval")
        case .notInstalled: tip = L10n.t("status.not_installed")
        case .notResponding: tip = L10n.t("status.service_down")
        case .error: tip = st.reasonText
        case .paused: tip = L10n.t("reason.paused")
        case .awakeAgent, .awakeManual: tip = L10n.t("status.awake") + ": " + st.reasonText
        case .foreign: tip = L10n.t("status.foreign")
        case .sleeping: tip = L10n.t("status.sleep_ok")
        }
        updateIcon(health.icon, tip: "Agent Awake: " + tip)

        if !store.stale {
            if let last = lastState, last != st.isOn, settings.notifications {
                Services.notify(st.isOn ? L10n.t("notify.on") : L10n.t("notify.off"), st.reasonText)
            }
            lastState = st.isOn
        }
    }

    /// Sets the image only when it changes: the menu bar redraws on every assignment.
    func updateIcon(_ icon: MenuBarIcon, tip: String) {
        guard let b = item.button else { return }
        let key = icon.rawValue + "|" + tip
        guard key != iconKey else { return }
        iconKey = key
        b.image = Self.composite(icon)
        b.toolTip = tip
        b.setAccessibilityLabel(tip)
    }

    /// Template image: the main glyph and, for some states, a small badge to its right.
    static func composite(_ icon: MenuBarIcon) -> NSImage? {
        let mainCfg = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
        guard let main = NSImage(systemSymbolName: icon.symbol, accessibilityDescription: nil)?.withSymbolConfiguration(mainCfg) else { return nil }
        guard let name = icon.badge,
              let badge = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 8, weight: .heavy)) else {
            main.isTemplate = true
            return main
        }
        let gap: CGFloat = 1
        let size = NSSize(width: main.size.width + gap + badge.size.width, height: main.size.height)
        let img = NSImage(size: size, flipped: false) { _ in
            main.draw(in: NSRect(origin: .zero, size: main.size))
            badge.draw(in: NSRect(x: main.size.width + gap, y: 0, width: badge.size.width, height: badge.size.height))
            return true
        }
        img.isTemplate = true
        return img
    }

    // MARK: Popover

    var popoverActions: PopoverActions {
        PopoverActions(
            setMode: { [weak self] in self?.writeMode($0) },
            installService: { [weak self] in self?.closePopover(); self?.installService() },
            openLoginItems: { [weak self] in self?.openLoginItems() },
            openSettings: { [weak self] in self?.openSettings(); self?.closePopover() },
            checkUpdates: { [weak self] in self?.closePopover(); self?.checkForUpdates(manual: true) },
            installUpdate: { [weak self] in self?.closePopover(); self?.installUpdate() },
            report: { [weak self] in self?.openReport(); self?.closePopover() },
            openLog: { [weak self] in self?.closePopover(); NSWorkspace.shared.open(URL(fileURLWithPath: Paths.log)) },
            open: { [weak self] url in self?.closePopover(); NSWorkspace.shared.open(url) },
            quit: { NSApp.terminate(nil) })
    }

    @objc func togglePopover() {
        if popover.isShown { closePopover(); return }
        guard let b = item.button else { return }
        if UserDefaults.standard.bool(forKey: pendingStarOfferKey),
           Services.serviceInstalled, !store.stale, Services.serviceMatches(store.status) {
            UserDefaults.standard.removeObject(forKey: pendingStarOfferKey)
            ui.showStarOffer = true
        }
        // A fresh SwiftUI tree on every open: a reused hosting controller kept a stale
        // size and anchor. It is released again in popoverDidClose.
        let host = NSHostingController(rootView: PopoverView(store: store, ui: ui, s: settings, actions: popoverActions))
        host.sizingOptions = .preferredContentSize
        popover.contentViewController = host
        store.setFast("popover", true)
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: b.bounds, of: b, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
        installMonitors()
    }

    func closePopover() { if popover.isShown { popover.performClose(nil) } }

    private func openLoginItems() {
        closePopover()
        Services.openLoginItems()
    }

    /// .applicationDefined: we close it ourselves. A click in another app closes it
    /// (except on our own icon, whose action toggles it); Esc closes it; a click in
    /// another window of ours (settings) closes it too.
    private func installMonitors() {
        removeMonitors()
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in
            self?.closePopoverForOutsideClick(at: NSEvent.mouseLocation)
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] e in
            guard let self, self.popover.isShown else { return e }
            if e.type == .keyDown {
                if e.keyCode == 53 { self.closePopover(); return nil }
                return e
            }
            let point = e.window?.convertPoint(toScreen: e.locationInWindow) ?? NSEvent.mouseLocation
            self.closePopoverForOutsideClick(at: point)
            return e
        }
    }

    private func closePopoverForOutsideClick(at point: NSPoint) {
        guard let window = popover.contentViewController?.view.window else { return }
        // AppKit can route a click through a different window while the popover
        // is becoming key. The pointer can still be inside the popover.
        if window.frame.contains(point) { return }
        if window.childWindows?.contains(where: { $0.isVisible && $0.frame.contains(point) }) == true { return }
        if let button = item.button, let anchor = button.window,
           anchor.convertToScreen(button.convert(button.bounds, to: nil)).contains(point) { return }
        closePopover()
    }

    private func removeMonitors() {
        if let m = globalMonitor { NSEvent.removeMonitor(m); globalMonitor = nil }
        if let m = localMonitor { NSEvent.removeMonitor(m); localMonitor = nil }
    }

    func popoverDidClose(_ notification: Notification) {
        removeMonitors()
        ui.choosingTimer = false
        ui.timerCalendarOpen = false
        ui.showStarOffer = false
        popover.contentViewController = nil
        store.setFast("popover", false)
        // Opening activated us; with no window of ours left, give focus back to the app
        // the user was in (Esc or a click on our icon would otherwise leave keys going nowhere).
        let ownWindow = [settingsWindow, reportWindow].contains { $0?.isVisible == true }
        if NSApp.isActive && !ownWindow && NSApp.modalWindow == nil { NSApp.hide(nil) }
    }

    // MARK: Actions

    func writeMode(_ v: String) {
        if !Mode.set(v) { alert(L10n.t("error.mode"), L10n.t("error.save")); return }
        store.setMode(v)
        evaluate()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.store.refresh() }
    }


    @objc func installService() {
        guard !ui.serviceInstall.showsWaiting else { return }
        didRetryServiceStart = false
        registerService()
    }

    private func registerService(retryingAfter previous: Date? = nil) {
        ui.serviceInstall = previous == nil ? .registering : .retrying
        evaluate()
        Services.installService { started, error in
            if let started = started {
                self.serviceStartDeadline = Date().addingTimeInterval(self.serviceStartTimeout)
                self.ui.serviceInstall = .waiting(since: started)
                if Services.daemon.status == .requiresApproval { self.openLoginItems() }
            } else if let previous = previous {
                self.ui.serviceInstall = .timedOut(since: previous)
            } else {
                self.ui.serviceInstall = .idle
                if let error = error { self.alert(L10n.t("error.install"), error) }
            }
            self.store.refresh(service: true)
        }
    }

    func offerServiceInstall() {
        let a = NSAlert()
        a.messageText = L10n.t("onboarding.title")
        a.informativeText = L10n.t("onboarding.text")
        a.addButton(withTitle: L10n.t("about.install"))
        a.addButton(withTitle: L10n.t("common.later"))
        if raise(a) == .alertFirstButtonReturn { installService() }
    }

    func checkLock() {
        DispatchQueue.global(qos: .utility).async {
            let v = Services.screenLockImmediate()
            DispatchQueue.main.async { self.lockImmediate = v; if self.ui.lockImmediate != v { self.ui.lockImmediate = v } }
        }
    }

    @objc func probeAgents() {
        let st = store.status
        DispatchQueue.global(qos: .userInitiated).async {
            let p = AgentProbe.run(st)
            DispatchQueue.main.async { self.ui.agents = p }
        }
    }

    // MARK: Settings window

    @objc func openSettings() {
        settings.flush()
        settings.load()
        checkLock()
        probeAgents()
        Services.setLaunchAtLoginRead { [weak self] in if self?.ui.login != $0 { self?.ui.login = $0 } }
        if settingsWindow == nil {
            let host = NSHostingController(rootView: SettingsView(s: settings, ui: ui, store: store, actions: settingsActions))
            let w = NSWindow(contentViewController: host)
            w.styleMask = [.titled, .closable, .miniaturizable]
            w.isReleasedWhenClosed = false
            w.delegate = self
            settingsWindow = w
        }
        store.setFast("settings", true)
        updateWindowTitle()
        if settingsWindow?.isVisible != true { settingsWindow?.center() }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    var settingsActions: PopoverActions {
        var a = popoverActions
        a.installService = { [weak self] in self?.installService() }
        a.report = { [weak self] in self?.openReport() }
        a.open = { NSWorkspace.shared.open($0) }
        a.openLog = { NSWorkspace.shared.open(URL(fileURLWithPath: Paths.log)) }
        return a
    }

    func windowWillClose(_ n: Notification) {
        if (n.object as? NSWindow) === settingsWindow { store.setFast("settings", false) }
        if (n.object as? NSWindow) === reportWindow { reportWindow = nil }
    }

    func updateWindowTitle() {
        settingsWindow?.contentViewController?.title = SettingsView.title
        settingsWindow?.title = SettingsView.title
    }

    // MARK: Problem report

    func openReport() {
        if let w = reportWindow { NSApp.activate(ignoringOtherApps: true); w.makeKeyAndOrderFront(nil); return }
        let model = ReportModel()
        var window: NSWindow?
        let view = ReportView(model: model) { window?.close() }
        let w = NSWindow(contentViewController: NSHostingController(rootView: view))
        w.styleMask = [.titled, .closable]
        w.contentViewController?.title = L10n.t("report.title")
        w.isReleasedWhenClosed = false
        w.delegate = self
        window = w
        reportWindow = w
        w.center()
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
        ProblemReport.collect { text in
            if let t = text { model.text = t } else { model.failed = true }
        }
    }

    func alert(_ title: String, _ text: String) {
        let a = NSAlert(); a.messageText = title; a.informativeText = text
        raise(a)
    }
}
