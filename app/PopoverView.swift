// Menu bar popover, 360 pt: one answer to "can my Mac sleep right now?", the fix for
// whatever blocks it, the mode switch and the live numbers behind the decision.
import SwiftUI

/// What the popover asks the app to do (windows and dialogs live in the app delegate).
struct PopoverActions {
    var setMode: (String) -> Void = { _ in }
    var installService: () -> Void = {}
    var openLoginItems: () -> Void = {}
    var openSettings: () -> Void = {}
    var checkUpdates: () -> Void = {}
    var installUpdate: () -> Void = {}
    var report: () -> Void = {}
    var openLog: () -> Void = {}
    var open: (URL) -> Void = { _ in }
    var quit: () -> Void = {}
}

struct PopoverView: View {
    @ObservedObject var store: Store
    @ObservedObject var ui: UIState
    @ObservedObject var s: Settings
    let actions: PopoverActions

    var body: some View {
        let health = Health.of(store, ui)
        VStack(alignment: .leading, spacing: 12) {
            header(health)
            banners(health)
            if ui.showStarOffer {
                Banner(icon: "star", text: L10n.t("link.star.hint"), color: Theme.amber,
                       button: L10n.t("link.star"), action: { actions.open(Links.repo) },
                       secondary: (L10n.t("common.later"), { ui.showStarOffer = false }))
            }
            modeCard(health)
            if health.reachable { nowCard }
            footer
        }
        .padding(14)
        .frame(width: 360)
        .id(s.language)
    }

    // MARK: Header

