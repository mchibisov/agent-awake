// Settings window, 440 pt: General, Agents, Safety, About.
// A segmented switcher on top, rows grouped in rounded cards, title and hint on the
// left, the control on the right. No `Form`: on macOS it re-flows rows into two columns.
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
    let hotspot = HotspotSettings()
    @Published var choosingTimer = false
    @Published var timerCalendarOpen = false
    @Published var timerDate = Date()
    @Published var showStarOffer = false
    @Published var tab = 0
    /// Read off the main thread when the window opens.
    @Published var login = Screenshots.active
    @Published var confirmUninstall = false
    @Published var showMenuBarIcons = false
    @Published var serviceInstall = ServiceInstallState.idle
    @Published var actionText = ""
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
    /// Agent integration states, probed off the main thread when the window opens.
    @Published var agents = AgentProbe.unknown
    var checkUpdates: () -> Void = {}
    var installUpdate: () -> Void = {}
}

struct SettingsView: View {
    @ObservedObject var s: Settings
    @ObservedObject var ui: UIState
    @ObservedObject var store: Store
    var actions = PopoverActions()

    static let width: CGFloat = 440
    static let height: CGFloat = 600
    static var title: String { "Agent Awake · " + L10n.t("menu.settings").replacingOccurrences(of: "…", with: "") }

    var body: some View {
        VStack(spacing: 0) {
            Segmented(items: [.init(tag: "0", title: L10n.t("tab.general")),
                              .init(tag: "1", title: L10n.t("tab.agents")),
                              .init(tag: "2", title: L10n.t("tab.safety")),
                              .init(tag: "3", title: L10n.t("tab.about"))],
                      selected: String(ui.tab), label: L10n.t("menu.settings")) { ui.tab = Int($0) ?? 0 }
                .padding(.horizontal, 20).padding(.top, 14).padding(.bottom, 12)

            ScrollView {
                Group {
                    switch ui.tab {
                    case 1: AgentsTab(s: s, ui: ui)
                    case 2: SafetyTab(s: s)
                    case 3: AboutTab(ui: ui, store: store, actions: actions)
                    default: GeneralTab(s: s, ui: ui)
                    }
                }
                .padding(.horizontal, 20).padding(.bottom, 14)
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }

            Divider()
            HStack {
                Button(L10n.t("settings.restore")) {
                    s.restoreDefaults()
                    ui.hotspot.setEnabled(false)
                    Services.setLaunchAtLogin(Defaults.launchAtLogin) { ui.login = $0 }
                }
                .controlSize(.small)
                Spacer()
                if s.saved {
                    Text(L10n.t("settings.autosave")).font(.system(size: 11)).foregroundStyle(.secondary)
                } else {
                    Label(L10n.t("error.save"), systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 11)).foregroundStyle(Theme.danger)
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 10)
        }
        .frame(width: Self.width, height: Self.height)
        .background(Theme.ground)
        .navigationTitle(Self.title)
        .id(s.language)  // re-render all strings when the language changes
    }
}

func onOff(_ v: Bool) -> String { L10n.t(v ? "value.on" : "value.off") }
/// The recommended value, shown only when the current value differs from it.
func rec<T: Equatable>(_ value: T, _ def: T, _ text: String) -> RowRecommendation {
    RowRecommendation(value: text, visible: value != def)
}

