import AppKit
import CoreLocation
import CoreWLAN
import IOKit
import OSLog

/// Main-thread settings. Only the opt-in and the display name live in preferences.
final class HotspotSettings: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published private(set) var enabled = false
    @Published private(set) var savedName: String?
    @Published private(set) var networks: [String] = []
    @Published private(set) var busy = false
    @Published private(set) var message: String?
    @Published private(set) var activity: String?
    @Published var selection = ""
    @Published var password = ""

    private let worker = HotspotWorker()
    private let io = DispatchQueue(label: "agent-awake.hotspot-settings", qos: .utility)
    private var manager: CLLocationManager?
    private var credential: HotspotCredential?
    private var pendingScan = false
    private var generation = 0

    var canSave: Bool { networks.contains(selection) && HotspotCredential.valid(name: selection, password: password) }

    override init() {
        super.init()
        worker.onActivity = { [weak self] in self?.activity = $0 }
    }

    func start() {
        savedName = UserDefaults.standard.string(forKey: "hotspotFallbackName")
        enabled = savedName != nil && UserDefaults.standard.bool(forKey: "hotspotFallbackEnabled")
        if enabled { loadCredential() }
    }

    func setEnabled(_ value: Bool) {
        guard !value || savedName != nil, value != enabled else { return }
        enabled = value
        UserDefaults.standard.set(value, forKey: "hotspotFallbackEnabled")
        message = nil
        if value {
            loadCredential()
            if locationManager.authorizationStatus == .notDetermined { locationManager.requestWhenInUseAuthorization() }
        } else {
            generation += 1
            credential = nil
            apply()
        }
    }

    func scan() {
        guard !busy else { return }
        message = nil
        let location = locationManager
        if location.authorizationStatus == .notDetermined {
            pendingScan = true
            message = "hotspot.location"
            location.requestWhenInUseAuthorization()
        } else if authorized {
            scanNearby()
        } else {
            message = "hotspot.location"
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices")!)
        }
    }

    func save() {
        guard !busy, canSave else { return }
        let value = HotspotCredential(name: selection, password: password)
        generation += 1
        busy = true
        io.async { [weak self] in
            let ok = HotspotKeychain.save(value)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.busy = false
                guard ok else { self.message = "hotspot.keychain"; return }
                self.message = nil
                self.password = ""
                self.savedName = value.name
                UserDefaults.standard.set(value.name, forKey: "hotspotFallbackName")
                self.credential = self.enabled ? value : nil
                self.apply()
            }
        }
    }

    func forget() {
        guard !busy else { return }
        setEnabled(false)
        busy = true
        io.async { [weak self] in
            let ok = HotspotKeychain.forget()
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.busy = false
                guard ok else { self.message = "hotspot.keychain"; return }
                self.savedName = nil
                UserDefaults.standard.removeObject(forKey: "hotspotFallbackName")
                self.password = ""
                self.message = nil
            }
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        if pendingScan && manager.authorizationStatus != .notDetermined {
            pendingScan = false
            if authorized { scanNearby() } else { busy = false; message = "hotspot.location" }
        }
        apply()
    }

    private var locationManager: CLLocationManager {
        if let manager { return manager }
        let manager = CLLocationManager()
        self.manager = manager
        manager.delegate = self
        return manager
    }

    private var authorized: Bool {
        manager?.authorizationStatus == .authorizedAlways
    }

    private func loadCredential() {
        _ = locationManager
        generation += 1
        let request = generation
        io.async { [weak self] in
            let value = HotspotKeychain.read()
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == request, self.enabled else { return }
                self.credential = value?.name == self.savedName ? value : nil
                self.apply()
            }
        }
    }

    private func apply() {
        if enabled && !authorized { message = "hotspot.location" }
        else if enabled && credential == nil { message = "hotspot.keychain" }
        else if message == "hotspot.location" || message == "hotspot.keychain" { message = nil }
        worker.configure(enabled && authorized ? credential : nil, canReadWiFi: authorized)
    }

    private func scanNearby() {
        busy = true
        worker.scan { [weak self] names in
            guard let self else { return }
            self.busy = false
            self.networks = names ?? []
            if !self.networks.contains(self.selection) {
                self.selection = self.savedName.flatMap { self.networks.contains($0) ? $0 : nil } ?? ""
                self.password = ""
            }
            self.message = names?.isEmpty == false ? nil : "hotspot.no_networks"
        }
    }
}

private final class HotspotWorker {
    private let log = Logger(subsystem: "io.github.mchibisov.agent-awake", category: "hotspot")
    private struct Configuration: Equatable {
        var credential: HotspotCredential?
        var canReadWiFi = false
        var generation = 0
    }

    private let queue = DispatchQueue(label: "agent-awake.hotspot", qos: .utility)
    private let lock = NSLock()
    private var configuration = Configuration()
    private var session = HotspotSession()
    private var timer: DispatchSourceTimer?
    private var hotspotCheck: (at: TimeInterval, retries: Int)?
    private var lastActivity: String?
    var onActivity: ((String?) -> Void)?

