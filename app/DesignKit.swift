// Shared look for the popover and the settings window: colors, Card, Row, Pill,
// Banner, the segmented control and the switch. Pure SwiftUI on purpose: no AppKit
// controls where a screenshot needs them, no @State (its macro needs Xcode).
import AppKit
import SwiftUI

enum Theme {
    private static func dynamic(light: NSColor, dark: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { a in
            a.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
        })
    }
    private static func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat(hex >> 16 & 0xff) / 255, green: CGFloat(hex >> 8 & 0xff) / 255,
                blue: CGFloat(hex & 0xff) / 255, alpha: alpha)
    }

    /// The lid-gap light: only for "the Mac is kept awake right now". Darker in light
    /// mode so the glyph keeps 3:1 against a white card.
    static let amber = dynamic(light: rgb(0xB36B00), dark: rgb(0xFFB547))
    static let warning = dynamic(light: rgb(0xB85C00), dark: rgb(0xFF9F0A))
    static let danger = dynamic(light: rgb(0xC9271E), dark: rgb(0xFF6961))
    static let success = dynamic(light: rgb(0x1E7F3A), dark: rgb(0x32D74B))
    /// Cards: white in light mode (secondary text keeps 4.5:1), a 6% lift in dark mode.
    static let card = dynamic(light: .white, dark: rgb(0xFFFFFF, 0.06))
    static let popoverCard = dynamic(light: rgb(0xFFFFFF, 0.48), dark: rgb(0xFFFFFF, 0.06))
    static let hairline = dynamic(light: rgb(0x000000, 0.08), dark: rgb(0xFFFFFF, 0.08))
    /// Ground of the settings window and the screenshot popover: cards sit one step above it.
    static let ground = dynamic(light: rgb(0xF0F0F3), dark: rgb(0x242426))
    static let track = dynamic(light: rgb(0x000000, 0.07), dark: rgb(0xFFFFFF, 0.09))
}

/// Rounded group, radius 12. Rows inside draw their own padding and separators.
struct Card<Content: View>: View {
    var padded = false
    var fill = Theme.card
    @ViewBuilder let content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: padded ? 8 : 0) { content }
            .padding(padded ? 12 : 0)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(fill))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.hairline))
    }
}

/// Section caption above a card. Sentence case: tracked uppercase reads as shouting.
struct SectionTitle: View {
    let text: String
    var body: some View {
        Text(text).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
            .padding(.leading, 4).padding(.bottom, -2)
            .accessibilityAddTraits(.isHeader)
    }
}

struct RowRecommendation {
    let value: String
    let visible: Bool
}

/// Keep space for the recommendation even when hidden, so the controls stay put.
struct Row<Control: View>: View {
    let title: String
    var hint: String? = nil
    var alternateHint: String? = nil
    var recommended: RowRecommendation? = nil
    var last = false
    var status: Pill? = nil
    @ViewBuilder let control: Control

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(title).font(.system(size: 13))
                        if let status = status { status }
                    }
                    if let hint = hint {
                        ZStack(alignment: .topLeading) {
                            if let alternateHint {
                                Text(alternateHint).hidden().accessibilityHidden(true)
                            }
                            Text(hint)
                        }
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .trailing, spacing: 3) {
                    control
                    if let r = recommended {
                        Text(L10n.f("settings.recommended", r.value)).font(.system(size: 10)).foregroundStyle(.secondary)
                            .opacity(r.visible ? 1 : 0)
                            .accessibilityHidden(!r.visible)
                    }
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            if !last { Divider().padding(.leading, 12) }
        }
    }
}

