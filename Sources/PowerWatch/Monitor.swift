import Foundation
import Combine
import AppKit

/// Samples the power sensors on a timer, keeps a short history, and runs the alert rules.
final class Monitor: ObservableObject {
    let settings: Settings
    let reader = PowerReader()
    let engine = AlertEngine()
    var alerter: Alerter?
    var onTick: (() -> Void)?

    @Published private(set) var latest = Sample()
    @Published private(set) var history: [Sample] = []
    @Published private(set) var active: [ActiveAlert] = []
    @Published private(set) var silenced: Set<RuleID> = []
    @Published private(set) var snoozeUntil: Date?
    @Published private(set) var drillUntil: Date?

    private var timer: Timer?
    private var bag = Set<AnyCancellable>()

    init(settings: Settings) {
        self.settings = settings
        settings.$data.map(\.refreshInterval).removeDuplicates()
            .sink { [weak self] in self?.schedule(interval: $0) }.store(in: &bag)
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.tick()
        }
    }

    var isSnoozed: Bool { snoozeUntil.map { $0 > Date() } ?? false }

    /// Alarm-level alerts that should currently make noise.
    var soundingAlarms: [ActiveAlert] {
        isSnoozed ? [] : active.filter { $0.level == .alarm && !silenced.contains($0.rule) }
    }
    var hasAlarm: Bool { active.contains { $0.level == .alarm } }

    func start() { tick() }

    private func schedule(interval: Double) {
        timer?.invalidate()
        let t = Timer(timeInterval: max(0.25, interval), repeats: true) { [weak self] _ in self?.tick() }
        t.tolerance = 0.02
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func tick() {
        var s = reader.read()
        if let until = drillUntil {
            if until > Date() { applyDrill(&s) } else { drillUntil = nil }
        }
        latest = s
        history.append(s)
        let cutoff = s.time.addingTimeInterval(-settings.data.historyMinutes * 60)
        if let firstKeep = history.firstIndex(where: { $0.time >= cutoff }), firstKeep > 0 {
            history.removeFirst(firstKeep)
        }
        if let u = snoozeUntil, u <= Date() { snoozeUntil = nil }

        let events = engine.evaluate(s, settings: settings.data)
        for case .resolved(let id) in events { silenced.remove(id) }
        let now = engine.active
        if now != active { active = now }
        alerter?.handle(events)
        onTick?()
    }

    private func applyDrill(_ s: inout Sample) {
        s.simulated = true
        s.onAC = true
        if s.ratedW <= 0 { s.ratedW = 140; s.adapterName = "Drill adapter" }
        s.inputW = s.ratedW
        s.systemW = s.ratedW + 22
        s.batteryW = -25
        // With the battery buffer on, the drill pretends the charge has reached the floor, so the alarm still sounds.
        if settings.data.inBuffer(s.percent) { s.percent = settings.data.bufferFloor }
        s.inputV = 28; s.inputA = s.ratedW / 28
        s.contractW = s.ratedW; s.contractV = 28
    }

    /// Pretends the adapter is overwhelmed so the alarm path can be checked end to end.
    func runDrill(seconds: Double = 25) {
        EventLog.write("DRILL started (\(Int(seconds)) s of simulated drain)")
        silenced.removeAll(); snoozeUntil = nil
        drillUntil = Date().addingTimeInterval(seconds)
        tick()
    }

    func silenceAll() {
        silenced.formUnion(active.map(\.rule))
        alerter?.refresh(); onTick?()
    }

    func silence(_ id: RuleID) {
        silenced.insert(id)
        alerter?.refresh(); onTick?()
    }

    func snooze(minutes: Double) {
        snoozeUntil = minutes > 0 ? Date().addingTimeInterval(minutes * 60) : nil
        EventLog.write(minutes > 0 ? "SNOOZE \(Int(minutes)) min" : "SNOOZE ended")
        alerter?.refresh(); onTick?()
    }

    // Window statistics for the dashboard.
    var peakInputW: Double { history.map(\.inputW).max() ?? 0 }
    var avgInputW: Double {
        let on = history.filter(\.onAC)
        return on.isEmpty ? 0 : on.map(\.inputW).reduce(0, +) / Double(on.count)
    }
}
