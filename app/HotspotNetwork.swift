import CoreWLAN
import Foundation
import LocalAuthentication
import Security

struct HotspotCredential: Codable, Equatable {
    let name: String
    let password: String

    var ssid: Data { Data(name.utf8) }

    static func valid(name: String, password: String) -> Bool {
        (1...32).contains(name.utf8.count) && !name.contains("\0") &&
        (8...63).contains(password.utf8.count) && password.utf8.allSatisfy { (32...126).contains($0) }
    }
}

enum HotspotKeychain {
    private static let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "io.github.mchibisov.agent-awake.iphone-hotspot",
        kSecAttrAccount as String: "personal-hotspot",
        kSecAttrSynchronizable as String: false
    ]

    static func read() -> HotspotCredential? {
        var search = query
        search[kSecReturnData as String] = true
        let authorization = LAContext()
        authorization.interactionNotAllowed = true
        search[kSecUseAuthenticationContext as String] = authorization
        var item: CFTypeRef?
        guard SecItemCopyMatching(search as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data,
              let credential = try? JSONDecoder().decode(HotspotCredential.self, from: data),
              HotspotCredential.valid(name: credential.name, password: credential.password) else { return nil }
        return credential
    }

    static func save(_ credential: HotspotCredential) -> Bool {
        guard let data = try? JSONEncoder().encode(credential) else { return false }
        let value = [kSecValueData as String: data]
        var item = query
        item[kSecValueData as String] = data
        let status = SecItemAdd(item as CFDictionary, nil)
        if status == errSecDuplicateItem {
            return SecItemUpdate(query as CFDictionary, value as CFDictionary) == errSecSuccess
        }
        return status == errSecSuccess
    }

    @discardableResult
    static func forget() -> Bool {
        let status = SecItemDelete(query as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }
}

enum HotspotWiFi {
    static var interface: CWInterface? { CWWiFiClient.shared().interface() }

    static func link(_ interface: CWInterface) -> HotspotSession.Link {
        guard interface.powerOn() else { return .radioOff }
        if let ssid = interface.ssidData() {
            return .connected(.init(ssid: ssid, bssid: interface.bssid()))
        }
        // A redacted name while the radio has a link is not a lost network.
        return interface.rssiValue() == 0 ? .disconnected : .unavailable
    }

    private static func supportsHotspot(_ network: CWNetwork) -> Bool {
        network.supportsSecurity(.wpa2Personal) || network.supportsSecurity(.wpa3Personal) ||
        network.supportsSecurity(.wpa3Transition)
    }

    static func nearby() throws -> [String] {
        guard let interface, interface.powerOn() else { throw CocoaError(.featureUnsupported) }
        let networks = try interface.scanForNetworks(withSSID: nil)
        let names = networks.filter(supportsHotspot).compactMap { network -> String? in
            guard let name = network.ssid, !name.isEmpty, Data(name.utf8) == network.ssidData else { return nil }
            return name
        }
        return Set(names).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    static func target(_ credential: HotspotCredential, on interface: CWInterface) -> CWNetwork? {
        let networks = try? interface.scanForNetworks(withSSID: credential.ssid)
        return networks?.filter { $0.ssidData == credential.ssid && supportsHotspot($0) }
            .max { $0.rssiValue < $1.rssiValue }
    }

    /// nil means a new protected session began during the scan and still owns this link.
    static func restore(_ ownership: HotspotSession.Ownership, on interface: CWInterface,
                        mayRestore: () -> Bool) -> Bool? {
        guard let ssid = ownership.previous, let name = String(data: ssid, encoding: .utf8),
              let device = interface.interfaceName,
              let networks = try? interface.scanForNetworks(withSSID: ssid),
              networks.contains(where: { $0.ssidData == ssid }) else { return false }
        guard mayRestore() else { return nil }
        guard link(interface) == .connected(ownership.hotspot) else { return false }

        // Ask macOS to use its remembered Wi-Fi credentials. Never fetch the old password.
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/networksetup")
        process.arguments = ["-setairportnetwork", device, name]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let completed = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in completed.signal() }
        do { try process.run() } catch { return false }
        guard completed.wait(timeout: .now() + 12) == .success else {
            if process.isRunning { process.terminate() }
            return false
        }
        return process.terminationStatus == 0 && interface.ssidData() == ssid
    }
}

enum HotspotInternet {
    private final class RejectRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 4
        config.timeoutIntervalForResource = 5
        config.urlCache = nil
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        return URLSession(configuration: config, delegate: RejectRedirects(), delegateQueue: nil)
    }()

    private struct Probe {
        let url: URL
        let status: Int
        let marker: String?

        func accepts(_ response: URLResponse?, _ data: Data?) -> Bool {
            guard let response = response as? HTTPURLResponse, response.url == url,
                  response.statusCode == status else { return false }
            guard let marker else { return true }
            return data.flatMap { String(data: $0, encoding: .utf8) }?.contains(marker) == true
        }
    }

    private final class Results: @unchecked Sendable {
        private let lock = NSLock()
        private var remaining: Int
        private var reachable = false
        private let completed = DispatchSemaphore(value: 0)

        init(count: Int) { remaining = count }

        func record(_ success: Bool) {
            lock.withLock {
                guard !reachable else { return }
                remaining -= 1
                reachable = success
                if success || remaining == 0 { completed.signal() }
            }
        }

        func wait() -> Bool {
            _ = completed.wait(timeout: .now() + 6)
            return lock.withLock { reachable }
        }
    }

    static func isReachable() -> Bool {
        let probes = [
            Probe(url: URL(string: "https://captive.apple.com/hotspot-detect.html")!, status: 200, marker: "<BODY>Success</BODY>"),
            Probe(url: URL(string: "https://www.gstatic.com/generate_204")!, status: 204, marker: nil)
        ]
        let results = Results(count: probes.count)
        let tasks = probes.map { probe in
            let request = URLRequest(url: probe.url, cachePolicy: .reloadIgnoringLocalCacheData)
            return session.dataTask(with: request) { data, response, error in
                results.record(error == nil && probe.accepts(response, data))
            }
        }
        tasks.forEach { $0.resume() }
        let reachable = results.wait()
        tasks.forEach { $0.cancel() }
        return reachable
    }
}