struct GeneralTab: View {
    @ObservedObject var s: Settings
    @ObservedObject var ui: UIState

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Card {
                Row(title: L10n.t("settings.language")) {
                    Picker("", selection: $s.language) {
                        Text(L10n.t("lang.system")).tag("system")
                        Text("Русский").tag("ru")
                        Text("English").tag("en")
                    }.labelsHidden().fixedSize().controlSize(.small)
                    .accessibilityLabel(L10n.t("settings.language"))
                }
                Row(title: L10n.t("settings.login"), hint: Services.inApplications ? nil : L10n.t("settings.login.move"),
                    recommended: rec(ui.login, Defaults.launchAtLogin, onOff(Defaults.launchAtLogin))) {
                    Toggle(L10n.t("settings.login"), isOn: Binding(get: { ui.login }, set: { v in
                        ui.login = v
                        Services.setLaunchAtLogin(v) { now in if ui.login != now { ui.login = now } }
                    }))
                    .labelsHidden().toggleStyle(PillToggle())
                    .disabled(!Services.inApplications && !ui.login)
                }
                Row(title: L10n.t("settings.notifications"), hint: L10n.t("settings.notifications.hint"),
                    recommended: rec(s.notifications, Defaults.notifications, onOff(Defaults.notifications))) {
                    Toggle(L10n.t("settings.notifications"), isOn: $s.notifications).labelsHidden().toggleStyle(PillToggle())
                        .onChange(of: s.notifications) { _, v in if v { Services.requestNotificationPermission() } }
                }
                Row(title: L10n.t("settings.display_ac"), hint: L10n.t("settings.display_ac.hint"),
                    recommended: rec(s.displayOnAC, Defaults.displayOnAC, onOff(Defaults.displayOnAC)), last: true) {
                    Toggle(L10n.t("settings.display_ac"), isOn: $s.displayOnAC).labelsHidden().toggleStyle(PillToggle())
                }
            }
            SectionTitle(text: L10n.t("section.lid")).padding(.top, 4)
            Card {
                Row(title: L10n.t("settings.keepdisplay"), hint: lockHint,
                    alternateHint: L10n.t(s.keepDisplay ? "settings.keepdisplay.off" : "settings.keepdisplay.on"),
                    recommended: rec(s.keepDisplay, Defaults.keepDisplay, onOff(Defaults.keepDisplay)),
                    last: false) {
                    Toggle(L10n.t("settings.keepdisplay"), isOn: $s.keepDisplay).labelsHidden().toggleStyle(PillToggle())
                }
                if !s.keepDisplay && ui.lockImmediate == false {
                    Banner(icon: "lock.open", text: L10n.t("lock.warning"), color: Theme.warning,
                           button: L10n.t("lock.open_settings"), action: Services.openLockSettings)
                        .padding(.horizontal, 12).padding(.vertical, 8)
                    Divider().padding(.leading, 12)
                }
                Row(title: L10n.t("settings.dim_lid"), hint: L10n.t("settings.dim_lid.hint"),
                    recommended: rec(s.dimClosedLid, Defaults.dimClosedLid, onOff(Defaults.dimClosedLid))) {
                    Toggle(L10n.t("settings.dim_lid"), isOn: $s.dimClosedLid)
                        .labelsHidden().toggleStyle(PillToggle()).disabled(!s.keepDisplay)
                }
                Row(title: L10n.t("settings.lowpower"), hint: L10n.t("settings.lowpower.hint"),
                    recommended: rec(s.lowPowerLid, Defaults.lowPowerLid, onOff(Defaults.lowPowerLid)), last: true) {
                    Toggle(L10n.t("settings.lowpower"), isOn: $s.lowPowerLid).labelsHidden().toggleStyle(PillToggle())
                }
            }
            HotspotCard(hotspot: ui.hotspot)
        }
        .onChange(of: s.language) { _, _ in s.save() }
        .onChange(of: s.notifications) { _, _ in s.save() }
        .onChange(of: s.displayOnAC) { _, _ in s.save() }
        .onChange(of: s.dimClosedLid) { _, _ in s.save() }
        .onChange(of: s.keepDisplay) { _, _ in s.save() }
        .onChange(of: s.lowPowerLid) { _, _ in s.save() }
    }

    var lockHint: String { L10n.t(s.keepDisplay ? "settings.keepdisplay.on" : "settings.keepdisplay.off") }
}

/// State of one agent's integration, shown on the Agents tab.
enum AgentSetup {
    case unknown, notFound, needsSetup, unconfirmed, restart, ready

