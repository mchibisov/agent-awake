import Foundation

@main
struct HotspotTests {
    static func main() {
        typealias Link = HotspotSession.Link
        func network(_ name: String, bssid: String = "00:00:00:00:00:01") -> HotspotSession.Network {
            .init(ssid: Data(name.utf8), bssid: bssid)
        }
        let home = network("Home"), phone = network("iPhone"), cafe = network("Cafe")
        let wifi = Link.connected(home), hotspot = Link.connected(phone)
        let owned = HotspotSession.Ownership(hotspot: phone, previous: home.ssid)
        let ssid = phone.ssid

        var session = HotspotSession()
        precondition(session.observe(link: wifi, target: nil, protectedClosed: true, now: 0) == .idle)
        precondition(session.observe(link: wifi, target: ssid, protectedClosed: false, now: 1) == .idle)
        precondition(session.observe(link: .radioOff, target: ssid, protectedClosed: true, now: 2) == .idle)
        precondition(session.observe(link: .unavailable, target: ssid, protectedClosed: true, now: 3) == .idle)

        // Keep the saved Wi-Fi while internet answers, including recovery before the threshold.
        precondition(session.observe(link: wifi, target: ssid, protectedClosed: true, now: 4) == .probe)
        precondition(!session.recordProbe(online: false))
        precondition(session.observe(link: wifi, target: ssid, protectedClosed: true, now: 9) == .waiting)
        precondition(session.observe(link: wifi, target: ssid, protectedClosed: true, now: 12) == .probe)
        precondition(!session.recordProbe(online: false))
        precondition(session.observe(link: wifi, target: ssid, protectedClosed: true, now: 20) == .probe)
        precondition(!session.recordProbe(online: true))
        for time in [28.0, 36.0, 44.0] {
            precondition(session.observe(link: wifi, target: ssid, protectedClosed: true, now: time) == .probe)
            precondition(session.recordProbe(online: false) == (time == 44))
        }
        precondition(session.previousNetwork(for: wifi, now: 44) == home.ssid)
        session.attemptedJoin(phone, previous: home.ssid, now: 45)
        precondition(session.observe(link: hotspot, target: ssid, protectedClosed: true, now: 46) == .usingHotspot)
        precondition(session.observe(link: hotspot, target: ssid, protectedClosed: false, now: 50) == .restore(owned))
        precondition(session.observe(link: hotspot, target: ssid, protectedClosed: true, now: 51) == .usingHotspot)
        precondition(session.observe(link: hotspot, target: nil, protectedClosed: true, now: 52) == .restore(owned))
        session.finishedRestoring()
        precondition(session.ownership == nil)

        // Loss of Wi-Fi can use a recently observed network, including after the lid closed.
        session = HotspotSession()
        precondition(session.observe(link: wifi, target: ssid, protectedClosed: false, now: 60) == .idle)
        for time in [62.0, 70.0, 78.0] {
            precondition(session.observe(link: .disconnected, target: ssid, protectedClosed: true, now: time) == .probe)
            precondition(session.recordProbe(online: false) == (time == 78))
        }
        precondition(session.previousNetwork(for: .disconnected, now: 78) == home.ssid)
        precondition(session.previousNetwork(for: .disconnected, now: 180) == nil)
        session.attemptedJoin(nil, previous: home.ssid, now: 79)
        precondition(session.observe(link: wifi, target: ssid, protectedClosed: true, now: 85) == .waiting)
        precondition(session.observe(link: wifi, target: ssid, protectedClosed: true, now: 139) == .probe)
        precondition(!session.recordProbe(online: false))

        // Reset after a change of target, and never undo the user's own Wi-Fi selection.
        let other = network("Other iPhone")
        precondition(session.observe(link: wifi, target: other.ssid, protectedClosed: true, now: 140) == .probe)
        precondition(!session.recordProbe(online: false))
        precondition(session.observe(link: hotspot, target: ssid, protectedClosed: false, now: 141) == .idle)
        precondition(session.observe(link: hotspot, target: ssid, protectedClosed: true, now: 142) == .alreadyConnected)
        precondition(session.ownership == nil)
        for replacement in [Link.connected(cafe), .disconnected, .radioOff,
                            .connected(network("iPhone", bssid: "00:00:00:00:00:02"))] {
            session.attemptedJoin(phone, previous: home.ssid, now: 144)
            _ = session.observe(link: replacement, target: ssid, protectedClosed: true, now: 145)
            precondition(session.observe(link: .disconnected, target: ssid, protectedClosed: true, now: 146) == .manualOverride)
            precondition(session.observe(link: replacement, target: ssid, protectedClosed: false, now: 147) == .idle)
            precondition(session.ownership == nil)
        }

        print("ok   hotspot gating, lost Wi-Fi, upstream outage, recovery, retry, and ownership")
    }
}