/// A row that opens something (link, window): title, optional icon, chevron.
struct LinkRow: View {
    @Environment(\.isEnabled) private var isEnabled
    let icon: String
    let title: String
    var hint: String? = nil
    var last = false
    var external = false
    let action: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Button(action: action) {
                HStack(spacing: 10) {
                    Image(systemName: icon).font(.system(size: 13)).foregroundStyle(.secondary).frame(width: 18)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).font(.system(size: 13))
                        if let hint = hint { Text(hint).font(.system(size: 11)).foregroundStyle(.secondary) }
                    }
                    Spacer(minLength: 8)
                    if isEnabled {
                        Image(systemName: external ? "arrow.up.right" : "chevron.right")
                            .font(.system(size: 11, weight: .semibold)).foregroundStyle(.tertiary)
                            .accessibilityHidden(true)
                    }
                }
                .padding(.horizontal, 12).padding(.vertical, 9)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(external ? L10n.t("a11y.opens_browser") : "")
            if !last { Divider().padding(.leading, 40) }
        }
    }
}

/// Small status label: a colored dot and text on a light tint of the same color.
struct Pill: View {
    let text: String
    let color: Color
    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 6, height: 6).accessibilityHidden(true)
            Text(text).font(.system(size: 11, weight: .medium)).foregroundStyle(.primary)
        }
        .padding(.horizontal, 7).padding(.vertical, 2)
        .background(Capsule().fill(color.opacity(0.14)))
        .accessibilityElement(children: .combine)
    }
}

/// Inline notice with the fix next to it. The color says how urgent it is.
struct Banner: View {
    let icon: String
    let text: String
    let color: Color
    var button: String? = nil
    var action: () -> Void = {}
    var secondary: (String, () -> Void)? = nil

    var body: some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: icon).font(.system(size: 13, weight: .semibold)).foregroundStyle(color)
                .frame(width: 16).padding(.top, 1).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 8) {
                Text(text).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                if button != nil || secondary != nil {
                    HStack(spacing: 8) {
                        if let b = button { Button(b, action: action).controlSize(.small) }
                        if let s = secondary { Button(s.0, action: s.1).controlSize(.small) }
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(color.opacity(0.12)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(color.opacity(0.22)))
        .accessibilityElement(children: .contain)
    }
}

/// Segmented control drawn in SwiftUI: same look in the popover, the window and
/// screenshots. The selected segment takes the system accent color.
struct Segmented: View {
    struct Item { let tag: String; let title: String }
    let items: [Item]
    let selected: String
    var label: String = ""
    let onSelect: (String) -> Void

    var body: some View {
        HStack(spacing: 2) {
            ForEach(items, id: \.tag) { item in
                let on = item.tag == selected
                Button { if !on { onSelect(item.tag) } } label: {
                    Text(item.title)
                        .font(.system(size: 12, weight: on ? .semibold : .medium))
                        .lineLimit(1).minimumScaleFactor(0.85)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5)
                        .foregroundStyle(on ? Color.white : Color.primary.opacity(0.82))
                        .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(on ? Color.accentColor : Color.clear)
                            .shadow(color: .black.opacity(on ? 0.12 : 0), radius: 1, y: 0.5))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.track))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }
}

/// A switch drawn in SwiftUI, so it keeps the accent color in screenshots too
/// (the AppKit switch turns gray whenever its window is not key).
struct PillToggle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View { PillSwitch(configuration: configuration) }
}

struct PillSwitch: View {
    let configuration: ToggleStyleConfiguration
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button { configuration.isOn.toggle() } label: {
            ZStack(alignment: configuration.isOn ? .trailing : .leading) {
                Capsule().fill(enabled && configuration.isOn ? Color.accentColor : Color.primary.opacity(enabled ? 0.16 : 0.12))
                Circle().fill(.white.opacity(enabled ? 1 : 0.8))
                    .shadow(color: .black.opacity(enabled ? 0.25 : 0.18), radius: 1, y: 0.5).padding(2)
            }
            .frame(width: 32, height: 19)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: configuration.isOn)
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }
}

/// Status circle of the popover header: a tinted disc with the state glyph.
struct StatusDisc: View {
    let symbol: String
    let color: Color
    var body: some View {
        ZStack {
            Circle().fill(color.opacity(0.16))
            Image(systemName: symbol).font(.system(size: 18, weight: .semibold)).foregroundStyle(color)
        }
        .frame(width: 40, height: 40)
        .accessibilityHidden(true)
    }
}