    var text: String {
        switch self {
        case .unknown: return "…"
        case .notFound: return L10n.t("agents.state.not_found")
        case .needsSetup: return L10n.t("agents.state.setup")
        case .unconfirmed: return L10n.t("agents.state.unconfirmed")
        case .restart: return L10n.t("agents.state.restart")
        case .ready: return L10n.t("agents.state.ready")
        }
    }
    var color: Color {
        switch self {
        case .ready: return Theme.success
        case .notFound, .unknown: return .secondary
        default: return Theme.warning
        }
    }
    var usable: Bool { self == .ready || self == .unconfirmed || self == .restart }
}

/// File checks behind the Agents tab. Blocking: run it off the main thread.
struct AgentProbe {
    var codex = AgentSetup.unknown, claude = AgentSetup.unknown
    var opencode = AgentSetup.unknown, kilo = AgentSetup.unknown
    var opencodePluginInstalled = false, kiloPluginInstalled = false

    static let unknown = AgentProbe()
    static let demo = AgentProbe(codex: .ready, claude: .ready, opencode: .ready, kilo: .notFound)

    static func run(_ st: Status) -> AgentProbe {
        var p = AgentProbe()
        p.codex = !Services.codexInstalled ? .notFound : (Services.codexConfigured ? .ready : .needsSetup)
        p.claude = !Services.claudeInstalled ? .notFound : (Services.claudeConfirmed(st) ? .ready : .unconfirmed)
        p.opencodePluginInstalled = Services.opencodePluginInstalled
        p.kiloPluginInstalled = Services.kiloPluginInstalled
        if !Services.opencodeInstalled { p.opencode = .notFound }
        else if !p.opencodePluginInstalled || !Services.opencodePluginCurrent { p.opencode = .needsSetup }
        else { p.opencode = Services.opencodePluginLoaded ? .ready : .restart }
        if !Services.kiloInstalled { p.kilo = .notFound }
        else if !p.kiloPluginInstalled || !Services.kiloPluginCurrent { p.kilo = .needsSetup }
        else { p.kilo = Services.kiloPluginLoaded ? .ready : .restart }
        return p
    }
}

struct AgentsTab: View {
    @ObservedObject var s: Settings
    @ObservedObject var ui: UIState
    var reprobe: () -> Void = {}

