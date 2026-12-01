// Settings window: General, Agents, Safety, About.
// Layout follows System Settings: a segmented switcher on top, rows grouped in
// rounded cards, title and hint on the left, the control and its recommended
// value on the right. No `Form`: on macOS it re-flows rows into two columns.
import SwiftUI

enum ServiceInstallState {
    case idle, registering, retrying, waiting(since: Date), timedOut(since: Date)

    var inProgress: Bool {
        switch self {
        case .registering, .retrying, .waiting: return true
        default: return false
        }
    }

    var showsWaiting: Bool { waitingKey != nil }

    var waitingKey: String? {
        switch self {
        case .registering: return "about.service.registering"
        case .retrying: return "about.service.retrying"
        case .waiting where !Services.serviceNeedsApproval: return "about.service.starting"
        default: return nil
        }
    }

    func needsRecovery(_ status: Status) -> Bool {
        if case .timedOut = self { return true }
        return !inProgress && Services.serviceInstalled && status.isStale
    }
}

/// UI-only state. A class instead of @State, because the @State macro needs
/// Xcode's macro plugin and the app must build with Command Line Tools alone.
final class UIState: ObservableObject {
    @Published var tab = 0
    @Published var refresh = 0
    @Published var login = Services.launchAtLogin
    @Published var confirmUninstall = false
    @Published var showMenuBarIcons = false
    @Published var serviceInstall = ServiceInstallState.idle
    @Published var actionText = ""
    @Published var reportText = ""
    @Published var agentText = ""
    /// macOS asks for the password right after the display sleeps (nil = unknown).
    @Published var lockImmediate: Bool?
    /// A newer signed update, if a check found one.
    @Published var update: UpdateManifest?
    @Published var updateText = ""
    @Published var updateBusy = false
    /// Install as soon as the service stops keeping the Mac awake.
    @Published var updateWaitsForIdle = false
    /// After an update: explain how to allow the service again in Login Items.
    @Published var upgradeHint = false
    @Published var autoUpdate = true { didSet { Updater.autoCheck = autoUpdate } }
    var checkUpdates: () -> Void = {}
    var installUpdate: () -> Void = {}
}

struct SettingsView: View {
    @ObservedObject var s: Settings
    @ObservedObject var ui: UIState
    var installService: () -> Void = {}

    var body: some View {
        let _ = ui.refresh
        VStack(spacing: 0) {
            Picker("", selection: $ui.tab) {
                Text(L10n.t("tab.general")).tag(0)
                Text(L10n.t("tab.agents")).tag(1)
                Text(L10n.t("tab.safety")).tag(2)
                Text(L10n.t("tab.about")).tag(3)
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            .padding(.top, 14).padding(.bottom, 12)

            Group {
                switch ui.tab {
                case 1: AgentsTab(s: s, ui: ui)
                case 2: SafetyTab(s: s)
                case 3: AboutTab(ui: ui, installService: installService)
                default: GeneralTab(s: s, ui: ui)
                }
            }
            .padding(.horizontal, 20)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

            Divider()
            HStack {
                Button(L10n.t("settings.restore")) {
                    s.restoreDefaults(); Services.setLaunchAtLogin(Defaults.launchAtLogin)
                    ui.login = Services.launchAtLogin; ui.refresh += 1
                }
                Spacer()
                if s.saved {
                    Text(L10n.t("settings.autosave")).font(.caption).foregroundStyle(.secondary)
                } else {
                    Label(L10n.t("error.save"), systemImage: "exclamationmark.triangle.fill")
                        .font(.caption).foregroundStyle(.orange)
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
        }
        .frame(width: 600, height: 540)
        .background(Color(nsColor: .windowBackgroundColor))
        .id(s.language)  // re-render all strings when the language changes
    }
}

/// Small gray caption above a card, like System Settings section titles.
struct SectionTitle: View {
    let text: String
    var body: some View {
        Text(text).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            .padding(.leading, 4).padding(.bottom, -4)
    }
}

/// Rounded group of rows with separators, like a System Settings section.
struct Card<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        VStack(spacing: 0) { content }
            .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .controlBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color(nsColor: .separatorColor)))
    }
}

