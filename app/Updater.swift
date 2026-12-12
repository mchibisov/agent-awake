// Self-updater (no Sparkle: the app is ad-hoc signed and built without Xcode).
// latest.json holds one token made by scripts/signing/token.js:
// base64url(payload).base64url(Ed25519). Only the signed payload is trusted. The zip it names
// must match size and sha256, unpack to a valid bundle of that exact version, and be newer
// than this app. The bundle is swapped in place atomically; a helper relaunches it and puts
// the old one back if the new one does not start.
import AppKit
import CryptoKit
import Darwin

struct UpdateManifest: Equatable {
    let version: String
    let build: String
    let url: URL
    let sha256: String
    let size: Int
    let minOS: String
    let notes: [String: String]
    var notesText: String { notes[L10n.effective] ?? notes["en"] ?? "" }
}

enum UpdateError: Error, Equatable {
    case network, signature, manifest, os(String), notNewer, size, checksum, bundle, notWritable, install
    /// Stable code for tests and the localized message (update.error.<code>).
    var code: String {
        switch self {
        case .network: return "network"
        case .signature: return "signature"
        case .manifest: return "manifest"
        case .os: return "os"
        case .notNewer: return "not_newer"
        case .size: return "size"
        case .checksum: return "checksum"
        case .bundle: return "bundle"
        case .notWritable: return "not_writable"
        case .install: return "install"
        }
    }
    var text: String {
        if case .os(let v) = self { return L10n.f("update.error.os", v) }
        return L10n.t("update.error." + code)
    }
}

enum Updater {
    static let bundleID = "io.github.mchibisov.agent-awake"
    static let manifestURL: URL = {
        #if TESTING
        if let s = ProcessInfo.processInfo.environment["AGENT_AWAKE_UPDATE_URL"], let u = URL(string: s) { return u }
        #endif
        return URL(string: "https://github.com/mchibisov/agent-awake/releases/latest/download/latest.json")!
    }()
    /// The bundle to replace: this app, wherever it is (tests point it elsewhere).
    static var destination: URL {
        #if TESTING
        if let s = ProcessInfo.processInfo.environment["AGENT_AWAKE_UPDATE_DEST"] { return URL(fileURLWithPath: s) }
        #endif
        return Bundle.main.bundleURL
    }
    static var currentVersion: String { Services.appVersion }
    static var currentBuild: String { Services.appBuild }
    /// The new app writes its build here when it starts; the relaunch helper waits for it.
    static let launchMarker: String = {
        #if TESTING
        if let s = ProcessInfo.processInfo.environment["AGENT_AWAKE_UPDATE_MARKER"] { return s }
        #endif
        return Paths.userDir + "/update-launched"
    }()

    // MARK: Manifest

    static func b64url(_ s: Substring) -> Data? {
        var t = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while t.count % 4 != 0 { t += "=" }
        return Data(base64Encoded: t)
    }