    private func header(_ h: Health) -> some View {
        let (symbol, color, title) = look(h)
        return HStack(spacing: 12) {
            StatusDisc(symbol: symbol, color: color)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 15, weight: .semibold))
                Text(subtitle(h)).font(.system(size: 12)).foregroundStyle(.secondary)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if case .installing = h { ProgressView().controlSize(.small) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private func look(_ h: Health) -> (String, Color, String) {
        switch h {
        case .installing(let key): return ("hourglass", .secondary, L10n.t(key))
        case .needsApproval: return ("hand.raised.fill", Theme.warning, L10n.t("pop.title.approval"))
        case .notInstalled: return (MenuBarIcon.warning.symbol, Theme.warning, L10n.t("pop.title.missing"))
        case .notResponding: return ("exclamationmark.triangle.fill", Theme.warning, L10n.t("pop.title.down"))
        case .error: return ("exclamationmark.octagon.fill", Theme.danger, L10n.t("pop.title.error"))
        case .paused: return ("pause.fill", .secondary, L10n.t("pop.title.paused"))
        case .awakeAgent: return (MenuBarIcon.working.symbol, Theme.amber, L10n.t("pop.title.awake"))
        case .awakeManual: return ("sun.max.fill", Theme.amber, L10n.t("pop.title.awake"))
        case .foreign: return ("sun.max", .secondary, L10n.t("pop.title.foreign"))
        case .sleeping: return ("moon.zzz.fill", .secondary, L10n.t("pop.title.sleep"))
        }
    }

    private func subtitle(_ h: Health) -> String {
        let st = store.status
        switch h {
        case .installing: return L10n.t("pop.sub.installing")
        case .needsApproval: return L10n.t("pop.sub.approval")
        case .notInstalled: return L10n.t("pop.sub.missing")
        case .notResponding: return L10n.t("pop.sub.down")
        case .error: return capitalized(st.reasonText)
        case .paused: return L10n.t("pop.sub.paused")
        case .foreign: return L10n.t("pop.sub.foreign")
        case .awakeManual(let timed):
            return timed ? L10n.f("pop.sub.until", untilText(st.mode)) : L10n.t("pop.sub.manual")
        case .awakeAgent, .sleeping:
            let r = st.reason
            if r.hasPrefix("working:") {
                let names = String(r.dropFirst(8)).replacingOccurrences(of: ",", with: ", ")
                return L10n.f("pop.sub.working", names) + (st.lidClosed ? " · " + L10n.t("pop.lid_closed") : "")
            }
            if r == "idle" { return L10n.t("pop.sub.idle") }
            if r == "grace" { return L10n.f("pop.sub.grace", s.grace) }
            return capitalized(st.reasonText)
        }
    }

    // MARK: Banners: the fix for what blocks protection, most urgent first

    @ViewBuilder private func banners(_ h: Health) -> some View {
        let st = store.status
        switch h {
        case .notInstalled:
            Banner(icon: "bolt.shield", text: L10n.t("onboarding.text"), color: .accentColor,
                   button: L10n.t("about.install"), action: actions.installService)
        case .needsApproval:
            Banner(icon: "hand.raised", text: L10n.t(ui.upgradeHint ? "update.service.text" : "about.install.approve"),
                   color: Theme.warning, button: L10n.t("about.open_login_items"), action: actions.openLoginItems,
                   secondary: (L10n.t("about.reinstall"), actions.installService))
        case .notResponding where ui.serviceInstall.needsRecovery(st) || !ui.serviceInstall.inProgress:
            Banner(icon: "wrench.and.screwdriver", text: L10n.t("about.install.recover"), color: Theme.warning,
                   button: L10n.t("about.reinstall"), action: actions.installService,
                   secondary: (L10n.t("about.open_login_items"), actions.openLoginItems))
        default:
            EmptyView()
        }
        if h.reachable && Services.serviceOutdated(st) {
            Banner(icon: "arrow.triangle.2.circlepath", text: L10n.f("status.outdated", st.version, Services.appVersion),
                   color: Theme.warning, button: L10n.t("about.reinstall"), action: actions.installService)
        }
        if !s.saved {
            Banner(icon: "exclamationmark.triangle", text: L10n.t("error.save"), color: Theme.danger)
        }
        if h.reachable && !s.keepDisplay && ui.lockImmediate == false {
            Banner(icon: "lock.open", text: L10n.t("lock.warning"), color: Theme.warning,
                   button: L10n.t("lock.open_settings"), action: Services.openLockSettings)
        }
        if let u = ui.update {
            Banner(icon: "arrow.down.circle", text: ui.updateWaitsForIdle ? L10n.t("update.waiting") : L10n.f("update.available", u.version),
                   color: .accentColor, button: ui.updateWaitsForIdle ? nil : L10n.f("menu.update.install", u.version),
                   action: actions.installUpdate)
        }
    }

    // MARK: Mode

    private func modeCard(_ h: Health) -> some View {
        let mode = store.effectiveMode
        let tag = mode == "auto" ? "auto" : (mode == "pause" ? "pause" : "on")
        return Card(padded: true, fill: Theme.popoverCard) {
            Text(L10n.t("pop.mode")).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                .accessibilityAddTraits(.isHeader)
            Segmented(items: [.init(tag: "auto", title: L10n.t("mode.auto")),
                              .init(tag: "on", title: L10n.t("mode.on")),
                              .init(tag: "pause", title: L10n.t("mode.off"))],
                      selected: tag, label: L10n.t("pop.mode")) { t in
                if t == "on" { selectTimer("forever") } else { closeTimerEditor(); actions.setMode(t) }
            }
            HStack(spacing: 4) {
                ForEach([15, 30, 60, 120, 240, 480], id: \.self) { minutes in
                    timerButton(String(minutes), label: minutes < 60
                                ? L10n.f("timer.minutes", minutes) : L10n.f("timer.hours", minutes / 60))
                }
                timerButton("forever", label: "∞")
                timerButton("custom", label: L10n.t("timer.custom"))
            }
            if ui.choosingTimer { customTimerEditor }
            Text(modeHelp(mode, reachable: h.reachable)).font(.system(size: 11)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var customTimerEditor: some View {
        let calendar = Calendar.current
        let day = Binding<Date>(get: { ui.timerDate }, set: { date in
            let time = calendar.dateComponents([.hour, .minute], from: ui.timerDate)
            if let hour = time.hour, let minute = time.minute,
               let combined = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: date) {
                ui.timerDate = combined
            }
        })
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                DatePicker(L10n.t("timer.date"), selection: day,
                           in: calendar.startOfDay(for: Date())..., displayedComponents: .date)
                    .labelsHidden()
                    .fixedSize()
                Button { ui.timerCalendarOpen.toggle() } label: {
                    Image(systemName: "calendar")
                }
                .accessibilityLabel(L10n.t("timer.calendar"))
                Spacer(minLength: 4)
                DatePicker(L10n.t("timer.time"), selection: $ui.timerDate, displayedComponents: .hourAndMinute)
                    .labelsHidden()
                    .fixedSize()
            }
            if ui.timerCalendarOpen {
                DatePicker(L10n.t("timer.date"), selection: day,
                           in: calendar.startOfDay(for: Date())..., displayedComponents: .date)
                    .datePickerStyle(.graphical)
                    .labelsHidden()
                    .frame(maxWidth: .infinity)
            }
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let valid = ui.timerDate > context.date
                HStack {
                    if !valid {
                        Text(L10n.t("timer.future")).font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    Button(L10n.t("common.cancel"), action: closeTimerEditor)
                    Button(L10n.t("timer.start")) {
                        guard ui.timerDate > Date() else { return }
                        selectTimer("custom", deadline: Int(ui.timerDate.timeIntervalSince1970))
                    }
                    .buttonStyle(.borderedProminent).disabled(!valid)
                }
            }
        }
        .controlSize(.small)
        .environment(\.locale, timerLocale)
    }

    private var timerLocale: Locale {
        Locale(identifier: L10n.effective == "ru" ? "ru_RU" : "en_GB")
    }

    private func timerButton(_ preset: String, label: String) -> some View {
        let active = AwakeTimer(store.effectiveMode)?.preset == preset
        return Button {
            if preset == "custom" && !active {
                if ui.choosingTimer { closeTimerEditor() }
                else {
                    let nextHour = Date().addingTimeInterval(3600)
                    ui.timerDate = Calendar.current.dateInterval(of: .minute, for: nextHour)?.start ?? nextHour
                    ui.choosingTimer = true
                }
            } else {
                selectTimer(preset)
            }
        } label: {
            Text(label).font(.system(size: 11, weight: .medium))
                .fixedSize().padding(.horizontal, 5).padding(.vertical, 5)
                .background((active || (preset == "custom" && ui.choosingTimer)) ? Theme.amber.opacity(0.24) : Color.secondary.opacity(0.10), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(preset == "forever" ? L10n.t("mode.on") : label)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private func selectTimer(_ preset: String, deadline: Int? = nil) {
        closeTimerEditor()
        let effective = store.effectiveMode
        let current = AwakeTimer(effective)
        let fallback = current?.fallback ?? effective
        if current?.preset == preset && deadline == nil {
            actions.setMode(fallback)
            return
        }
        let end = deadline ?? (preset == "forever" ? 0 : Int(Date().timeIntervalSince1970) + (Int(preset) ?? 0) * 60)
        actions.setMode("force:\(end):\(fallback):\(preset)")
    }

    private func closeTimerEditor() {
        ui.choosingTimer = false
        ui.timerCalendarOpen = false
    }

    private func modeHelp(_ m: String, reachable: Bool) -> String {
        var t: String
        if m == "auto" { t = L10n.f("mode.auto.help", s.grace) }
        else if m == "pause" { t = L10n.t("mode.off.help") }
        else if AwakeTimer(m)?.deadline == 0 { t = L10n.t("mode.on.help") }
        else { t = L10n.f("mode.timer.help", untilText(m), L10n.t(AwakeTimer(m)?.fallback == "pause" ? "mode.off" : "mode.auto")) }
        if !reachable { t += " " + L10n.t("mode.pending") }
        return t
    }

    private func untilText(_ mode: String) -> String {
        guard let t = AwakeTimer(mode)?.deadline, t > 0 else { return "" }
        let deadline = Date(timeIntervalSince1970: Double(t))
        let formatter = DateFormatter()
        formatter.locale = timerLocale
        formatter.dateStyle = Calendar.current.isDateInToday(deadline) ? .none : .short
        formatter.timeStyle = .short
        return formatter.string(from: deadline)
    }

    // MARK: Now: the inputs the service decides on

    private var nowCard: some View {
        let st = store.status
        return Card(padded: true, fill: Theme.popoverCard) {
            Text(L10n.t("pop.now")).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                .accessibilityAddTraits(.isHeader)
            fact("laptopcomputer", L10n.t("pop.lid"),
                 L10n.t(st.lidClosed ? "pop.lid.closed" : "pop.lid.open") + (st.externalDisplay ? " · " + L10n.t("pop.external") : ""))
            fact(st.onBattery ? "battery.75percent" : "powerplug", L10n.t("pop.power"), powerText(st),
                 warn: st.reason.hasPrefix("battery:"))
            if s.thermalProtect {
                fact("thermometer.medium", L10n.t("pop.heat"), L10n.t("pop.heat." + st.thermal),
                     warn: st.thermal == "serious" || st.thermal == "critical")
            }
            if st.lowPower { fact("leaf", L10n.t("status.lowpower"), L10n.t("value.on")) }
        }
    }

    private func powerText(_ st: Status) -> String {
        guard st.battery != "?" else { return L10n.t("status.battery_unknown") }
        let src = L10n.t(st.onBattery ? "pop.power.battery" : "pop.power.adapter")
        var t = "\(st.battery)% · \(src)"
        if st.onBattery && s.batteryFloor > 0 { t += " · " + L10n.f("pop.power.floor", s.batteryFloor) }
        return t
    }

    private func fact(_ icon: String, _ label: String, _ value: String, warn: Bool = false) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon).font(.system(size: 11)).foregroundStyle(.secondary).frame(width: 16)
                .accessibilityHidden(true)
            Text(label).font(.system(size: 12)).foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text(value).font(.system(size: 12).monospacedDigit())
                .foregroundStyle(warn ? Theme.warning : Color.primary).lineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 4) {
            Button(action: actions.openSettings) {
                Label(L10n.t("menu.settings"), systemImage: "gearshape")
            }
            .keyboardShortcut(",", modifiers: .command)
            Spacer()
            Menu {
                if let u = ui.update {
                    Button(L10n.f("menu.update.install", u.version), action: actions.installUpdate)
                } else {
                    Button(L10n.t("menu.update.check"), action: actions.checkUpdates)
                }
                Button(L10n.t("menu.report"), action: actions.report)
                Button(L10n.t("menu.log"), action: actions.openLog)
                Divider()
                Button(L10n.t("link.star")) { actions.open(Links.repo) }
                Button(L10n.t("link.support")) {}.disabled(true)
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel(L10n.t("pop.more"))
            .help(L10n.t("pop.more"))
            Button(action: actions.quit) { Image(systemName: "power") }
                .keyboardShortcut("q", modifiers: .command)
                .accessibilityLabel(L10n.t("menu.quit"))
                .help(L10n.t("menu.quit"))
                .padding(.leading, 8)
        }
        .buttonStyle(.plain)
        .font(.system(size: 12))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 2)
    }
}

func capitalized(_ s: String) -> String { s.prefix(1).uppercased() + s.dropFirst() }
