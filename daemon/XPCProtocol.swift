// The XPC interface between the menu bar app and the root service. Compiled into both.
import Foundation

enum ServiceID {
    /// launchd label and Mach service name; the plist in Contents/Library/LaunchDaemons uses it too.
    static let label = "io.github.mchibisov.agent-awake.daemon"
    static let plistName = label + ".plist"
}

/// Every call is checked by the service: only the app bundle the service ships in may call it,
/// and every value is validated before it is stored in the root-owned state folder.
@objc protocol AgentAwakeXPC {
    /// auto | pause | force:0 | force:<epoch>. Replies false for anything else.
    func setMode(_ mode: String, reply: @escaping (Bool) -> Void)
    /// key=value settings text; unknown keys are dropped, values are clamped.
    func setConfig(_ text: String, reply: @escaping (Bool) -> Void)
    /// Gives back everything the service changed and removes its state and log.
    /// Replies an empty string on success, else an error message.
    func uninstall(reply: @escaping (String) -> Void)
    func version(reply: @escaping (String) -> Void)
}