    /// The payload if the token is signed by the update key, else nil.
    static func verify(_ token: String, key: String = UPDATE_PUBLIC_KEY) -> [String: Any]? {
        guard token.utf8.count <= 16384 else { return nil }
        let parts = token.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 2, let body = b64url(parts[0]), let sig = b64url(parts[1]), sig.count == 64,
              let raw = Data(base64Encoded: key),
              let pk = try? Curve25519.Signing.PublicKey(rawRepresentation: raw),
              pk.isValidSignature(sig, for: body),
              let o = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any],
              o["a"] as? String == "agent-awake", o["v"] as? Int == 1, o["t"] as? String == "update"
        else { return nil }
        return o
    }

    static func matches(_ s: String, _ pattern: String) -> Bool {
        s.range(of: pattern, options: .regularExpression) != nil
    }

    static func parse(_ data: Data) throws -> UpdateManifest {
        guard let outer = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let token = outer["manifest"] as? String else { throw UpdateError.manifest }
        guard let p = verify(token) else { throw UpdateError.signature }
        guard let version = p["version"] as? String, matches(version, #"^\d{1,4}(\.\d{1,4}){1,2}$"#),
              let build = p["build"] as? String, matches(build, #"^\d{1,12}$"#),
              let us = p["url"] as? String, let url = URL(string: us), url.host != nil,
              let sha = p["sha256"] as? String, matches(sha, #"^[0-9a-f]{64}$"#),
              let size = p["size"] as? Int, size > 0, size < 200_000_000,
              let minOS = p["minOS"] as? String, matches(minOS, #"^\d{1,3}(\.\d{1,3}){0,2}$"#)
        else { throw UpdateError.manifest }
        #if TESTING
        guard url.scheme == "https" || url.scheme == "http" else { throw UpdateError.manifest }
        #else
        guard url.scheme == "https" else { throw UpdateError.manifest }
        #endif
        let notes = (p["notes"] as? [String: String]) ?? [:]
        return UpdateManifest(version: version, build: build, url: url, sha256: sha, size: size, minOS: minOS, notes: notes)
    }

    /// -1, 0, 1 by numeric components (1.10 > 1.9).
    static func compare(_ a: String, _ b: String) -> Int {
        let x = a.split(separator: ".").map { Int($0) ?? 0 }, y = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(x.count, y.count) {
            let l = i < x.count ? x[i] : 0, r = i < y.count ? y[i] : 0
            if l != r { return l < r ? -1 : 1 }
        }
        return 0
    }

    /// Strictly newer than this app: a higher version, or the same version with a higher build.
    /// This also stops a replayed old manifest.
    static func isNewer(_ m: UpdateManifest) -> Bool {
        let c = compare(m.version, currentVersion)
        if c != 0 { return c > 0 }
        return (Int(m.build) ?? 0) > (Int(currentBuild) ?? 0)
    }

    static func osSupports(_ minOS: String) -> Bool {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return compare("\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)", minOS) >= 0
    }

    static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        c.urlCache = nil
        c.timeoutIntervalForRequest = 30
        c.timeoutIntervalForResource = 600
        return URLSession(configuration: c)
    }()

    /// The newer update, nil when up to date. Completion on a background queue.
    static func check(completion: @escaping (Result<UpdateManifest?, UpdateError>) -> Void) {
        session.dataTask(with: manifestURL) { data, resp, _ in
            guard let data = data, (resp as? HTTPURLResponse)?.statusCode == 200, data.count < 65536 else {
                completion(.failure(.network)); return
            }
            do {
                let m = try parse(data)
                guard isNewer(m) else { completion(.success(nil)); return }
                guard osSupports(m.minOS) else { completion(.failure(.os(m.minOS))); return }
                completion(.success(m))
            } catch let e as UpdateError { completion(.failure(e)) } catch { completion(.failure(.manifest)) }
        }.resume()
    }

    // MARK: Download and stage

    static func sha256(of url: URL) -> String? {
        guard let h = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? h.close() }
        var hasher = SHA256()
        while let chunk = try? h.read(upToCount: 1 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    @discardableResult
    static func run(_ tool: String, _ args: [String]) -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return -1 }
        p.waitUntilExit()
        return p.terminationStatus
    }

    /// A verified new bundle in a work folder on the destination's volume (so the swap is a rename).
    struct Staged { let work: URL; let app: URL; let manifest: UpdateManifest }

    /// Downloads, checks and unpacks the update. Blocking: call off the main thread.
    static func stage(_ m: UpdateManifest) throws -> Staged {
        guard isNewer(m) else { throw UpdateError.notNewer }
        let dest = destination, fm = FileManager.default
        let parent = dest.deletingLastPathComponent()
        guard access(parent.path, W_OK) == 0, !fm.fileExists(atPath: dest.path) || access(dest.path, W_OK) == 0
        else { throw UpdateError.notWritable }
        guard let work = try? fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: parent, create: true)
        else { throw UpdateError.install }
        func fail(_ e: UpdateError) -> UpdateError { try? fm.removeItem(at: work); return e }

        let zip = work.appendingPathComponent("update.zip")
        let sem = DispatchSemaphore(value: 0)
        var ok = false
        session.downloadTask(with: m.url) { tmp, resp, err in
            if let tmp = tmp, err == nil, (resp as? HTTPURLResponse)?.statusCode == 200 {
                ok = (try? fm.moveItem(at: tmp, to: zip)) != nil
            }
            sem.signal()
        }.resume()
        sem.wait()
        guard ok else { throw fail(.network) }
        let got = ((try? fm.attributesOfItem(atPath: zip.path))?[.size] as? NSNumber)?.intValue ?? -1
        guard got == m.size else { throw fail(.size) }
        guard sha256(of: zip) == m.sha256 else { throw fail(.checksum) }

        let x = work.appendingPathComponent("x")
        guard run("/usr/bin/ditto", ["-x", "-k", zip.path, x.path]) == 0 else { throw fail(.bundle) }
        try? fm.removeItem(at: zip)
        let app = x.appendingPathComponent("AgentAwake.app")
        guard (try? fm.contentsOfDirectory(atPath: x.path)) == ["AgentAwake.app"],
              run("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path]) == 0,
              let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")),
              info["CFBundleIdentifier"] as? String == bundleID,
              info["CFBundleShortVersionString"] as? String == m.version,
              info["CFBundleVersion"] as? String == m.build
        else { throw fail(.bundle) }
        return Staged(work: work, app: app, manifest: m)
    }

    // MARK: Install

    /// Swaps the staged bundle into the destination in one rename. Afterwards `staged.app`
    /// holds the old bundle (the backup). On a failed check the swap is undone.
    static func swapIn(_ s: Staged) throws {
        let dest = destination.path, fm = FileManager.default
        if fm.fileExists(atPath: dest) {
            guard renamex_np(s.app.path, dest, UInt32(RENAME_SWAP)) == 0 else { throw UpdateError.install }
        } else {
            guard rename(s.app.path, dest) == 0 else { throw UpdateError.install }
        }
        #if TESTING
        if ProcessInfo.processInfo.environment["AGENT_AWAKE_UPDATE_FAIL_SWAP"] != nil { undo(s); throw UpdateError.install }
        #endif
        guard run("/usr/bin/codesign", ["--verify", "--deep", "--strict", dest]) == 0 else { undo(s); throw UpdateError.install }
    }

    static func undo(_ s: Staged) {
        let dest = destination.path, fm = FileManager.default
        let undone = fm.fileExists(atPath: s.app.path)
            ? renamex_np(s.app.path, dest, UInt32(RENAME_SWAP)) == 0
            : rename(dest, s.app.path + ".new") == 0  // there was no old bundle: just take the new one away
        if undone { try? fm.removeItem(at: s.work) }  // otherwise the work folder still holds the old bundle
    }

    /// After the swap: a detached shell waits for this process to exit, opens the new bundle,
    /// and waits for its launch marker. Without one in 30 s it puts the old bundle back.
    static func relaunch(_ s: Staged) throws {
        try? FileManager.default.removeItem(atPath: launchMarker)
        var open = "/usr/bin/open", wait = "300"  // tenths of a second
        #if TESTING
        if let o = ProcessInfo.processInfo.environment["AGENT_AWAKE_UPDATE_OPEN"] { open = o }
        if let w = ProcessInfo.processInfo.environment["AGENT_AWAKE_UPDATE_WAIT"] { wait = w }
        #endif
        let script = s.work.appendingPathComponent("relaunch.sh")
        let text = """
        pid=$1; dest=$2; backup=$3; marker=$4; build=$5; work=$6; open=$7; wait=$8
        i=0; while kill -0 "$pid" 2>/dev/null && [ $i -lt 600 ]; do sleep 0.1; i=$((i+1)); done
        "$open" "$dest"
        i=0; while [ $i -lt "$wait" ]; do
          if [ "$(cat "$marker" 2>/dev/null)" = "$build" ]; then rm -rf "$work"; exit 0; fi
          sleep 0.1; i=$((i+1))
        done
        if [ -d "$backup" ]; then
          if mv "$dest" "$work/failed.app"; then
            if mv "$backup" "$dest"; then "$open" "$dest"; rm -rf "$work"; exit 1; fi
            mv "$work/failed.app" "$dest"
          fi
          exit 1  # keep $work: it still holds the old bundle
        fi
        rm -rf "$work"
        exit 1
        """
        do { try text.write(to: script, atomically: true, encoding: .utf8) } catch { throw UpdateError.install }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = [script.path, String(getpid()), destination.path, s.app.path, launchMarker,
                       s.manifest.build, s.work.path, open, wait]
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { throw UpdateError.install }
    }

    /// Called at every launch: tells a waiting relaunch helper that this build started.
    static func markLaunched() {
        try? FileManager.default.createDirectory(atPath: Paths.userDir, withIntermediateDirectories: true)
        try? currentBuild.write(toFile: launchMarker, atomically: true, encoding: .utf8)
    }

    // MARK: Settings

    static var autoCheck: Bool {
        get { UserDefaults.standard.object(forKey: "autoUpdateCheck") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "autoUpdateCheck") }
    }
    static var lastCheck: Double {
        get { UserDefaults.standard.double(forKey: "updateLastCheck") }
        set { UserDefaults.standard.set(newValue, forKey: "updateLastCheck") }
    }
    /// Set before a relaunch into a new build: the service must be registered again.
    static var pendingServiceUpgrade: Bool {
        get { UserDefaults.standard.bool(forKey: "pendingServiceUpgrade") }
        set { UserDefaults.standard.set(newValue, forKey: "pendingServiceUpgrade") }
    }

    #if TESTING
    /// Headless test entry: `--update-test check|install`. Prints ok:<version>, uptodate, installed or error:<code>.
    static func runTest(_ mode: String) -> Never {
        let sem = DispatchSemaphore(value: 0)
        var result: Result<UpdateManifest?, UpdateError> = .failure(.network)
        check { result = $0; sem.signal() }
        sem.wait()
        switch result {
        case .failure(let e): print("error:" + e.code); exit(1)
        case .success(nil): print("uptodate"); exit(0)
        case .success(let m?):
            if mode == "check" { print("ok:" + m.version); exit(0) }
            do {
                let s = try stage(m)
                try swapIn(s)
                try relaunch(s)
                print("installed"); exit(0)
            } catch let e as UpdateError { print("error:" + e.code); exit(1) } catch { print("error:install"); exit(1) }
        }
    }
    #endif
}

