// The XPC interface between the menu bar app and the root service. Compiled into both.
import Foundation

enum ServiceID {
    /// launchd label and Mach service name; the plist in Contents/Library/LaunchDaemons uses it too.
    static let label = "io.github.mchibisov.agent-awake.daemon"
    static let plistName = label + ".plist"
}

// The mode file is mirrored by the app and service. Old force values return to Auto.
struct AwakeTimer {
    let deadline: Int
    let fallback: String
    let preset: String

    init?(_ raw: String) {
        let parts = raw.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2 || parts.count == 4,
              parts[0] == "force", (1...11).contains(parts[1].count),
              parts[1].utf8.allSatisfy({ (48...57).contains($0) }),
              let deadline = Int(parts[1]), deadline != 0 || parts[1] == "0" else { return nil }
        self.deadline = deadline
        if parts.count == 2 {
            fallback = "auto"
            preset = deadline == 0 ? "forever" : ""
            return
        }
        guard parts[2] == "auto" || parts[2] == "pause",
              ["15", "30", "60", "120", "240", "480", "custom", "forever"].contains(parts[3]),
              (deadline == 0) == (parts[3] == "forever") else { return nil }
        fallback = String(parts[2])
        preset = String(parts[3])
    }

    static func effective(_ raw: String, now: Int) -> String {
        if raw == "auto" || raw == "pause" { return raw }
        guard let timer = AwakeTimer(raw) else { return "auto" }
        return timer.deadline == 0 || now < timer.deadline ? raw : timer.fallback
    }
}

/// Every call is checked by the service: only the app bundle the service ships in may call it,
/// and every value is validated before it is stored in the root-owned state folder.
@objc protocol AgentAwakeXPC {
    /// auto | pause | force:<epoch>[:<fallback>:<preset>]. Zero means no deadline.
    func setMode(_ mode: String, reply: @escaping (Bool) -> Void)
    /// key=value settings text; unknown keys are dropped, values are clamped.
    func setConfig(_ text: String, reply: @escaping (Bool) -> Void)
    /// Gives back everything the service changed and removes its state and log.
    /// Replies an empty string on success, else an error message.
    func uninstall(reply: @escaping (String) -> Void)
    func version(reply: @escaping (String) -> Void)
}