    func configure(_ credential: HotspotCredential?, canReadWiFi: Bool) {
        let changed = lock.withLock {
            guard configuration.credential != credential || configuration.canReadWiFi != canReadWiFi else { return false }
            configuration = Configuration(credential: credential, canReadWiFi: canReadWiFi,
                                          generation: configuration.generation + 1)
            return true
        }
        if changed { queue.async { [weak self] in self?.tick() } }
    }

    func scan(completion: @escaping ([String]?) -> Void) {
        queue.async {
            let names = try? HotspotWiFi.nearby()
            DispatchQueue.main.async { completion(names) }
        }
    }

    private var current: Configuration { lock.withLock { configuration } }

    private func tick() {
        let config = current
        let monitor = config.credential != nil || session.ownership != nil
        if monitor && config.canReadWiFi && timer == nil {
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + 2, repeating: .seconds(2), leeway: .milliseconds(250))
            timer.setEventHandler { [weak self] in self?.tick() }
            self.timer = timer
            timer.resume()
        } else if !monitor || !config.canReadWiFi {
            timer?.cancel()
            timer = nil
        }

        guard config.canReadWiFi, monitor else {
            session = HotspotSession()
            hotspotCheck = nil
            report(nil)
            return
        }
        guard let interface = HotspotWiFi.interface else { return }
        let link = HotspotWiFi.link(interface)
        let now = ProcessInfo.processInfo.systemUptime
        switch session.observe(link: link, target: config.credential?.ssid, protectedClosed: Self.protectedClosed(), now: now) {
        case .idle: report(config.credential == nil ? nil : "hotspot.ready")
        case .waiting: break
        case .manualOverride:
            hotspotCheck = nil
            report("hotspot.override")
        case .alreadyConnected: report("hotspot.connected")
        case .usingHotspot:
            guard let check = hotspotCheck, now >= check.at else { return }
            let online = HotspotInternet.isReachable()
            guard readyToJoin(config, interface: interface, link: link) else { return }
            if online || check.retries == 0 {
                hotspotCheck = nil
                report(online ? "hotspot.connected" : "hotspot.no_internet")
            } else { hotspotCheck = (ProcessInfo.processInfo.systemUptime + 8, check.retries - 1) }
        case .restore(let ownership):
            if ownership.previous != nil {
                let restored = HotspotWiFi.restore(ownership, on: interface) {
                    let latest = self.current
                    return latest.canReadWiFi && (latest.credential?.ssid != ownership.hotspot.ssid || !Self.protectedClosed())
                }
                guard let restored else { return }
                report(restored ? "hotspot.restored" : "hotspot.restore_failed")
            } else { report(nil) }
            session.finishedRestoring()
            hotspotCheck = nil
            if current.credential == nil { timer?.cancel(); timer = nil }
        case .probe:
            guard let credential = config.credential else { return }
            let online = HotspotInternet.isReachable()
            guard readyToJoin(config, interface: interface, link: link) else { return }
            if session.recordProbe(online: online) {
                connect(credential, config: config, interface: interface, originalLink: link, now: now)
            } else if online { report("hotspot.ready") }
            else { report("hotspot.checking") }
        }
    }

    private func connect(_ credential: HotspotCredential, config: Configuration, interface: CWInterface,
                         originalLink: HotspotSession.Link, now: TimeInterval) {
        let source = originalLink == .disconnected ? "disconnected" : "associated"
        log.notice("join_attempt source=\(source, privacy: .public)")
        let target = HotspotWiFi.target(credential, on: interface)
        guard readyToJoin(config, interface: interface, link: originalLink) else { return }
        let previous = session.previousNetwork(for: originalLink, now: now)
        let joined: HotspotSession.Network?
        if let target, (try? interface.associate(to: target, password: credential.password)) != nil,
           case .connected(let actual) = HotspotWiFi.link(interface), actual.ssid == credential.ssid,
           actual.bssid != nil, target.bssid == nil || actual.bssid == target.bssid {
            joined = actual
        } else { joined = nil }
        let joinedAt = ProcessInfo.processInfo.systemUptime
        session.attemptedJoin(joined, previous: previous, now: joinedAt)
        hotspotCheck = joined.map { _ in (joinedAt + 4, 1) }
        report(joined != nil ? "hotspot.verifying" : (target == nil ? "hotspot.not_nearby" : "hotspot.join_failed"))
    }

    private func readyToJoin(_ config: Configuration, interface: CWInterface, link: HotspotSession.Link) -> Bool {
        config == current && Self.protectedClosed() && link == HotspotWiFi.link(interface)
    }

    private static func protectedClosed() -> Bool {
        let status = Status.read()
        guard status.isOn, status.kv["owner"] == "self", status.lidClosed, !status.isStale,
              FileManager.default.fileExists(atPath: Paths.serviceDir + "/state/owned"),
              Mode.effective(Mode.current) != "pause" else { return false }
        let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard root != 0 else { return false }
        defer { IOObjectRelease(root) }
        return IORegistryEntryCreateCFProperty(root, "AppleClamshellState" as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? Bool == true
    }

    private func report(_ activity: String?) {
        guard activity != lastActivity else { return }
        lastActivity = activity
        if let activity { log.notice("activity=\(activity, privacy: .public)") }
        DispatchQueue.main.async { [weak self] in self?.onActivity?(activity) }
    }
}
