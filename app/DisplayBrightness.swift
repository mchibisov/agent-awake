// Runs in the graphical login session. The app holds the other end of stdin;
// EOF lets the helper restore brightness even after SIGKILL of the app.
import CoreGraphics
import Darwin
import Foundation
import IOKit

final class DisplayBrightness {
    private typealias GetBrightness = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias SetBrightness = @convention(c) (CGDirectDisplayID, Float) -> Int32

    private let getBrightness: GetBrightness
    private let setBrightness: SetBrightness
    private let journal = URL(fileURLWithPath: Paths.userDir).appendingPathComponent("display-brightness")
    private var original: Float?

    private init?(framework: UnsafeMutableRawPointer) {
        guard let get = dlsym(framework, "DisplayServicesGetBrightness"),
              let set = dlsym(framework, "DisplayServicesSetBrightness") else { return nil }
        getBrightness = unsafeBitCast(get, to: GetBrightness.self)
        setBrightness = unsafeBitCast(set, to: SetBrightness.self)
        if let text = try? String(contentsOf: journal, encoding: .utf8),
           let value = Float(text), (0...1).contains(value) { original = value }
    }

    private func builtInDisplay() -> CGDirectDisplayID? {
        var displays = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(UInt32(displays.count), &displays, &count) == .success else { return nil }
        return displays.prefix(Int(count)).first { CGDisplayIsBuiltin($0) != 0 }
    }

    private func lidIsClosed() -> Bool {
        let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard root != 0 else { return false }
        defer { IOObjectRelease(root) }
        return IORegistryEntryCreateCFProperty(root, "AppleClamshellState" as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? Bool == true
    }

    private func dim() {
        guard original == nil, let display = builtInDisplay() else { return }
        var brightness: Float = 0
        guard getBrightness(display, &brightness) == 0, brightness > 0, brightness <= 1 else { return }
        do {
            try String(brightness).write(to: journal, atomically: true, encoding: .utf8)
        } catch { return }
        original = brightness
        if setBrightness(display, 0) != 0 { restore() }
    }

    private func restore() {
        guard let original, let display = builtInDisplay(), setBrightness(display, original) == 0 else { return }
        do {
            try FileManager.default.removeItem(at: journal)
            self.original = nil
        } catch {
            // Keep the record and retry cleanup on the next poll.
        }
    }

    static func launch() -> FileHandle? {
        guard let executable = Bundle.main.executableURL else { return nil }
        let pipe = Pipe()
        let process = Process()
        process.executableURL = executable
        process.arguments = ["--display-brightness-helper"]
        process.standardInput = pipe
        do {
            try process.run()
            return pipe.fileHandleForWriting
        } catch { return nil }
    }

    static func run() {
        try? FileManager.default.createDirectory(atPath: Paths.userDir, withIntermediateDirectories: true)
        let lock = open(Paths.userDir + "/display-brightness.lock", O_CREAT | O_RDWR, 0o600)
        guard lock >= 0 else { return }
        defer { close(lock) }

        guard let framework = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LOCAL | RTLD_LAZY)
        else { return }
        defer { dlclose(framework) }

        let q = DispatchQueue(label: "agent-awake.display")
        let timer = DispatchSource.makeTimerSource(queue: q)
        let parent = DispatchSource.makeReadSource(fileDescriptor: STDIN_FILENO, queue: q)
        var brightness: DisplayBrightness?
        var stopping = false
        let stop = {
            stopping = true
            guard let brightness else { exit(0) }
            brightness.restore()
            if brightness.original == nil { exit(0) }
        }
        parent.setEventHandler {
            parent.cancel()
            stop()
        }
        let term = DispatchSource.makeSignalSource(signal: SIGTERM, queue: q)
        signal(SIGTERM, SIG_IGN)
        term.setEventHandler(handler: stop)

        timer.schedule(deadline: .now(), repeating: .milliseconds(500), leeway: .milliseconds(100))
        timer.setEventHandler {
            if stopping { stop(); return }
            if brightness == nil {
                guard flock(lock, LOCK_EX | LOCK_NB) == 0 else { return }
                guard let acquired = DisplayBrightness(framework: framework) else { exit(1) }
                acquired.restore()
                brightness = acquired
            }
            guard let brightness else { return }
            let status = Status.read()
            if !status.isStale && status.kv["dim_display"] == "1" && brightness.lidIsClosed() {
                brightness.dim()
            } else {
                brightness.restore()
            }
        }
        parent.resume()
        term.resume()
        timer.resume()
        withExtendedLifetime((parent, term, timer)) { dispatchMain() }
    }
}
