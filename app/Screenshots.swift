// Hidden mode for docs: `AgentAwake --screenshots <dir> [--lang en|ru]` renders the
// popover (awake and asleep) and every settings tab offscreen, light and dark, at 2x. Needs no screen-recording
// permission because nothing is captured from the screen.
import AppKit
import SwiftUI

enum Screenshots {
    /// true while rendering: screenshots show the app as installed in /Applications.
    static var active = false

    static func demoStatus(awake: Bool) -> Status {
        var kv = ["mode": "auto", "version": Services.appVersion, "build": Services.appBuild,
                  "updated": String(Int(Date().timeIntervalSince1970)), "thermal": "nominal",
                  "owner": "ours", "seen": "Claude,Codex", "display": "internal"]
        if awake {
            kv.merge(["state": "on", "reason": "working:Claude", "source": "BAT", "battery": "82", "lid": "closed"]) { $1 }
        } else {
            kv.merge(["state": "off", "reason": "idle", "source": "AC", "battery": "100", "lid": "open"]) { $1 }
        }
        return Status(kv: kv)
    }

    /// Recommended settings, whatever the local config says.
    static func demoSettings() -> Settings {
        let s = Settings()
        s.batteryFloor = Defaults.batteryFloor; s.thermalProtect = Defaults.thermalProtect
        s.acOnly = Defaults.acOnly; s.grace = Defaults.grace; s.maxHours = Defaults.maxHours
        s.agentCodex = true; s.agentClaude = true; s.agentOpenCode = true; s.agentKilo = true
        s.keepDisplay = Defaults.keepDisplay; s.lowPowerLid = Defaults.lowPowerLid
        s.notifications = Defaults.notifications; s.language = L10n.language
        return s
    }

    static func demoUI(tab: Int = 0) -> UIState {
        let ui = UIState()
        ui.tab = tab; ui.lockImmediate = true; ui.agents = .demo; ui.login = true
        return ui
    }

    static func render(to dir: String) {
        active = true
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let title = "Agent Awake · " + L10n.t("menu.settings").replacingOccurrences(of: "…", with: "")
        for (appearance, suffix) in [(NSAppearance.Name.aqua, "light"), (.darkAqua, "dark")] {
            for (name, awake) in [("popover", true), ("popover-sleep", false)] {
                let view = PopoverFrame {
                    PopoverView(store: Store(demo: demoStatus(awake: awake)), ui: demoUI(), s: demoSettings(), actions: PopoverActions())
                }
                snap(view, appearance, "\(dir)/\(name)-\(suffix).png")
            }
            for (tab, name) in ["general", "agents", "safety", "about"].enumerated() {
                let view = WindowFrame(title: title) {
                    SettingsView(s: demoSettings(), ui: demoUI(tab: tab), store: Store(demo: demoStatus(awake: true)))
                }
                snap(view, appearance, "\(dir)/settings-\(name)-\(suffix).png")
            }
        }
    }

    /// Lays the view out in an offscreen window and caches its pixels at 2x.
    private static func snap<V: View>(_ view: V, _ appearance: NSAppearance.Name, _ path: String) {
        let host = NSHostingView(rootView: view.environment(\.controlActiveState, .key))
        host.frame = NSRect(origin: .zero, size: host.fittingSize)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.appearance = NSAppearance(named: appearance)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        host.frame = NSRect(origin: .zero, size: host.fittingSize)
        window.setContentSize(host.frame.size)
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        print(path)
    }
}

/// Draws a popover-like panel (no arrow) around the popover content for screenshots.
struct PopoverFrame<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        content
            .background(Theme.ground)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.primary.opacity(0.12)))
            .shadow(color: .black.opacity(0.28), radius: 18, y: 8)
            .padding(36)
    }
}

/// Draws a macOS-like window around a view for documentation screenshots.
struct WindowFrame<Content: View>: View {
    static var margin: CGFloat { 36 }
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                HStack(spacing: 8) {
                    Circle().fill(Color(red: 1.0, green: 0.37, blue: 0.34))
                    Circle().fill(Color(red: 1.0, green: 0.74, blue: 0.18))
                    Circle().fill(Color(red: 0.16, green: 0.79, blue: 0.25))
                    Spacer()
                }
                .frame(height: 12).padding(.leading, 12)
                Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)
            }
            .frame(height: 28)
            .frame(maxWidth: .infinity)
            .background(Theme.ground)
            content
        }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.12)))
        .shadow(color: .black.opacity(0.28), radius: 18, y: 8)
        .padding(Self.margin)
    }
}
