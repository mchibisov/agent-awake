import Foundation

struct HotspotSession {
    struct Network: Equatable {
        let ssid: Data
        let bssid: String?
    }

    enum Link: Equatable {
        case unavailable, radioOff, disconnected, connected(Network)
    }

    struct Ownership: Equatable {
        let hotspot: Network
        let previous: Data?
    }

    enum Action: Equatable {
        case idle, waiting, probe, manualOverride, alreadyConnected, usingHotspot
        case restore(Ownership)
    }

    private var recentNetwork: (ssid: Data, at: TimeInterval)?
    private var observedLink: Link?
    private var observedTarget: Data?
    private var failures = 0
    private var nextProbe: TimeInterval = 0
    private var retryAfter: TimeInterval = 0
    private var userTookOver = false
    private(set) var ownership: Ownership?

    mutating func observe(link: Link, target: Data?, protectedClosed: Bool, now: TimeInterval) -> Action {
        if !protectedClosed { userTookOver = false; retryAfter = 0 }
        if let ownership {
            if link == .unavailable { return .idle }
            if link != .connected(ownership.hotspot) {
                // Losing an app-owned link is indistinguishable from a manual disconnect.
                self.ownership = nil
                userTookOver = protectedClosed
            } else if protectedClosed && target == ownership.hotspot.ssid {
                return .usingHotspot
            } else {
                return .restore(ownership)
            }
        }

        if target != observedTarget {
            observedTarget = target
            retryAfter = 0
            resetChecks(link: link)
        }
        guard let target else {
            recentNetwork = nil
            resetChecks(link: link)
            return .idle
        }
        if case .connected(let network) = link, network.ssid != target {
            recentNetwork = (network.ssid, now)
        }
        if !protectedClosed || link == .unavailable || link == .radioOff || link != observedLink {
            resetChecks(link: link)
        }
        guard protectedClosed, link != .unavailable, link != .radioOff else { return .idle }
        if userTookOver { return .manualOverride }
        if case .connected(let network) = link, network.ssid == target {
            resetChecks(link: link)
            return .alreadyConnected
        }
        guard now >= nextProbe, now >= retryAfter else { return .waiting }
        nextProbe = now + 8
        return .probe
    }

    /// Called only if the interface and the protected-lid session survived the check.
    mutating func recordProbe(online: Bool) -> Bool {
        failures = online ? 0 : failures + 1
        return failures >= 3
    }

    func previousNetwork(for link: Link, now: TimeInterval) -> Data? {
        if case .connected(let network) = link { return network.ssid }
        if let recentNetwork, now - recentNetwork.at <= 90 { return recentNetwork.ssid }
        return nil
    }

    mutating func attemptedJoin(_ network: Network?, previous: Data?, now: TimeInterval) {
        ownership = network.map { Ownership(hotspot: $0, previous: previous) }
        failures = 0
        retryAfter = now + 60
    }

    mutating func finishedRestoring() { ownership = nil }

    private mutating func resetChecks(link: Link) {
        observedLink = link
        failures = 0
        nextProbe = 0
    }
}