/// One settings row: title and hint on the left, control and "Recommended" on the right.
struct Row<Control: View>: View {
    let title: String
    var hint: String? = nil
    let recommended: String
    var last = false
    /// Optional state line under the hint: text with a colored dot.
    var status: (String, Color)? = nil
    @ViewBuilder let control: Control

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                    if let hint = hint {
                        Text(hint).font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let status = status {
                        HStack(spacing: 5) {
                            Circle().fill(status.1).frame(width: 6, height: 6)
                            Text(status.0).font(.caption).foregroundStyle(status.1 == .secondary ? .secondary : .primary)
                        }
                        .padding(.top, 1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .trailing, spacing: 3) {
                    control
                    Text(L10n.f("settings.recommended", recommended))
                        .font(.caption2).foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            if !last { Divider().padding(.leading, 14) }
        }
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

    var body: some View {
        Button { configuration.isOn.toggle() } label: {
            ZStack(alignment: configuration.isOn ? .trailing : .leading) {
                Capsule().fill(configuration.isOn ? Color.accentColor : Color.primary.opacity(0.15))
                Circle().fill(.white).shadow(color: .black.opacity(0.25), radius: 1, y: 0.5).padding(2)
            }
            .frame(width: 34, height: 20)
            .opacity(enabled ? 1 : 0.4)
            .animation(.easeOut(duration: 0.15), value: configuration.isOn)
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }
}

func onOff(_ v: Bool) -> String { L10n.t(v ? "value.on" : "value.off") }

struct GeneralTab: View {
    @ObservedObject var s: Settings
    @ObservedObject var ui: UIState

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Card {
                Row(title: L10n.t("settings.language"), recommended: L10n.t("lang.system")) {
                    Picker("", selection: $s.language) {
                        Text(L10n.t("lang.system")).tag("system")
                        Text("Русский").tag("ru")
                        Text("English").tag("en")
                    }.labelsHidden().fixedSize()
                }
                Row(title: L10n.t("settings.login"), hint: Services.inApplications ? nil : L10n.t("settings.login.move"),
                    recommended: onOff(Defaults.launchAtLogin)) {
                    Toggle(L10n.t("settings.login"), isOn: $ui.login).labelsHidden().toggleStyle(PillToggle())
                        .disabled(!Services.inApplications && !ui.login)
                        .onChange(of: ui.login) { _, v in Services.setLaunchAtLogin(v); ui.login = Services.launchAtLogin }
                }
                Row(title: L10n.t("settings.notifications"), hint: L10n.t("settings.notifications.hint"),
                    recommended: onOff(Defaults.notifications), last: true) {
                    Toggle(L10n.t("settings.notifications"), isOn: $s.notifications).labelsHidden().toggleStyle(PillToggle())
                        .onChange(of: s.notifications) { _, v in if v { Services.requestNotificationPermission() } }
                }
            }
            SectionTitle(text: L10n.t("section.lid"))
            Card {
                Row(title: L10n.t("settings.keepdisplay"), hint: lockHint, recommended: onOff(Defaults.keepDisplay)) {
                    Toggle(L10n.t("settings.keepdisplay"), isOn: $s.keepDisplay).labelsHidden().toggleStyle(PillToggle())
                }
                if !s.keepDisplay && ui.lockImmediate == false {
                    HStack(spacing: 10) {
                        Image(systemName: "lock.open.fill").foregroundStyle(.orange)
                        Text(L10n.t("lock.warning")).font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Button(L10n.t("lock.open_settings")) { Services.openLockSettings() }.controlSize(.small)
                    }
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    Divider().padding(.leading, 14)
                }
                Row(title: L10n.t("settings.lowpower"), hint: L10n.t("settings.lowpower.hint"),
                    recommended: onOff(Defaults.lowPowerLid), last: true) {
                    Toggle(L10n.t("settings.lowpower"), isOn: $s.lowPowerLid).labelsHidden().toggleStyle(PillToggle())
                }
            }
        }
        .onChange(of: s.language) { _, _ in s.save() }
        .onChange(of: s.notifications) { _, _ in s.save() }
        .onChange(of: s.keepDisplay) { _, _ in s.save() }
        .onChange(of: s.lowPowerLid) { _, _ in s.save() }
        .onAppear { ui.login = Services.launchAtLogin }
    }

    var lockHint: String { L10n.t(s.keepDisplay ? "settings.keepdisplay.on" : "settings.keepdisplay.off") }
}

/// State of one agent's integration, shown on the Agents tab.
enum AgentSetup {
    case notFound, needsSetup, unconfirmed, restart, ready