    var body: some View {
        let a = ui.agents
        VStack(alignment: .leading, spacing: 12) {
            Card {
                agentRow("Claude Code", L10n.t("agents.claude.where"), a.claude, value: $s.agentClaude,
                         action: a.claude == .unconfirmed ? (L10n.t("agents.claude.open"), {
                             Services.openClaude(); ui.agentText = L10n.t("agents.claude.how")
                         }) : nil)
                agentRow("Codex", L10n.t("agents.codex.where"), a.codex, value: $s.agentCodex,
                         action: a.codex == .needsSetup ? (L10n.t("agents.setup"), {
                             ui.agentText = Services.configureCodex() ? L10n.t("agents.codex.done") : L10n.t("agents.codex.failed")
                             NotificationCenter.default.post(name: .agentsChanged, object: nil)
                         }) : nil)
                agentRow("OpenCode", L10n.t("agents.opencode.where"), a.opencode, value: $s.agentOpenCode,
                         action: a.opencode == .needsSetup ? (L10n.t(a.opencodePluginInstalled ? "agents.opencode.update" : "agents.opencode.install"), {
                             ui.agentText = Services.installOpenCodePlugin() ? L10n.t("agents.opencode.done") : L10n.t("agents.opencode.failed")
                             NotificationCenter.default.post(name: .agentsChanged, object: nil)
                         }) : nil)
                agentRow("Kilo", L10n.t("agents.kilo.where"), a.kilo, value: $s.agentKilo, last: true,
                         action: a.kilo == .needsSetup ? (L10n.t(a.kiloPluginInstalled ? "agents.opencode.update" : "agents.opencode.install"), {
                             ui.agentText = Services.installKiloPlugin() ? L10n.t("agents.kilo.done") : L10n.t("agents.kilo.failed")
                             NotificationCenter.default.post(name: .agentsChanged, object: nil)
                         }) : nil)
            }
            if !ui.agentText.isEmpty {
                Banner(icon: "info.circle", text: ui.agentText, color: .accentColor)
            }
            SectionTitle(text: L10n.t("agents.support")).padding(.top, 4)
            Card { SupportMatrix() }
            Text(L10n.t("agents.how")).font(.system(size: 11)).foregroundStyle(.secondary)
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
        let shown = Binding(get: { state.usable && value.wrappedValue }, set: { value.wrappedValue = $0 })
        return Row(title: name, hint: hint, recommended: state.usable ? rec(value.wrappedValue, true, onOff(true)) : nil,
                   last: last, status: Pill(text: state.text, color: state.color)) {
            HStack(spacing: 8) {
                if let action = action {
                    Button(action.0, action: action.1).controlSize(.small)
                }
                Toggle(name, isOn: shown).labelsHidden().toggleStyle(PillToggle()).disabled(!state.usable)
            }
        }
    }
}

extension Notification.Name {
    static let agentsChanged = Notification.Name("agent-awake.agentsChanged")
}

/// Where each agent is supported: desktop app, terminal, editor extension (beta).
struct SupportMatrix: View {
    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 7) {
            GridRow {
                Text("")
                ForEach(["agents.col.desktop", "agents.col.cli", "agents.col.ide"], id: \.self) {
                    Text(L10n.t($0)).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                        .gridColumnAlignment(.center)
                }
            }
            ForEach(["Claude Code", "Codex", "OpenCode", "Kilo"], id: \.self) { name in
                GridRow {
                    Text(name).font(.system(size: 12))
                    mark; mark
                    if name == "OpenCode" || name == "Kilo" {
                        Image(systemName: "minus").foregroundStyle(.tertiary).accessibilityLabel(L10n.t("agents.state.not_found"))
                    } else { beta }
                }
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    var mark: some View {
        Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.success)
            .accessibilityLabel(L10n.t("agents.supported"))
    }

    var beta: some View {
        Text(L10n.t("agents.beta")).font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.warning)
            .padding(.horizontal, 6).padding(.vertical, 1)
            .background(Capsule().strokeBorder(Theme.warning.opacity(0.6)))
    }
}

struct SafetyTab: View {
    @ObservedObject var s: Settings

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Card {
                Row(title: L10n.t("settings.floor"), hint: L10n.t("settings.floor.hint"),
                    recommended: rec(s.batteryFloor, Defaults.batteryFloor, "\(Defaults.batteryFloor)%")) {
                    Stepper(value: $s.batteryFloor, in: 0...50, step: 5) {
                        Text(s.batteryFloor == 0 ? L10n.t("settings.floor.none") : "\(s.batteryFloor)%")
                            .font(.system(size: 12).monospacedDigit()).frame(minWidth: 36, alignment: .trailing)
                    }.fixedSize().controlSize(.small)
                }
                Row(title: L10n.t("settings.aconly"), hint: L10n.t("settings.aconly.hint"),
                    recommended: rec(s.acOnly, Defaults.acOnly, onOff(Defaults.acOnly))) {
                    Toggle(L10n.t("settings.aconly"), isOn: $s.acOnly).labelsHidden().toggleStyle(PillToggle())
                }
                Row(title: L10n.t("settings.thermal"), hint: L10n.t("settings.thermal.hint"),
                    recommended: rec(s.thermalProtect, Defaults.thermalProtect, onOff(Defaults.thermalProtect)), last: true) {
                    Toggle(L10n.t("settings.thermal"), isOn: $s.thermalProtect).labelsHidden().toggleStyle(PillToggle())
                }
            }
            SectionTitle(text: L10n.t("section.timing")).padding(.top, 4)
            Card {
                Row(title: L10n.t("settings.grace"), hint: L10n.t("settings.grace.hint"),
                    recommended: rec(s.grace, Defaults.grace, L10n.f("unit.sec", Defaults.grace))) {
                    Stepper(value: $s.grace, in: 30...300, step: 30) {
                        Text(L10n.f("unit.sec", s.grace)).font(.system(size: 12).monospacedDigit())
                            .frame(minWidth: 44, alignment: .trailing)
                    }.fixedSize().controlSize(.small)
                }
                Row(title: L10n.t("settings.maxhours"), hint: L10n.t("settings.maxhours.hint"),
                    recommended: rec(s.maxHours, Defaults.maxHours, L10n.f("unit.hours", Defaults.maxHours)), last: true) {
                    HoursField(hours: $s.maxHours)
                }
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
                Text(L10n.t("value.off")).font(.system(size: 12).monospacedDigit())
            } else {
                TextField("", value: $hours, format: .number)
                    .textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing).font(.system(size: 12).monospacedDigit())
                    .frame(width: 40)
                    .accessibilityLabel(L10n.t("settings.maxhours"))
                Text(L10n.t("unit.hours.short")).font(.system(size: 12))
            }
            Stepper("", value: $hours, in: 0...Defaults.maxHoursLimit, step: 1).labelsHidden()
        }
        .controlSize(.small)
        .fixedSize()
        .onChange(of: hours) { _, v in
            let c = min(Defaults.maxHoursLimit, max(0, v))
            if c != v { hours = c }
        }
    }
}

