import SwiftUI
import Charts
import ServiceManagement

func watts(_ v: Double, signed: Bool = false) -> String {
    let r = abs(v) < 0.05 ? 0 : v
    if signed { return (r > 0 ? "+" : r < 0 ? "−" : "") + String(format: "%.1f W", abs(r)) }
    return String(format: "%.1f W", r)
}

enum Health { case good, warn, bad, battery
    var color: Color { switch self { case .good: return .green; case .warn: return .orange; case .bad: return .red; case .battery: return .yellow } }
}

extension Monitor {
    var health: Health {
        if hasAlarm || latest.drainingOnAC && -latest.batteryW >= settings.data.rule(.drainOnAC).threshold { return .bad }
        if !latest.onAC { return .battery }
        if !active.isEmpty { return .warn }
        return .good
    }
    var headline: String {
        let s = latest
        if s.drainingOnAC && -s.batteryW >= 0.5 { return "Draining battery while plugged in" }
        if !s.onAC { return "On battery" }
        if s.batteryW > 0.5 { return "Adapter is keeping up and charging" }
        return "Adapter is keeping up"
    }
}

struct DashboardView: View {
    @ObservedObject var monitor: Monitor
    var openSettings: () -> Void
    var quit: () -> Void

    var body: some View {
        let s = monitor.latest
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Circle().fill(monitor.health.color).frame(width: 11, height: 11)
                Text(monitor.headline).font(.headline)
                Spacer()
                if s.simulated { Text("DRILL").font(.caption2.bold()).padding(.horizontal, 6).padding(.vertical, 2).background(.orange, in: Capsule()) }
            }

            HStack(spacing: 8) {
                Tile(title: "Adapter in", value: s.onAC ? watts(s.inputW) : "none", icon: "powerplug.fill", tint: .blue)
                Tile(title: "System load", value: watts(s.systemW), icon: "cpu", tint: .orange)
                Tile(title: s.batteryW < -0.05 ? "Battery out" : "Battery in", value: watts(s.batteryW, signed: true),
                     icon: "battery.75percent", tint: s.batteryW < -0.05 ? .red : .green)
            }

            if s.onAC && s.ratedW > 0 {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Adapter use").font(.subheadline.weight(.medium))
                        Spacer()
                        Text("\(Int((s.adapterUse * 100).rounded()))% of \(Int(s.ratedW)) W")
                            .font(.subheadline.monospacedDigit())
                    }
                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            Capsule().fill(.quaternary)
                            Capsule().fill(s.adapterUse >= 0.95 ? Color.red : s.adapterUse >= 0.8 ? .orange : .blue)
                                .frame(width: max(4, g.size.width * min(1, s.adapterUse)))
                        }
                    }.frame(height: 8)
                    Text("Headroom \(watts(max(0, s.ratedW - s.inputW)))  ·  peak \(watts(monitor.peakInputW))  ·  average \(watts(monitor.avgInputW))")
                        .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                }
            }

            HistoryChart(history: monitor.history, rated: s.onAC ? s.ratedW : 0)
                .frame(height: 120)

            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 3) {
                GridRow { Text("Adapter").foregroundStyle(.secondary)
                    Text(s.onAC ? "\(s.adapterName.isEmpty ? "Adapter" : s.adapterName), up to \(Int(s.ratedW)) W" : "Not connected") }
                if s.onAC && s.contractW > 0 {
                    GridRow { Text("Contract now").foregroundStyle(.secondary)
                        Text(String(format: "%.0f W at %.0f V", s.contractW, s.contractV)).monospacedDigit() }
                }
                if s.onAC {
                    GridRow { Text("Delivering").foregroundStyle(.secondary)
                        Text(String(format: "%.1f V × %.2f A", s.inputV, s.inputA)).monospacedDigit() }
                }
                GridRow { Text("Battery").foregroundStyle(.secondary)
                    Text("\(Int(s.percent))%" + (s.tempC.map { String(format: "  ·  %.1f °C", $0) } ?? "")).monospacedDigit() }
            }.font(.caption)

            if !s.live {
                Label("Live sensors unavailable. Showing the slow system values (about 30 s behind).", systemImage: "exclamationmark.circle")
                    .font(.caption).foregroundStyle(.orange)
            }

            if !monitor.active.isEmpty {
                Divider()
                ForEach(monitor.active) { a in
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: a.level == .alarm ? "exclamationmark.triangle.fill" : "bell.fill")
                            .foregroundStyle(a.level == .alarm ? .red : .orange)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(RuleInfo.info(a.rule).title).font(.caption.bold())
                            Text(a.message).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer()
                        if a.level == .alarm && !monitor.silenced.contains(a.rule) {
                            Button("Silence") { monitor.silence(a.rule) }.controlSize(.small)
                        }
                    }
                }
            }

            Divider()
            HStack {
                Menu(monitor.isSnoozed ? "Snoozed" : "Snooze") {
                    Button("15 minutes") { monitor.snooze(minutes: 15) }
                    Button("1 hour") { monitor.snooze(minutes: 60) }
                    Button("4 hours") { monitor.snooze(minutes: 240) }
                    if monitor.isSnoozed { Divider(); Button("End snooze") { monitor.snooze(minutes: 0) } }
                }.fixedSize()
                Spacer()
                Button("Settings…", action: openSettings)
                Button("Quit", action: quit)
            }.controlSize(.small)
        }
        .padding(14)
        .frame(width: 360)
    }
}