// MARK: - App side: periodic checks, menu and settings actions, the service after an update

extension AppDelegate {
    func startUpdates() {
        Updater.markLaunched()
        ui.autoUpdate = Updater.autoCheck
        ui.checkUpdates = { [weak self] in self?.checkForUpdates(manual: true) }
        ui.installUpdate = { [weak self] in self?.installUpdate() }
        // First check a few minutes after launch, then hourly ticks that check once a day.
        // The jitter spreads the load on the site.
        DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(Int.random(in: 60...600))) { [weak self] in
            self?.autoCheckTick(atLaunch: true)
        }
        updateTimer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in self?.autoCheckTick(atLaunch: false) }
        if Updater.pendingServiceUpgrade {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in self?.continueServiceUpgrade() }
        }
    }

    func autoCheckTick(atLaunch: Bool) {
        guard Updater.autoCheck else { return }
        let day = 86400.0 - Double.random(in: 0...3600)
        guard atLaunch || Date().timeIntervalSince1970 - Updater.lastCheck >= day else { return }
        checkForUpdates(manual: false)
    }

    @objc func checkUpdatesNow() { checkForUpdates(manual: true) }

    func checkForUpdates(manual: Bool) {
        guard !ui.updateBusy else { return }
        ui.updateBusy = true
        if manual { ui.updateText = L10n.t("update.checking") }
        Updater.check { result in
            DispatchQueue.main.async {
                self.ui.updateBusy = false
                Updater.lastCheck = Date().timeIntervalSince1970
                switch result {
                case .success(let m?):
                    let isNew = self.ui.update != m
                    self.ui.update = m
                    self.ui.updateText = L10n.f("update.available", m.version)
                    if isNew && !manual && self.settings.notifications {
                        Services.notify(L10n.f("update.available", m.version), m.notesText)
                    }
                    if manual { self.ui.tab = 3; self.openSettings() }
                case .success(nil):
                    self.ui.update = nil
                    self.ui.updateText = manual ? L10n.t("update.latest") : ""
                case .failure(let e):
                    if manual { self.ui.updateText = e.text }
                }
            }
        }
    }

    @objc func installUpdateNow() { installUpdate() }

    /// Not while the service keeps the Mac awake: the new app must re-register the service,
    /// and that stops protection. Offer to wait for the agent or to install later.
    func installUpdate() {
        guard let m = ui.update, !ui.updateBusy else { return }
        if Status.read().isOn {
            closePopover()
            let a = NSAlert()
            a.messageText = L10n.f("update.busy.title", m.version)
            a.informativeText = L10n.t("update.busy.text")
            a.addButton(withTitle: L10n.t("update.busy.wait"))
            a.addButton(withTitle: L10n.t("common.later"))
            if raise(a) == .alertFirstButtonReturn {
                ui.updateWaitsForIdle = true
                ui.updateText = L10n.t("update.waiting")
            }
            return
        }
        ui.updateWaitsForIdle = false
        ui.updateBusy = true
        ui.updateText = L10n.t("update.downloading")
        DispatchQueue.global().async {
            let staged = Result { try Updater.stage(m) }
            DispatchQueue.main.async {
                do {
                    let s = try staged.get()
                    // The agent may have started while we downloaded.
                    if Status.read().isOn {
                        try? FileManager.default.removeItem(at: s.work)
                        self.ui.updateBusy = false
                        self.installUpdate()
                        return
                    }
                    try Updater.swapIn(s)
                    Updater.pendingServiceUpgrade = true
                    do { try Updater.relaunch(s) } catch { Updater.undo(s); Updater.pendingServiceUpgrade = false; throw error }
                    NSApp.terminate(nil)
                } catch {
                    self.ui.updateBusy = false
                    self.ui.updateText = (error as? UpdateError ?? .install).text
                }
            }
        }
    }

    /// Called from refresh(): installs a postponed update once the agent is done.
    func updateTick(_ st: Status) {
        if ui.updateWaitsForIdle && !st.isOn && !st.isStale { installUpdate() }
        if Updater.pendingServiceUpgrade && Services.serviceInstalled && !st.isStale && Services.serviceMatches(st) {
            Updater.pendingServiceUpgrade = false
            ui.upgradeHint = false
        }
    }

    /// After an update the service binary has a new cdhash, so macOS wants it allowed again.
    /// Register it again (that also stops the old service, which gives sleep back) and show
    /// where to click.
    func continueServiceUpgrade() {
        let st = Status.read()
        if Services.serviceInstalled && !st.isStale && Services.serviceMatches(st) {
            Updater.pendingServiceUpgrade = false; return
        }
        ui.upgradeHint = true
        ui.tab = 3
        openSettings()
        if !ui.serviceInstall.inProgress { installService() }
    }
}
