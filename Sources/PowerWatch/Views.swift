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
        if hasAlarm || isDraining { return .bad }
        if !latest.onAC { return .battery }
        if !active.isEmpty || usingBuffer { return .warn }
        return .good
    }
    /// A real drain, by the owner's own threshold. A fraction of a watt trickling out of a full battery is normal.
    var isDraining: Bool { overDrainLine && !settings.data.inBuffer(latest.percent) }
    /// The same drain, while the charge is still above the owner's battery buffer floor: shown, not alarmed.
    var usingBuffer: Bool { overDrainLine && settings.data.inBuffer(latest.percent) }
    private var overDrainLine: Bool {
        latest.drainingOnAC && -latest.batteryW >= max(1, settings.data.rule(.drainOnAC).threshold)
    }
    var headline: String {
        let s = latest
        if isDraining { return "Draining battery while plugged in" }
        if usingBuffer { return "Battery is covering a peak (quiet above \(Int(settings.data.bufferFloor))%)" }
        if !s.onAC { return "On battery" }
        if s.batteryW > 0.5 { return "Adapter is keeping up and charging" }
        return "Adapter is keeping up"
    }
}

// MARK: Sizing

/// Every size in the panel goes through this, so Compact, Normal and Comfortable scale type and spacing together.
struct UI {
    var scale: CGFloat = 1
    func font(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font { .system(size: (size * scale).rounded(), weight: weight) }
    func s(_ v: CGFloat) -> CGFloat { (v * scale).rounded() }
    var width: CGFloat { s(400) }
    var height: CGFloat { s(590) }
}

private struct UIKey: EnvironmentKey { static let defaultValue = UI() }
extension EnvironmentValues { var ui: UI { get { self[UIKey.self] } set { self[UIKey.self] = newValue } } }

// MARK: Controls (drawn in SwiftUI so they scale with the text size)

struct SwitchStyle: ToggleStyle {
    @Environment(\.ui) var ui
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: ui.s(8)) {
            configuration.label
            Capsule()
                .fill(configuration.isOn ? Color.accentColor : Color.secondary.opacity(0.35))
                .frame(width: ui.s(34), height: ui.s(20))
                .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                    Circle().fill(.white).shadow(radius: 0.8, y: 0.5).padding(ui.s(2))
                }
                .animation(.snappy(duration: 0.18), value: configuration.isOn)
        }
        .contentShape(Rectangle())
        .onTapGesture { configuration.isOn.toggle() }
    }
}

struct Segmented<T: Hashable>: View {
    @Environment(\.ui) var ui
    let options: [(T, String)]
    @Binding var selection: T
    @Namespace private var ns

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.0) { value, label in
                Text(label)
                    .font(ui.font(12, selection == value ? .semibold : .regular))
                    .foregroundStyle(selection == value ? Color.white : Color.primary)
                    .lineLimit(1).fixedSize()
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, ui.s(5))
                    .background {
                        if selection == value {
                            RoundedRectangle(cornerRadius: ui.s(6)).fill(Color.accentColor).matchedGeometryEffect(id: "sel", in: ns)
                        }
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { withAnimation(.snappy(duration: 0.2)) { selection = value } }
            }
        }
        .padding(2)
        .background(Color.secondary.opacity(0.14), in: RoundedRectangle(cornerRadius: ui.s(8)))
    }
}

struct StepField: View {
    @Environment(\.ui) var ui
    let label: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: (Double) -> Double
    var text: (Double) -> String

    var body: some View {
        HStack(spacing: ui.s(6)) {
            Text(label).font(ui.font(12)).foregroundStyle(.secondary).lineLimit(1).fixedSize()
            Spacer(minLength: 2)
            round("minus") { value = max(range.lowerBound, value - step(value - 0.001)) }
            Text(text(value)).font(ui.font(13, .semibold)).monospacedDigit().lineLimit(1).fixedSize()
                .frame(minWidth: ui.s(46)).contentTransition(.numericText())
            round("plus") { value = min(range.upperBound, value + step(value)) }
        }
    }