struct Tile: View {
    let title: String, value: String, icon: String
    let tint: Color
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(title, systemImage: icon).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            Text(value).font(.system(size: 17, weight: .semibold)).monospacedDigit().foregroundStyle(tint).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
    }
}

struct HistoryChart: View {
    let history: [Sample]
    let rated: Double

    private struct Pt: Identifiable { let id: Int; let t: Date; let series: String; let w: Double }

    private var points: [Pt] {
        let step = max(1, history.count / 240)
        var out: [Pt] = []
        var i = 0
        for (n, s) in history.enumerated() where n % step == 0 || n == history.count - 1 {
            out.append(Pt(id: i, t: s.time, series: "Adapter in", w: s.inputW)); i += 1
            out.append(Pt(id: i, t: s.time, series: "System load", w: s.systemW)); i += 1
            out.append(Pt(id: i, t: s.time, series: "Battery", w: s.batteryW)); i += 1
        }
        return out
    }

    var body: some View {
        Chart {
            ForEach(points) { p in
                LineMark(x: .value("Time", p.t), y: .value("Watts", p.w))
                    .foregroundStyle(by: .value("Series", p.series))
                    .interpolationMethod(.monotone)
            }
            if rated > 0 {
                RuleMark(y: .value("Rated", rated))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3])).foregroundStyle(.secondary)
            }
            RuleMark(y: .value("Zero", 0)).lineStyle(StrokeStyle(lineWidth: 0.5)).foregroundStyle(.secondary)
        }
        .chartForegroundStyleScale(["Adapter in": Color.blue, "System load": Color.orange, "Battery": Color.green])
        .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) { _ in AxisGridLine(); AxisValueLabel(format: .dateTime.hour().minute().second()) } }
        .chartLegend(position: .bottom, spacing: 4)
    }
}

// MARK: Settings

struct SettingsView: View {
    @ObservedObject var settings: Settings
    @ObservedObject var monitor: Monitor
    @State private var loginItem = SMAppService.mainApp.status == .enabled
    @State private var loginError = ""
    @State private var ratingEntry = 140.0

    var body: some View {
        TabView {
            general.tabItem { Label("General", systemImage: "gearshape") }
            rules.tabItem { Label("Alerts", systemImage: "bell.badge") }
            actions.tabItem { Label("Sounds and actions", systemImage: "speaker.wave.3") }
            test.tabItem { Label("Test", systemImage: "checkmark.shield") }
        }
        .frame(width: 620, height: 600)
    }

    private var general: some View {
        Form {
            Picker("Refresh every", selection: $settings.data.refreshInterval) {
                Text("0.5 second").tag(0.5); Text("1 second").tag(1.0); Text("2 seconds").tag(2.0); Text("5 seconds").tag(5.0)
            }
            Picker("Menu bar shows", selection: $settings.data.menuBarMode) {
                ForEach(MenuBarMode.allCases) { Text($0.label).tag($0) }
            }
            Picker("Chart covers", selection: $settings.data.historyMinutes) {
                Text("2 minutes").tag(2.0); Text("5 minutes").tag(5.0); Text("15 minutes").tag(15.0); Text("30 minutes").tag(30.0)
            }
            Toggle("Open at login", isOn: Binding(get: { loginItem }, set: { on in
                do {
                    if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                    loginError = ""
                } catch { loginError = error.localizedDescription }
                loginItem = SMAppService.mainApp.status == .enabled
            }))
            if !loginError.isEmpty { Text(loginError).font(.caption).foregroundStyle(.red) }
            Section("Connected adapter") {
                if monitor.latest.onAC && !monitor.latest.simulated {
                    LabeledContent("Highest wattage seen", value: "\(Int(monitor.latest.ratedW)) W")
                    LabeledContent("Contract now", value: String(format: "%.0f W at %.0f V", monitor.latest.contractW, monitor.latest.contractV))
                    HStack {
                        TextField("Its true rating (W)", value: $ratingEntry, format: .number).frame(width: 220)
                        Button("Save rating") {
                            if ratingEntry >= 5 && ratingEntry <= 300 {
                                AdapterMemory.set(key: monitor.latest.adapterKey, watts: max(ratingEntry, monitor.latest.contractW))
                            }
                        }
                    }
                    Text("macOS reports only the wattage in force at the moment. A 140 W charger often sits at 94 W when the Mac needs little. Power Watch remembers the highest it has seen, or you can enter the rating printed on the charger.")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("No adapter connected").foregroundStyle(.secondary)
                }
                Button("Forget all remembered adapters") { AdapterMemory.forgetAll() }
            }
            Section("Now") {
                LabeledContent("Adapter in", value: monitor.latest.onAC ? watts(monitor.latest.inputW) : "none")
                LabeledContent("System load", value: watts(monitor.latest.systemW))
                LabeledContent("Battery", value: watts(monitor.latest.batteryW, signed: true))
                LabeledContent("Source", value: monitor.latest.live ? "Live sensors" : "Slow system values")
            }
        }.formStyle(.grouped)
    }