    var text: String {
        switch self {
        case .notFound: return L10n.t("agents.state.not_found")
        case .needsSetup: return L10n.t("agents.state.setup")
        case .unconfirmed: return L10n.t("agents.state.unconfirmed")
        case .restart: return L10n.t("agents.state.restart")
        case .ready: return L10n.t("agents.state.ready")
        }
    }
    var color: Color {
        switch self {
        case .ready: return .green
        case .notFound: return .secondary
        default: return .orange
        }
    }
}

struct AgentsTab: View {
    @ObservedObject var s: Settings
    @ObservedObject var ui: UIState

    var body: some View {
        let st = Status.read()
        let codex = codexState, claude = claudeState(st), opencode = opencodeState, kilo = kiloState
        VStack(alignment: .leading, spacing: 12) {
            Card {
                agentRow("Codex", L10n.t("agents.codex.where"), codex, value: $s.agentCodex,
                         action: codex == .needsSetup ? (L10n.t("agents.setup"), {
                             ui.agentText = Services.configureCodex() ? L10n.t("agents.codex.done") : L10n.t("agents.codex.failed")
                             ui.refresh += 1
                         }) : nil)
                agentRow("Claude Code", L10n.t("agents.claude.where"), claude, value: $s.agentClaude,
                         action: claude == .unconfirmed ? (L10n.t("agents.claude.open"), {
                             Services.openClaude(); ui.agentText = L10n.t("agents.claude.how")
                         }) : nil)
                agentRow("OpenCode", L10n.t("agents.opencode.where"), opencode, value: $s.agentOpenCode,
                         action: opencode == .needsSetup ? (L10n.t(Services.opencodePluginInstalled ? "agents.opencode.update" : "agents.opencode.install"), {
                             ui.agentText = Services.installOpenCodePlugin() ? L10n.t("agents.opencode.done") : L10n.t("agents.opencode.failed")
                             ui.refresh += 1
                         }) : nil)
                agentRow("Kilo", L10n.t("agents.kilo.where"), kilo, value: $s.agentKilo, last: true,
                         action: kilo == .needsSetup ? (L10n.t(Services.kiloPluginInstalled ? "agents.opencode.update" : "agents.opencode.install"), {
                             ui.agentText = Services.installKiloPlugin() ? L10n.t("agents.kilo.done") : L10n.t("agents.kilo.failed")
                             ui.refresh += 1
                         }) : nil)
            }
            if !ui.agentText.isEmpty {
                Text(ui.agentText).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4)
            }
            SectionTitle(text: L10n.t("agents.support"))
            Card { SupportMatrix() }
            Text(L10n.t("agents.how")).font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4)
        }
        .onChange(of: s.agentCodex) { _, _ in s.save() }
        .onChange(of: s.agentClaude) { _, _ in s.save() }
        .onChange(of: s.agentOpenCode) { _, _ in s.save() }
        .onChange(of: s.agentKilo) { _, _ in s.save() }
    }

    /// One agent: name, where it works and its setup state; a setup button; the
    /// switch, which stays off and disabled until the agent is set up.
    func agentRow(_ name: String, _ hint: String, _ state: AgentSetup, value: Binding<Bool>, last: Bool = false,
                  action: (String, () -> Void)?) -> some View {
        let usable = state == .ready || state == .unconfirmed || state == .restart
        let shown = Binding(get: { usable && value.wrappedValue }, set: { value.wrappedValue = $0 })
        return Row(title: name, hint: hint, recommended: onOff(true), last: last, status: (state.text, state.color)) {
            HStack(spacing: 10) {
                if let action = action {
                    Button(action.0, action: action.1).controlSize(.small)
                }
                Toggle(name, isOn: shown).labelsHidden().toggleStyle(PillToggle()).disabled(!usable)
            }
        }
    }

    var codexState: AgentSetup {
        if !Services.codexInstalled { return .notFound }
        return Services.codexConfigured ? .ready : .needsSetup
    }

    func claudeState(_ st: Status) -> AgentSetup {
        if !Services.claudeInstalled { return .notFound }
        return Services.claudeConfirmed(st) ? .ready : .unconfirmed
    }

    var opencodeState: AgentSetup {
        if !Services.opencodeInstalled { return .notFound }
        if !Services.opencodePluginInstalled || !Services.opencodePluginCurrent { return .needsSetup }
        return Services.opencodePluginLoaded ? .ready : .restart
    }

    var kiloState: AgentSetup {
        if !Services.kiloInstalled { return .notFound }
        if !Services.kiloPluginInstalled || !Services.kiloPluginCurrent { return .needsSetup }
        return Services.kiloPluginLoaded ? .ready : .restart
    }
}