struct AboutTab: View {
    @ObservedObject var ui: UIState
    @ObservedObject var store: Store
    let actions: PopoverActions

    var body: some View {
        let st = store.status
        let logoShape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                Image(nsImage: NSImage(named: "Logo") ?? NSApp.applicationIconImage)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 76, height: 76)
                    // Recreate the rim with a smooth stroke past the original edge of the PNG.
                    .frame(width: 58, height: 58)
                    .clipShape(logoShape)
                    .overlay {
                        logoShape.strokeBorder(
                            LinearGradient(stops: [
                                .init(color: .white.opacity(0.55), location: 0),
                                .init(color: .white.opacity(0.18), location: 0.28),
                                .init(color: .clear, location: 0.63),
                                .init(color: .clear, location: 1)
                            ], startPoint: .topLeading, endPoint: .bottomTrailing),
                            lineWidth: 0.75
                        )
                    }
                    .frame(width: 68, height: 68)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("Agent Awake").font(.system(size: 17, weight: .semibold))
                        Text(Services.appVersion).font(.system(size: 12).monospacedDigit()).foregroundStyle(.secondary)
                            .accessibilityLabel(L10n.f("about.version", Services.appVersion))
                    }
                    Text(L10n.t("about.tagline")).font(.system(size: 12)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 4)

            if ui.upgradeHint {
                Banner(icon: "arrow.triangle.2.circlepath", text: L10n.t("update.service.text"), color: Theme.warning,
                       button: L10n.t("about.open_login_items"), action: actions.openLoginItems)
            } else if !ui.serviceInstall.showsWaiting && Services.serviceNeedsApproval {
                Banner(icon: "hand.raised", text: L10n.t("about.install.approve"), color: Theme.warning,
                       button: L10n.t("about.open_login_items"), action: actions.openLoginItems,
                       secondary: (L10n.t("about.reinstall"), actions.installService))
            } else if ui.serviceInstall.needsRecovery(st) {
                Banner(icon: "wrench.and.screwdriver", text: L10n.t("about.install.recover"), color: Theme.warning,
                       button: L10n.t("about.reinstall"), action: actions.installService,
                       secondary: (L10n.t("about.open_login_items"), actions.openLoginItems))
            }

            Card {
                Row(title: L10n.t("about.service"), status: serviceState(st)) {
                    if Services.serviceNeedsApproval && !ui.serviceInstall.showsWaiting {
                        Button(L10n.t("about.open_login_items"), action: actions.openLoginItems).controlSize(.small)
                    } else if ui.serviceInstall.inProgress {
                        ProgressView().controlSize(.small)
                    } else {
                        Button(L10n.t(Services.serviceInstalled ? "about.reinstall" : "about.install"),
                               action: actions.installService).controlSize(.small)
                    }
                }
                Row(title: L10n.t("about.updates"), hint: updateHint) {
                    HStack(spacing: 8) {
                        if ui.updateBusy { ProgressView().controlSize(.small) }
                        if let u = ui.update {
                            Button(L10n.f("menu.update.install", u.version)) { ui.installUpdate() }
                                .controlSize(.small).disabled(ui.updateBusy)
                        } else {
                            Button(L10n.t("about.update")) { ui.checkUpdates() }.controlSize(.small).disabled(ui.updateBusy)
                        }
                    }
                }
                if let u = ui.update, !u.notesText.isEmpty {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(L10n.t("about.update.notes")).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                        Text(u.notesText).font(.system(size: 11)).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    Divider().padding(.leading, 12)
                }
                Row(title: L10n.t("about.update.auto"), last: true) {
                    Toggle(L10n.t("about.update.auto"), isOn: $ui.autoUpdate).labelsHidden().toggleStyle(PillToggle())
                }
            }

            Card {
                LinkRow(icon: "star", title: L10n.t("link.star"), hint: L10n.t("link.star.hint"), external: true) {
                    actions.open(Links.repo)
                }
                LinkRow(icon: "heart", title: L10n.t("link.support"), hint: L10n.t("link.support.hint")) {}
                    .disabled(true)
                LinkRow(icon: "ladybug", title: L10n.t("menu.report"), hint: L10n.t("report.hint"), action: actions.report)
                LinkRow(icon: "doc.text", title: L10n.t("menu.log"), action: actions.openLog)
                LinkRow(icon: "menubar.rectangle", title: L10n.t("about.menu_icons"), last: true) { ui.showMenuBarIcons.toggle() }
                    .popover(isPresented: $ui.showMenuBarIcons, arrowEdge: .leading) { MenuBarIconLegend() }
            }

            if !ui.actionText.isEmpty {
                Text(ui.actionText).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }

            HStack(alignment: .center, spacing: 12) {
                Text(L10n.t("about.uninstall.hint")).font(.system(size: 11)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button(L10n.t("about.uninstall"), role: .destructive) { ui.confirmUninstall = true }
                    .controlSize(.small).disabled(ui.serviceInstall.inProgress)
            }
            .padding(.horizontal, 4).padding(.top, 4)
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

    var updateHint: String? {
        if !ui.updateText.isEmpty { return ui.updateText }
        return nil
    }

    func serviceState(_ st: Status) -> Pill {
        if let key = ui.serviceInstall.waitingKey { return Pill(text: L10n.t(key), color: .secondary) }
        if Services.serviceNeedsApproval { return Pill(text: L10n.t("about.service.approval"), color: Theme.warning) }
        if case .timedOut = ui.serviceInstall { return Pill(text: L10n.t("about.service.timeout"), color: Theme.warning) }
        if !Services.serviceInstalled { return Pill(text: L10n.t("about.service.missing"), color: Theme.warning) }
        if store.stale { return Pill(text: L10n.t("about.service.stale"), color: Theme.warning) }
        if Services.serviceOutdated(st) { return Pill(text: L10n.f("about.service.outdated", st.version), color: Theme.warning) }
        return Pill(text: L10n.f("about.service.ok", st.version), color: Theme.success)
    }
}

struct MenuBarIconLegend: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L10n.t("about.menu_icons")).font(.headline).accessibilityAddTraits(.isHeader)
            ForEach(MenuBarIcon.allCases, id: \.self) { icon in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    HStack(spacing: 1) {
                        Image(systemName: icon.symbol)
                        if let b = icon.badge { Image(systemName: b).font(.system(size: 8, weight: .bold)) }
                    }
                    .frame(width: 30, alignment: .leading)
                    .accessibilityHidden(true)
                    Text(L10n.t("about.menu_icons." + icon.rawValue)).font(.system(size: 12))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(16)
        .frame(width: 340, alignment: .leading)
    }
}
