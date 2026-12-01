// Hidden mode for docs: `AgentAwake --screenshots <dir>` renders every settings
// tab offscreen (light and dark) into PNG files at 2x. Needs no screen-recording
// permission because nothing is captured from the screen.
import AppKit
import SwiftUI

enum Screenshots {
    /// true while rendering: screenshots show the app as installed in /Applications.
    static var active = false

    static func render(to dir: String) {
        active = true
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let names = ["general", "agents", "safety", "about"]
        for (appearanceName, suffix) in [(NSAppearance.Name.aqua, "light"), (.darkAqua, "dark")] {
            for (tab, name) in names.enumerated() {
                let ui = UIState(); ui.tab = tab
                let view = WindowFrame(title: "Agent Awake · " + L10n.t("menu.settings").replacingOccurrences(of: "…", with: "")) {
                    SettingsView(s: Settings(), ui: ui)
                }
                .environment(\.controlActiveState, .key)
                let host = NSHostingView(rootView: view)
                host.frame = NSRect(x: 0, y: 0, width: 600 + 2 * WindowFrame<EmptyView>.margin,
                                    height: 500 + 28 + 2 * WindowFrame<EmptyView>.margin)
                let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
                window.isOpaque = false
                window.backgroundColor = .clear
                window.appearance = NSAppearance(named: appearanceName)
                window.contentView = host
                host.layoutSubtreeIfNeeded()
                RunLoop.current.run(until: Date().addingTimeInterval(0.3))
                guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { continue }
                host.cacheDisplay(in: host.bounds, to: rep)
                let path = "\(dir)/settings-\(name)-\(suffix).png"
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
                print(path)
            }
        }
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
            .background(Color(nsColor: .windowBackgroundColor))
            content
        }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.12)))
        .shadow(color: .black.opacity(0.28), radius: 18, y: 8)
        .padding(Self.margin)
    }
}