/// Where each agent is supported: desktop app, terminal, editor extension (beta).
struct SupportMatrix: View {
    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 7) {
            GridRow {
                Text("")
                ForEach(["agents.col.desktop", "agents.col.cli", "agents.col.ide"], id: \.self) {
                    Text(L10n.t($0)).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        .gridColumnAlignment(.center)
                }
            }
            ForEach(["Codex", "Claude Code", "OpenCode", "Kilo"], id: \.self) { name in
                GridRow {
                    Text(name).font(.callout)
                    mark(true); mark(true)
                    if name == "OpenCode" || name == "Kilo" { Image(systemName: "minus").foregroundStyle(.tertiary).accessibilityLabel(L10n.t("agents.state.not_found")) } else { beta }
                }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    func mark(_ on: Bool) -> some View {
        Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityLabel(L10n.t("agents.supported"))
    }

    var beta: some View {
        Text(L10n.t("agents.beta")).font(.caption2.weight(.semibold)).foregroundStyle(.orange)
            .padding(.horizontal, 6).padding(.vertical, 1)
            .background(Capsule().strokeBorder(Color.orange.opacity(0.6)))
    }
}

struct SafetyTab: View {
    @ObservedObject var s: Settings

    var body: some View {
        Card {
            Row(title: L10n.t("settings.floor"), hint: L10n.t("settings.floor.hint"), recommended: "\(Defaults.batteryFloor)%") {
                Stepper(value: $s.batteryFloor, in: 0...50, step: 5) {
                    Text(s.batteryFloor == 0 ? L10n.t("settings.floor.none") : "\(s.batteryFloor)%")
                        .monospacedDigit().frame(minWidth: 36, alignment: .trailing)
                }.fixedSize()
            }
            Row(title: L10n.t("settings.thermal"), hint: L10n.t("settings.thermal.hint"), recommended: onOff(Defaults.thermalProtect)) {
                Toggle(L10n.t("settings.thermal"), isOn: $s.thermalProtect).labelsHidden().toggleStyle(PillToggle())
            }
            Row(title: L10n.t("settings.aconly"), hint: L10n.t("settings.aconly.hint"), recommended: onOff(Defaults.acOnly)) {
                Toggle(L10n.t("settings.aconly"), isOn: $s.acOnly).labelsHidden().toggleStyle(PillToggle())
            }
            Row(title: L10n.t("settings.grace"), hint: L10n.t("settings.grace.hint"), recommended: L10n.f("unit.sec", Defaults.grace)) {
                Stepper(value: $s.grace, in: 30...300, step: 30) {
                    Text(L10n.f("unit.sec", s.grace)).monospacedDigit().frame(minWidth: 44, alignment: .trailing)
                }.fixedSize()
            }
            Row(title: L10n.t("settings.maxhours"), hint: L10n.t("settings.maxhours.hint"),
                recommended: L10n.f("unit.hours", Defaults.maxHours), last: true) {
                HoursField(hours: $s.maxHours)
            }
        }
        .onChange(of: s.batteryFloor) { _, _ in s.save() }
        .onChange(of: s.thermalProtect) { _, _ in s.save() }
        .onChange(of: s.acOnly) { _, _ in s.save() }
        .onChange(of: s.grace) { _, _ in s.save() }
        .onChange(of: s.maxHours) { _, _ in s.save() }
    }
}

/// Max awake time: type any whole number of hours (0 = off) or use the arrows.
struct HoursField: View {
    @Binding var hours: Int

    var body: some View {
        HStack(spacing: 4) {
            if hours == 0 {
                Text(L10n.t("value.off")).monospacedDigit()
            } else {
                TextField("", value: $hours, format: .number)
                    .textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing).monospacedDigit()
                    .frame(width: 44)
                    .accessibilityLabel(L10n.t("settings.maxhours"))
                Text(L10n.t("unit.hours.short"))
            }
            Stepper("", value: $hours, in: 0...Defaults.maxHoursLimit, step: 1).labelsHidden()
        }
        .fixedSize()
        .onChange(of: hours) { _, v in
            let c = min(Defaults.maxHoursLimit, max(0, v))
            if c != v { hours = c }
        }
    }
}

