// XPC client for the root service. Every call is asynchronous and answers on the main queue.
import Foundation

enum ServiceClient {
    private static var connection: NSXPCConnection?

    private static func proxy(_ failed: @escaping () -> Void) -> AgentAwakeXPC? {
        if connection == nil {
            let c = NSXPCConnection(machServiceName: ServiceID.label, options: .privileged)
            c.remoteObjectInterface = NSXPCInterface(with: AgentAwakeXPC.self)
            c.invalidationHandler = { DispatchQueue.main.async { connection = nil } }
            c.resume()
            connection = c
        }
        return connection?.remoteObjectProxyWithErrorHandler { _ in DispatchQueue.main.async(execute: failed) } as? AgentAwakeXPC
    }

    static func setMode(_ mode: String, done: ((Bool) -> Void)? = nil) {
        proxy { done?(false) }?.setMode(mode) { ok in DispatchQueue.main.async { done?(ok) } }
    }

    static func setConfig(_ text: String, done: ((Bool) -> Void)? = nil) {
        proxy { done?(false) }?.setConfig(text) { ok in DispatchQueue.main.async { done?(ok) } }
    }

    /// "" on success, an error message, or nil when the service did not answer.
    static func uninstall(done: @escaping (String?) -> Void) {
        proxy { done(nil) }?.uninstall { r in DispatchQueue.main.async { done(r) } }
    }
}