    private var rules: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(RuleInfo.all, id: \.id) { info in RuleRow(info: info, settings: settings) }
                Button("Restore default alerts") { settings.resetRules() }
            }.padding(16)
        }
    }

    private var actions: some View {
        Form {
            Section("Alarm (for rules set to Alarm)") {
                HStack {
                    Picker("Alarm sound", selection: $settings.data.alarmSound) { ForEach(Sounds.alarmChoices, id: \.self) { Text($0) } }
                    Button("Play") { Sounds.play(settings.data.alarmSound) }
                }
                Stepper("Repeat every \(Int(settings.data.alarmRepeatSeconds)) seconds until it clears or is silenced",
                        value: $settings.data.alarmRepeatSeconds, in: 2...60, step: 1)
                Toggle("Red banner on screen (shows through Focus and full screen)", isOn: $settings.data.showOverlay)
                Toggle("Speak the warning aloud", isOn: $settings.data.speakAlarms)
                Toggle("Raise the volume if it is muted or low", isOn: $settings.data.forceVolume)
                if settings.data.forceVolume {
                    Slider(value: $settings.data.forceVolumeLevel, in: 20...100, step: 5) { Text("At least \(Int(settings.data.forceVolumeLevel))%") }
                }
            }
            Section("Notify (for rules set to Notify)") {
                HStack {
                    Picker("Sound", selection: $settings.data.notifySound) { ForEach(Sounds.notifyChoices, id: \.self) { Text($0) } }
                    Button("Play") { Sounds.play(settings.data.notifySound) }
                }
                Stepper(settings.data.renotifyMinutes > 0 ? "Remind every \(Int(settings.data.renotifyMinutes)) minutes while it lasts" : "No reminders",
                        value: $settings.data.renotifyMinutes, in: 0...120, step: 5)
            }
            Section {
                Toggle("Post to Notification Center", isOn: $settings.data.sendNotifications)
            }
        }.formStyle(.grouped)
    }

    private var test: some View {
        Form {
            Section("Drill") {
                Text("Feeds the alert rules a made-up reading for 25 seconds: the adapter at its limit and the battery draining 25 W. Everything fires as it would for real. Nothing on the Mac changes.")
                    .font(.callout).foregroundStyle(.secondary)
                Button(monitor.drillUntil == nil ? "Run the drain drill" : "Drill running…") { monitor.runDrill() }
                    .disabled(monitor.drillUntil != nil)
                Button("Play the alarm once") { monitor.alerter?.testAlarm() }
            }
            Section("Log") {
                Text(EventLog.url.path).font(.caption).textSelection(.enabled)
                Button("Open the event log") { NSWorkspace.shared.open(EventLog.url) }
            }
        }.formStyle(.grouped)
    }
}

struct RuleRow: View {
    let info: RuleInfo
    @ObservedObject var settings: Settings

    private var cfg: Binding<RuleConfig> {
        Binding(get: { settings.data.rule(info.id) }, set: { settings.data.rules[info.id.rawValue] = $0 })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Toggle(info.title, isOn: cfg.enabled).toggleStyle(.switch).font(.headline)
                Spacer()
                Picker("", selection: cfg.level) { ForEach(AlertLevel.allCases) { Text($0.label).tag($0) } }
                    .pickerStyle(.segmented).frame(width: 140).disabled(!cfg.wrappedValue.enabled)
            }
            Text(info.detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 18) {
                if info.hasThreshold {
                    Stepper(value: cfg.threshold, in: info.range, step: info.step) {
                        Text("Threshold: \(format(cfg.wrappedValue.threshold)) \(info.unit)").monospacedDigit()
                    }
                }
                Stepper(value: cfg.holdSeconds, in: 0...600, step: cfg.wrappedValue.holdSeconds >= 30 ? 10 : 1) {
                    Text("Must last: \(Int(cfg.wrappedValue.holdSeconds)) s").monospacedDigit()
                }
            }
            .font(.callout).disabled(!cfg.wrappedValue.enabled)
        }
        .padding(10)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
    }

    private func format(_ v: Double) -> String { v == v.rounded() ? String(Int(v)) : String(format: "%.1f", v) }
}