struct AboutTab: View {
    @ObservedObject var ui: UIState
    let installService: () -> Void

    var body: some View {
        let st = Status.read()
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                Image(nsImage: NSImage(named: "Logo") ?? NSApp.applicationIconImage).resizable().frame(width: 72, height: 72)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Agent Awake").font(.title2.bold())
                    Text(L10n.f("about.version", Services.appVersion)).foregroundStyle(.secondary)
                    Text(L10n.t("about.tagline")).font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Card {
                HStack {
                    Text(L10n.t("about.service"))
                    Spacer()
                    serviceState(st)
                    if Services.serviceNeedsApproval && !ui.serviceInstall.showsWaiting {
                        Button(L10n.t("about.open_login_items")) { Services.openLoginItems() }.controlSize(.small)
                    } else if !ui.serviceInstall.inProgress {
                        Button(L10n.t(Services.serviceInstalled ? "about.reinstall" : "about.install"),
                               action: installService).controlSize(.small)
                    }
                }
                .padding(.horizontal, 14).padding(.vertical, 10)
                Divider().padding(.leading, 14)
                HStack {
                    Text(L10n.t("about.updates"))
                    Spacer()
                    if ui.updateBusy { ProgressView().controlSize(.small) }
                    if let u = ui.update {
                        Button(L10n.f("menu.update.install", u.version)) { ui.installUpdate() }
                            .controlSize(.small).disabled(ui.updateBusy)
                    } else {
                        Button(L10n.t("about.update")) { ui.checkUpdates() }.controlSize(.small).disabled(ui.updateBusy)
                    }
                }
                .padding(.horizontal, 14).padding(.vertical, 10)
                Divider().padding(.leading, 14)
                HStack {
                    Text(L10n.t("about.update.auto"))
                    Spacer()
                    Toggle(L10n.t("about.update.auto"), isOn: $ui.autoUpdate).labelsHidden().toggleStyle(PillToggle())
                }
                .padding(.horizontal, 14).padding(.vertical, 10)
                if !ui.updateText.isEmpty || ui.update != nil {
                    Divider().padding(.leading, 14)
                    VStack(alignment: .leading, spacing: 4) {
                        if !ui.updateText.isEmpty { Text(ui.updateText).font(.callout) }
                        if let u = ui.update, !u.notesText.isEmpty {
                            Text(L10n.t("about.update.notes")).font(.caption.bold()).foregroundStyle(.secondary)
                            Text(u.notesText).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                }
            }
            if ui.upgradeHint {
                VStack(alignment: .leading, spacing: 6) {
                    Label(L10n.t("update.service.title"), systemImage: "arrow.triangle.2.circlepath.circle.fill")
                        .foregroundStyle(.orange).font(.callout.bold())
                    Text(L10n.t("update.service.text")).font(.caption).fixedSize(horizontal: false, vertical: true)
                    Button(L10n.t("about.open_login_items")) { Services.openLoginItems() }.controlSize(.small)
                }
            }
            if !ui.serviceInstall.showsWaiting && Services.serviceNeedsApproval {
                HStack {
                    Text(L10n.t("about.install.approve"))
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button(L10n.t("about.reinstall"), action: installService).controlSize(.small)
                }
            } else if ui.serviceInstall.needsRecovery(st) {
                HStack {
                    Text(L10n.t("about.install.recover"))
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button(L10n.t("about.open_login_items")) { Services.openLoginItems() }.controlSize(.small)
                }
            }
            HStack(spacing: 8) {
                Button(L10n.t("about.menu_icons")) { ui.showMenuBarIcons.toggle() }
                    .popover(isPresented: $ui.showMenuBarIcons) { MenuBarIconLegend() }
                Button(L10n.t("menu.report")) {
                    ui.reportText = L10n.t("report.working")
                    Services.reportProblem { zip in
                        ui.reportText = zip == nil ? L10n.t("report.failed") : L10n.t("report.saved")
                    }
                }
                Button(L10n.t("menu.log")) { NSWorkspace.shared.open(URL(fileURLWithPath: Paths.log)) }
                Spacer()
            }
            .controlSize(.small)
            ForEach([ui.actionText, ui.reportText].filter { !$0.isEmpty }, id: \.self) {
                Text($0).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            HStack(alignment: .center) {
                Text(L10n.t("about.uninstall.hint")).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button(L10n.t("about.uninstall"), role: .destructive) { ui.confirmUninstall = true }
                    .controlSize(.small).disabled(ui.serviceInstall.inProgress)
            }
            .padding(.bottom, 12)
        }
        .alert(L10n.t("about.uninstall.confirm"), isPresented: $ui.confirmUninstall) {
            Button(L10n.t("about.uninstall"), role: .destructive) {
                ui.actionText = L10n.t("about.uninstall.working")
                Services.uninstallAll { err in
                    if let err = err { ui.actionText = err } else { NSApp.terminate(nil) }
                }
            }
            Button(L10n.t("common.cancel"), role: .cancel) {}
        } message: { Text(L10n.t("about.uninstall.message")) }
    }

    @ViewBuilder func serviceState(_ st: Status) -> some View {
        if let key = ui.serviceInstall.waitingKey {
            Label(L10n.t(key), systemImage: MenuBarIcon.waiting.symbol).foregroundStyle(.secondary)
        } else if Services.serviceNeedsApproval {
            Label(L10n.t("about.service.approval"), systemImage: "exclamationmark.circle.fill").foregroundStyle(.orange)
        } else if case .timedOut = ui.serviceInstall {
            Label(L10n.t("about.service.timeout"), systemImage: "exclamationmark.circle.fill").foregroundStyle(.orange)
        } else if !Services.serviceInstalled {
            Label(L10n.t("about.service.missing"), systemImage: "exclamationmark.circle.fill").foregroundStyle(.orange)
        } else if st.isStale {
            Label(L10n.t("about.service.stale"), systemImage: "exclamationmark.circle.fill").foregroundStyle(.orange)
        } else if Services.serviceOutdated(st) {
            Label(L10n.f("about.service.outdated", st.version), systemImage: "arrow.triangle.2.circlepath.circle.fill").foregroundStyle(.orange)
        } else {
            Label(L10n.f("about.service.ok", st.version), systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        }
    }
}

struct MenuBarIconLegend: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L10n.t("about.menu_icons")).font(.headline).accessibilityAddTraits(.isHeader)
            ForEach(MenuBarIcon.allCases, id: \.self) { icon in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Image(systemName: icon.symbol)
                        .frame(width: 22)
                        .accessibilityHidden(true)
                    Text(L10n.t("about.menu_icons." + icon.rawValue))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(16)
        .frame(width: 360, alignment: .leading)
    }
}
