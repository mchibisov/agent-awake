// System snapshot for the menu bar icon, the popover and the settings window.
// All file and SMAppService reads run on a background queue; values are compared
// before they are published, so SwiftUI redraws only when something changed.
import AppKit
import ServiceManagement

final class Store: ObservableObject {
    // Plain properties with a manual objectWillChange: `status` always holds the latest
    // read (its write time included), but views hear about it only when something they
    // show has changed.
    private(set) var status: Status
    private(set) var stale: Bool
    private(set) var daemon: SMAppService.Status
    /// The mode the user picked, cached from the user's own file.
    private(set) var mode: String

    /// Called on the main queue after every applied read (changed or not); the app
    /// drives its install state machine and the icon from here.
    var onUpdate: (() -> Void)?

    private let io = DispatchQueue(label: "agent-awake.store", qos: .utility)
    private var watcher: DispatchSourceFileSystemObject?
    private var slowTimer: Timer?
    private var fastTimer: Timer?
    private var fastReasons: Set<String> = []

    init() {
        status = Status(kv: [:])
        stale = true
        daemon = .notRegistered
        mode = Screenshots.active ? "auto" : Mode.current
    }

    /// For screenshots: a fixed, believable state.
    init(demo: Status, mode: String = "auto") {
        status = demo
        stale = false
        daemon = .enabled
        self.mode = mode
    }

    func start(_ firstRead: @escaping () -> Void) {
        refresh(service: true, then: firstRead)
        // The service rewrites its status file every 10 s; the folder watcher brings each
        // write in without polling. This timer only catches a dead service (stale file),
        // the approval state in Login Items and a watcher that needs re-arming.
        slowTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            self?.refresh(service: true)
        }
        slowTimer?.tolerance = 15
    }

    /// Fast polling (3 s) while the popover or the settings window is open, or while the
    /// service is being installed. Each caller names its reason and releases it.
    func setFast(_ reason: String, _ on: Bool) {
        let before = !fastReasons.isEmpty
        if on { fastReasons.insert(reason) } else { fastReasons.remove(reason) }
        let now = !fastReasons.isEmpty
        guard before != now else { return }
        fastTimer?.invalidate(); fastTimer = nil
        guard now else { return }
        refresh(service: true)
        fastTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            self?.refresh(service: true)
        }
        fastTimer?.tolerance = 0.5
    }

    func refresh(service: Bool = false, then done: (() -> Void)? = nil) {
        guard !Screenshots.active else { done?(); return }
        io.async { [weak self] in
            guard let self else { return }
            self.armWatcher()
            let st = Status.read()
            let d: SMAppService.Status? = service ? Services.daemon.status : nil
            DispatchQueue.main.async {
                self.apply(st, d)
                done?()
            }
        }
    }

    func setMode(_ m: String) {
        guard mode != m else { return }
        objectWillChange.send()
        mode = m
    }

    var effectiveMode: String { Mode.effective(mode) }

    private func apply(_ st: Status, _ d: SMAppService.Status?) {
        let s = st.isStale
        let changed = st != status || s != stale || (d != nil && d != daemon)
        if changed { objectWillChange.send() }
        status = st
        stale = s
        if let d = d { Services.cachedDaemon = d; daemon = d }
        onUpdate?()
    }

    /// Watches /Library/Application Support/agent-awake/state for the service's atomic
    /// renames. Runs on `io`; re-armed when the folder appears or is replaced.
    private func armWatcher() {
        guard watcher == nil else { return }
        let dir = (Paths.status as NSString).deletingLastPathComponent
        let fd = open(dir, O_EVTONLY)
        guard fd >= 0 else { return }
        let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .delete, .rename], queue: io)
        src.setEventHandler { [weak self] in
            guard let self else { return }
            if src.data.contains(.delete) || src.data.contains(.rename) {
                src.cancel(); self.watcher = nil
                return
            }
            let st = Status.read()
            DispatchQueue.main.async { self.apply(st, nil) }
        }
        src.setCancelHandler { close(fd) }
        watcher = src
        src.resume()
    }
}

/// What the user should see right now, in one place for the icon, popover and window.
enum Health: Equatable {
    case installing(String)
    case needsApproval, notInstalled, notResponding, error, paused
    case awakeAgent, awakeManual(timed: Bool), foreign, sleeping

    static func of(_ store: Store, _ ui: UIState) -> Health {
        if let key = ui.serviceInstall.waitingKey { return .installing(key) }
        if Services.serviceNeedsApproval { return .needsApproval }
        if !Services.serviceInstalled {
            if case .timedOut = ui.serviceInstall { return .notResponding }
            return .notInstalled
        }
        if store.stale || ui.serviceInstall.inProgress { return .notResponding }
        if case .timedOut = ui.serviceInstall { return .notResponding }
        let st = store.status
        if st.isError { return .error }
        if store.effectiveMode == "pause" { return .paused }
        if st.isOn {
            if st.mode.hasPrefix("force") { return .awakeManual(timed: (AwakeTimer(st.mode)?.deadline ?? 0) > 0) }
            return .awakeAgent
        }
        if st.isForeign { return .foreign }
        return .sleeping
    }

    /// The service runs and answers.
    var reachable: Bool {
        switch self {
        case .installing, .needsApproval, .notInstalled, .notResponding: return false
        default: return true
        }
    }

    var icon: MenuBarIcon {
        switch self {
        case .installing: return .waiting
        case .notInstalled: return .missing
        case .needsApproval, .notResponding, .error: return .warning
        case .paused: return .paused
        case .awakeAgent: return .working
        case .awakeManual(let timed): return timed ? .timer : .manual
        case .foreign: return .external
        case .sleeping: return .sleep
        }
    }
}