    private func round(_ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button { withAnimation(.snappy(duration: 0.15)) { action() } } label: {
            Image(systemName: symbol).font(ui.font(10, .bold))
                .frame(width: ui.s(22), height: ui.s(22))
                .background(Color.secondary.opacity(0.18), in: Circle())
        }
        .buttonStyle(.plain)
    }
}

struct Card<Content: View>: View {
    @Environment(\.ui) var ui
    var title: String? = nil
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: ui.s(9)) {
            if let title { Text(title.uppercased()).font(ui.font(10.5, .semibold)).foregroundStyle(.secondary).kerning(0.5) }
            content
        }
        .padding(ui.s(11))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.secondary.opacity(0.09), in: RoundedRectangle(cornerRadius: ui.s(10)))
    }
}

struct PillButton: View {
    @Environment(\.ui) var ui
    let title: String
    var icon: String? = nil
    var prominent = false
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: ui.s(5)) {
                if let icon { Image(systemName: icon) }
                Text(title)
            }
            .font(ui.font(12, .medium))
            .padding(.horizontal, ui.s(11)).padding(.vertical, ui.s(5))
            .foregroundStyle(prominent ? Color.white : Color.primary)
            .background(prominent ? Color.accentColor : Color.secondary.opacity(0.18), in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

struct SoundPicker: View {
    @Environment(\.ui) var ui
    let label: String
    let choices: [String]
    @Binding var selection: String
    var body: some View {
        HStack(spacing: ui.s(8)) {
            Text(label).font(ui.font(13))
            Spacer()
            Menu {
                ForEach(choices, id: \.self) { c in Button(c) { selection = c; Sounds.play(c) } }
            } label: {
                HStack(spacing: ui.s(4)) { Text(selection); Image(systemName: "chevron.up.chevron.down").font(ui.font(9)) }
                    .font(ui.font(12, .medium))
                    .padding(.horizontal, ui.s(10)).padding(.vertical, ui.s(5))
                    .background(Color.secondary.opacity(0.18), in: Capsule())
            }
            .menuStyle(.button).buttonStyle(.plain).fixedSize()
            Button { Sounds.play(selection) } label: {
                Image(systemName: "play.fill").font(ui.font(10))
                    .frame(width: ui.s(24), height: ui.s(24)).background(Color.accentColor.opacity(0.9), in: Circle()).foregroundStyle(.white)
            }.buttonStyle(.plain)
        }
    }
}

// MARK: Panel

enum Tab: String, CaseIterable, Identifiable {
    case now, alerts, sounds, display, test
    var id: String { rawValue }
    var label: String { self == .now ? "Now" : rawValue.capitalized }
    var icon: String {
        switch self {
        case .now: return "bolt.fill"
        case .alerts: return "bell.badge.fill"
        case .sounds: return "speaker.wave.2.fill"
        case .display: return "textformat.size"
        case .test: return "checkmark.shield.fill"
        }
    }
}

struct RootView: View {
    @ObservedObject var monitor: Monitor
    @ObservedObject var settings: Settings
    var quit: () -> Void
    @State var tab: Tab = .now
    /// Preview drawing only: no scrolling, natural height.
    var flat = false
    @Namespace private var ns

    @ViewBuilder private var content: some View {
        switch tab {
        case .now: NowTab(monitor: monitor)
        case .alerts: AlertsTab(settings: settings)
        case .sounds: SoundsTab(settings: settings)
        case .display: DisplayTab(settings: settings, monitor: monitor)
        case .test: TestTab(monitor: monitor)
        }
    }

    var body: some View {
        let ui = UI(scale: settings.data.density.scale)
        VStack(spacing: 0) {
            statusStrip(ui)
            tabBar(ui)
            Divider()
            if flat {
                content.padding(ui.s(12))
            } else {
                ScrollView { content.padding(ui.s(12)) }
            }
            Divider()
            footer(ui)
        }
        .frame(width: ui.width, height: flat ? nil : ui.height)
        .environment(\.ui, ui)
    }

    /// Always in view, so the live numbers stay visible while a threshold is being tuned.
    private func statusStrip(_ ui: UI) -> some View {
        let s = monitor.latest
        return HStack(spacing: ui.s(8)) {
            Circle().fill(monitor.health.color).frame(width: ui.s(10), height: ui.s(10))
                .shadow(color: monitor.health.color.opacity(0.7), radius: 3)
            Text(monitor.headline).font(ui.font(14, .semibold)).lineLimit(1).minimumScaleFactor(0.75)
            Spacer(minLength: 4)
            if s.simulated {
                Text("DRILL").font(ui.font(9.5, .heavy)).padding(.horizontal, ui.s(6)).padding(.vertical, 2).background(.orange, in: Capsule())
            }
            Text(s.onAC ? String(format: "%.0f W in", s.inputW) : String(format: "%.0f W out", -s.batteryW))
                .font(ui.font(12, .medium)).monospacedDigit().foregroundStyle(.secondary)
        }
        .padding(.horizontal, ui.s(14)).padding(.top, ui.s(12)).padding(.bottom, ui.s(8))
    }

    private func tabBar(_ ui: UI) -> some View {
        HStack(spacing: ui.s(4)) {
            ForEach(Tab.allCases) { t in
                let selected = tab == t
                VStack(spacing: ui.s(3)) {
                    Image(systemName: t.icon).font(ui.font(15, .medium))
                        .overlay(alignment: .topTrailing) {
                            if t == .alerts && !monitor.active.isEmpty {
                                Text("\(monitor.active.count)").font(ui.font(8.5, .bold)).foregroundStyle(.white)
                                    .padding(.horizontal, ui.s(4)).padding(.vertical, 1)
                                    .background(monitor.hasAlarm ? Color.red : .orange, in: Capsule())
                                    .offset(x: ui.s(10), y: -ui.s(5))
                            }
                        }
                    Text(t.label).font(ui.font(10.5, selected ? .semibold : .regular))
                }
                .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, ui.s(6))
                .background {
                    if selected {
                        RoundedRectangle(cornerRadius: ui.s(8)).fill(Color.accentColor.opacity(0.14)).matchedGeometryEffect(id: "tab", in: ns)
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture { withAnimation(.snappy(duration: 0.22)) { tab = t } }
                .accessibilityAddTraits(.isButton)
                .accessibilityLabel(t.label)
            }
        }
        .padding(.horizontal, ui.s(10)).padding(.bottom, ui.s(8))
    }

    private func footer(_ ui: UI) -> some View {
        HStack(spacing: ui.s(6)) {
            if monitor.isSnoozed {
                PillButton(title: "Snoozed. End now", icon: "bell.slash.fill", prominent: true) { monitor.snooze(minutes: 0) }
            } else {
                Text("Snooze").font(ui.font(12)).foregroundStyle(.secondary)
                PillButton(title: "15 min") { monitor.snooze(minutes: 15) }
                PillButton(title: "1 hr") { monitor.snooze(minutes: 60) }
                PillButton(title: "4 hr") { monitor.snooze(minutes: 240) }
            }
            Spacer()
            PillButton(title: "Quit", action: quit)
        }
        .padding(.horizontal, ui.s(12)).padding(.vertical, ui.s(9))
    }
}

// MARK: Now

// The live figures change every second, so they are drawn without animation:
// animating them kept the whole panel redrawing and cost about a third of a CPU core.
struct NowTab: View {
    @Environment(\.ui) var ui
    @ObservedObject var monitor: Monitor

    var body: some View {
        let s = monitor.latest
        VStack(alignment: .leading, spacing: ui.s(11)) {
            ForEach(monitor.active) { a in
                HStack(alignment: .top, spacing: ui.s(8)) {
                    Image(systemName: a.level == .alarm ? "exclamationmark.triangle.fill" : "bell.fill")
                        .font(ui.font(14)).foregroundStyle(a.level == .alarm ? .red : .orange)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(RuleInfo.info(a.rule).title).font(ui.font(12.5, .semibold))
                        Text(a.message).font(ui.font(11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 2)
                    if a.level == .alarm && !monitor.silenced.contains(a.rule) {
                        PillButton(title: "Silence") { monitor.silence(a.rule) }
                    }
                }
                .padding(ui.s(9))
                .background((a.level == .alarm ? Color.red : Color.orange).opacity(0.12), in: RoundedRectangle(cornerRadius: ui.s(9)))
            }

            HStack(spacing: ui.s(8)) {
                Tile(title: "Adapter in", value: s.onAC ? watts(s.inputW) : "none", icon: "powerplug.fill", tint: .blue)
                Tile(title: "System load", value: watts(s.systemW), icon: "cpu", tint: .orange)
                Tile(title: s.batteryW < -0.05 ? "Battery out" : "Battery in", value: watts(s.batteryW, signed: true),
                     icon: "battery.75percent", tint: s.batteryW < -0.05 ? .red : .green)
            }

            if s.onAC && s.ratedW > 0 {
                VStack(alignment: .leading, spacing: ui.s(5)) {
                    HStack {
                        Text("Adapter use").font(ui.font(13, .medium))
                        Spacer()
                        Text("\(Int((s.adapterUse * 100).rounded()))% of \(Int(s.ratedW)) W").font(ui.font(13)).monospacedDigit()
                    }
                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.secondary.opacity(0.18))
                            Capsule().fill(s.adapterUse >= 0.95 ? Color.red : s.adapterUse >= 0.8 ? .orange : .blue)
                                .frame(width: max(4, g.size.width * min(1, s.adapterUse)))
                        }
                    }.frame(height: ui.s(9))
                    Text("Headroom \(watts(max(0, s.ratedW - s.inputW)))  ·  peak \(watts(monitor.peakInputW))  ·  average \(watts(monitor.avgInputW))")
                        .font(ui.font(11)).foregroundStyle(.secondary).monospacedDigit()
                }
            }

            HistoryChart(history: monitor.history, rated: s.onAC ? s.ratedW : 0)
                .frame(height: ui.s(128))

            Grid(alignment: .leading, horizontalSpacing: ui.s(12), verticalSpacing: ui.s(3)) {
                GridRow { Text("Adapter").foregroundStyle(.secondary)
                    Text(s.onAC ? "\(s.adapterName.isEmpty ? "Adapter" : s.adapterName), up to \(Int(s.ratedW)) W" : "Not connected") }
                if s.onAC && s.contractW > 0 {
                    GridRow { Text("Contract now").foregroundStyle(.secondary)
                        Text(String(format: "%.0f W at %.0f V", s.contractW, s.contractV)).monospacedDigit() }
                    GridRow { Text("Delivering").foregroundStyle(.secondary)
                        Text(String(format: "%.1f V × %.2f A", s.inputV, s.inputA)).monospacedDigit() }
                }
                GridRow { Text("Battery").foregroundStyle(.secondary)
                    Text("\(Int(s.percent))%" + (s.tempC.map { String(format: "  ·  %.1f °C", $0) } ?? "")).monospacedDigit() }
            }.font(ui.font(11.5))

            if monitor.alerter?.deferringToAIWatch == true {
                Label("AI Watch is running, so Power Watch stays quiet. AI Watch sounds the alarms.", systemImage: "bell.slash")
                    .font(ui.font(11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if !s.live {
                Label("Live sensors unavailable. Showing the slow system values (about 30 s behind).", systemImage: "exclamationmark.circle")
                    .font(ui.font(11.5)).foregroundStyle(.orange)
            }
        }
    }
}

struct Tile: View {
    @Environment(\.ui) var ui
    let title: String, value: String, icon: String
    let tint: Color
    var body: some View {
        VStack(alignment: .leading, spacing: ui.s(4)) {
            Label(title, systemImage: icon).font(ui.font(10.5)).foregroundStyle(.secondary).lineLimit(1)
            Text(value).font(ui.font(18, .semibold)).monospacedDigit().foregroundStyle(tint).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(ui.s(9))
        .background(tint.opacity(0.09), in: RoundedRectangle(cornerRadius: ui.s(10)))
    }
}

struct HistoryChart: View {
    @Environment(\.ui) var ui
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
        .chartXAxis { AxisMarks(values: .automatic(desiredCount: 3)) { _ in
            AxisGridLine(); AxisValueLabel(format: .dateTime.hour().minute().second()).font(ui.font(9.5)) } }
        .chartYAxis { AxisMarks { _ in AxisGridLine(); AxisValueLabel().font(ui.font(9.5)) } }
        .chartLegend(position: .bottom, spacing: ui.s(4)) {
            HStack(spacing: ui.s(12)) {
                ForEach([("Adapter in", Color.blue), ("System load", .orange), ("Battery", .green)], id: \.0) { name, color in
                    HStack(spacing: ui.s(4)) { Circle().fill(color).frame(width: ui.s(7), height: ui.s(7)); Text(name) }
                }
            }.font(ui.font(10.5)).foregroundStyle(.secondary)
        }
    }
}

// MARK: Alerts

struct AlertsTab: View {
    @Environment(\.ui) var ui
    @ObservedObject var settings: Settings

    var body: some View {
        VStack(alignment: .leading, spacing: ui.s(8)) {
            Text("Notify is one banner and a sound. Alarm puts a red banner on screen and repeats until it clears.")
                .font(ui.font(11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            BufferCard(settings: settings)
            ForEach(RuleInfo.all, id: \.id) { RuleCard(info: $0, settings: settings) }
            HStack { Spacer(); PillButton(title: "Restore default alerts", icon: "arrow.counterclockwise") { withAnimation { settings.resetRules() } } }
        }
    }
}

/// The battery buffer: lets the battery cover peaks on the adapter without a drain alert, down to a floor.
struct BufferCard: View {
    @Environment(\.ui) var ui
    @ObservedObject var settings: Settings

    var body: some View {
        let on = settings.data.bufferEnabled
        Card {
            HStack(spacing: ui.s(8)) {
                Text("Battery buffer").font(ui.font(13.5, .semibold)).foregroundStyle(on ? Color.primary : Color.secondary)
                Spacer(minLength: 2)
                Toggle(isOn: Binding(get: { on }, set: { v in withAnimation(.snappy(duration: 0.22)) { settings.data.bufferEnabled = v } })) { EmptyView() }
                    .toggleStyle(SwitchStyle()).fixedSize()
                    .accessibilityLabel("Battery buffer")
            }
            if on {
                Text("Under heavy load a Mac on its adapter dips into the battery for short peaks. While the charge stays above this level, the two drain alerts below stay quiet. At this level or lower they work as usual.")
                    .font(ui.font(11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                StepField(label: "Stay quiet above", value: $settings.data.bufferFloor, range: 20...99, step: { _ in 1 },
                          text: { "\(Int($0)) %" })
            }
        }
    }
}

struct RuleCard: View {
    @Environment(\.ui) var ui
    let info: RuleInfo
    @ObservedObject var settings: Settings

    private var cfg: Binding<RuleConfig> {
        Binding(get: { settings.data.rule(info.id) }, set: { settings.data.rules[info.id.rawValue] = $0 })
    }

    var body: some View {
        let on = cfg.wrappedValue.enabled
        Card {
            HStack(spacing: ui.s(8)) {
                Text(info.title).font(ui.font(13.5, .semibold)).foregroundStyle(on ? Color.primary : Color.secondary)
                    .lineLimit(1).minimumScaleFactor(0.85)
                Spacer(minLength: 2)
                if on {
                    Segmented(options: AlertLevel.allCases.map { ($0, $0.label) }, selection: cfg.level).frame(width: ui.s(112))
                }
                Toggle(isOn: Binding(get: { on }, set: { v in withAnimation(.snappy(duration: 0.22)) { cfg.wrappedValue.enabled = v } })) { EmptyView() }
                    .toggleStyle(SwitchStyle()).fixedSize()
                    .accessibilityLabel(info.title)
            }
            if on {
                Text(info.detail).font(ui.font(11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: ui.s(14)) {
                    if info.hasThreshold {
                        StepField(label: "Trips at", value: cfg.threshold, range: info.range, step: { _ in info.step },
                                  text: { "\(format($0)) \(info.unit)" })
                    }
                    StepField(label: info.hasThreshold ? "after" : "Trips after", value: cfg.holdSeconds, range: 0...600,
                              step: { $0 >= 60 ? 30 : $0 >= 20 ? 5 : 1 }, text: { $0 == 0 ? "0 s" : "\(Int($0)) s" })
                    if !info.hasThreshold { Spacer() }
                }
            }
        }
    }

    private func format(_ v: Double) -> String { v == v.rounded() ? String(Int(v)) : String(format: "%.1f", v) }
}

// MARK: Sounds

struct SoundsTab: View {
    @Environment(\.ui) var ui
    @ObservedObject var settings: Settings

    var body: some View {
        VStack(alignment: .leading, spacing: ui.s(10)) {
            Card(title: "Alarm") {
                SoundPicker(label: "Sound", choices: Sounds.alarmChoices, selection: $settings.data.alarmSound)
                StepField(label: "Repeats every", value: $settings.data.alarmRepeatSeconds, range: 2...60,
                          step: { $0 >= 10 ? 5 : 1 }, text: { "\(Int($0)) s" })
                row("Red banner on screen", "Shows through Focus and full screen", $settings.data.showOverlay)
                row("Speak the warning aloud", nil, $settings.data.speakAlarms)
                row("Raise the volume if muted or low", nil, $settings.data.forceVolume)
                if settings.data.forceVolume {
                    StepField(label: "To at least", value: $settings.data.forceVolumeLevel, range: 20...100, step: { _ in 10 }, text: { "\(Int($0))%" })
                }
            }
            Card(title: "Notify") {
                SoundPicker(label: "Sound", choices: Sounds.notifyChoices, selection: $settings.data.notifySound)
                StepField(label: "Remind while it lasts", value: $settings.data.renotifyMinutes, range: 0...120,
                          step: { _ in 5 }, text: { $0 == 0 ? "never" : "\(Int($0)) min" })
            }
            Card(title: "Notification Center") {
                row("Post alerts to Notification Center", nil, $settings.data.sendNotifications)
            }
        }
    }

    private func row(_ title: String, _ note: String?, _ value: Binding<Bool>) -> some View {
        Toggle(isOn: Binding(get: { value.wrappedValue }, set: { v in withAnimation(.snappy(duration: 0.2)) { value.wrappedValue = v } })) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(ui.font(13))
                if let note { Text(note).font(ui.font(10.5)).foregroundStyle(.secondary) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }.toggleStyle(SwitchStyle())
    }
}

// MARK: Display

struct DisplayTab: View {
    @Environment(\.ui) var ui
    @ObservedObject var settings: Settings
    @ObservedObject var monitor: Monitor
    @State private var loginItem = SMAppService.mainApp.status == .enabled
    @State private var loginError = ""
    @State private var ratingEntry = 0.0
    @State private var savedRating = false

    var body: some View {
        let s = monitor.latest
        VStack(alignment: .leading, spacing: ui.s(10)) {
            Card(title: "Text size") {
                Segmented(options: Density.allCases.map { ($0, $0.label) }, selection: $settings.data.density)
                Text("Sizes the type, spacing and controls here, and the watt figure in the menu bar.")
                    .font(ui.font(11)).foregroundStyle(.secondary)
            }
            Card(title: "Menu bar shows") {
                ForEach(MenuBarMode.allCases) { m in
                    let selected = settings.data.menuBarMode == m
                    HStack(spacing: ui.s(8)) {
                        Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                            .font(ui.font(14)).foregroundStyle(selected ? Color.accentColor : Color.secondary)
                        Text(m.label).font(ui.font(13))
                        Spacer()
                        Text(m.example).font(ui.font(11.5, .medium)).monospacedDigit().foregroundStyle(.secondary)
                            .padding(.horizontal, ui.s(7)).padding(.vertical, 2)
                            .background(Color.secondary.opacity(0.14), in: RoundedRectangle(cornerRadius: ui.s(5)))
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { withAnimation(.snappy(duration: 0.15)) { settings.data.menuBarMode = m } }
                }
            }
            Card(title: "Refresh every") {
                Segmented(options: [(0.5, "½ s"), (1.0, "1 s"), (2.0, "2 s"), (5.0, "5 s")], selection: $settings.data.refreshInterval)
            }
            Card(title: "Chart covers") {
                Segmented(options: [(2.0, "2 min"), (5.0, "5 min"), (15.0, "15 min"), (30.0, "30 min")], selection: $settings.data.historyMinutes)
            }
            Card(title: "Startup") {
                Toggle(isOn: Binding(get: { loginItem }, set: { on in
                    do {
                        if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                        loginError = ""
                    } catch { loginError = error.localizedDescription }
                    loginItem = SMAppService.mainApp.status == .enabled
                })) { Text("Open at login").font(ui.font(13)).frame(maxWidth: .infinity, alignment: .leading) }
                .toggleStyle(SwitchStyle())
                if !loginError.isEmpty { Text(loginError).font(ui.font(11)).foregroundStyle(.red) }
            }
            Card(title: "Connected adapter") {
                if s.onAC && !s.simulated {
                    Text("macOS reports only the wattage in force at the moment, and a large charger often sits lower when the Mac needs little. Power Watch remembers the highest it has seen. Set the number printed on the charger if it reads low.")
                        .font(ui.font(11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Text("Now agreed").font(ui.font(12)).foregroundStyle(.secondary)
                        Spacer()
                        Text(String(format: "%.0f W at %.0f V", s.contractW, s.contractV)).font(ui.font(12.5, .medium)).monospacedDigit()
                    }
                    StepField(label: "Charger rating", value: Binding(get: { ratingEntry > 0 ? ratingEntry : s.ratedW },
                                                                    set: { ratingEntry = $0; savedRating = false }),
                              range: 5...300, step: { _ in 5 }, text: { "\(Int($0)) W" })
                    HStack {
                        PillButton(title: "Forget remembered chargers") { AdapterMemory.forgetAll(); ratingEntry = 0 }
                        Spacer()
                        if ratingEntry > 0 && ratingEntry != s.ratedW {
                            PillButton(title: "Save rating", prominent: true) {
                                AdapterMemory.set(key: s.adapterKey, watts: max(ratingEntry, s.contractW)); savedRating = true
                            }
                        } else if savedRating {
                            Label("Saved", systemImage: "checkmark.circle.fill").font(ui.font(12)).foregroundStyle(.green)
                        }
                    }
                } else {
                    Text("No adapter connected").font(ui.font(12.5)).foregroundStyle(.secondary)
                }
            }
        }
    }
}

// MARK: Test

struct TestTab: View {
    @Environment(\.ui) var ui
    @ObservedObject var monitor: Monitor

    var body: some View {
        VStack(alignment: .leading, spacing: ui.s(10)) {
            Card(title: "Drain drill") {
                Text("Feeds the alert rules a made-up reading for 25 seconds: the adapter at its limit and the battery draining 25 W. Everything fires as it would for real. Nothing on the Mac changes.")
                    .font(ui.font(11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack {
                    PillButton(title: monitor.drillUntil == nil ? "Run the drill" : "Drill running…", icon: "play.fill", prominent: monitor.drillUntil == nil) {
                        if monitor.drillUntil == nil { monitor.runDrill() }
                    }
                    PillButton(title: "Play the alarm once", icon: "speaker.wave.2.fill") { monitor.alerter?.testAlarm() }
                }
            }
            Card(title: "Event log") {
                Text("Every alert, clear, snooze and drill is written with its time.")
                    .font(ui.font(11.5)).foregroundStyle(.secondary)
                PillButton(title: "Open the event log", icon: "doc.text") { NSWorkspace.shared.open(EventLog.url) }
            }
            Card(title: "About") {
                infoRow("Version", Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev")
                infoRow("Readings", monitor.latest.live ? "Live sensors, every \(monitor.settings.data.refreshInterval == 0.5 ? "½" : String(Int(monitor.settings.data.refreshInterval))) s" : "Slow system values")
                infoRow("Rules switched on", "\(RuleID.allCases.filter { monitor.settings.data.rule($0).enabled }.count) of \(RuleID.allCases.count)")
            }
        }
    }

    private func infoRow(_ k: String, _ v: String) -> some View {
        HStack { Text(k).foregroundStyle(.secondary); Spacer(); Text(v).monospacedDigit() }.font(ui.font(12.5))
    }
}
