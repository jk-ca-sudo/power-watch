import Foundation

struct ActiveAlert: Identifiable, Equatable {
    let rule: RuleID
    var level: AlertLevel
    var message: String
    var since: Date
    var id: String { rule.rawValue }
}

enum AlertEvent: Equatable {
    case fired(ActiveAlert)
    case resolved(RuleID)
}

/// Pure decision logic: turns a stream of samples into fired and resolved alerts.
/// No UI, no clock of its own, so it can be tested with synthetic samples.
final class AlertEngine {
    private struct State {
        var conditionSince: Date?
        var clearSince: Date?
        var active: ActiveAlert?
    }
    private var states: [RuleID: State] = [:]
    private var peakPercentOnAC: Double?
    private var first = true
    /// The charge is above the owner's battery buffer floor, so the drain alerts stay quiet.
    private var inBuffer = false
    /// A condition must stay false this long before an alert clears (stops flapping).
    var clearHold: TimeInterval = 4

    var active: [ActiveAlert] {
        RuleID.allCases.compactMap { states[$0]?.active }
    }

    func reset() { states = [:]; peakPercentOnAC = nil; first = true }

    func evaluate(_ s: Sample, settings: SettingsData) -> [AlertEvent] {
        let now = s.time
        var events: [AlertEvent] = []
        inBuffer = settings.inBuffer(s.percent)

        if s.onAC {
            peakPercentOnAC = max(peakPercentOnAC ?? s.percent, s.percent)
        } else {
            peakPercentOnAC = nil
        }

        for id in RuleID.allCases {
            let cfg = settings.rule(id)
            var st = states[id] ?? State()
            let (met, message) = cfg.enabled ? condition(id, s, cfg) : (false, "")

            if met {
                st.clearSince = nil
                if st.conditionSince == nil { st.conditionSince = now }
                // The Mac may simply have been started on battery: do not announce that as a disconnect.
                if first && id == .unplugged {
                    st.active = ActiveAlert(rule: id, level: cfg.level, message: message, since: now)
                } else if st.active == nil, now.timeIntervalSince(st.conditionSince!) >= cfg.holdSeconds {
                    let a = ActiveAlert(rule: id, level: cfg.level, message: message, since: now)
                    st.active = a
                    events.append(.fired(a))
                } else if st.active != nil {
                    st.active!.message = message
                    st.active!.level = cfg.level
                }
            } else {
                st.conditionSince = nil
                if st.active != nil {
                    if st.clearSince == nil { st.clearSince = now }
                    if !cfg.enabled || now.timeIntervalSince(st.clearSince!) >= clearHold {
                        st.active = nil
                        st.clearSince = nil
                        events.append(.resolved(id))
                    }
                }
            }
            states[id] = st
        }
        first = false
        return events
    }

    private func condition(_ id: RuleID, _ s: Sample, _ cfg: RuleConfig) -> (Bool, String) {
        func w(_ v: Double) -> String { String(format: "%.0f W", v) }
        switch id {
        case .drainOnAC:
            let drain = -s.batteryW
            return (s.onAC && drain >= cfg.threshold && !inBuffer,
                    "Battery is draining \(String(format: "%.1f", drain)) W while plugged in. Adapter gives \(w(s.inputW)), the Mac needs \(w(s.systemW)).")
        case .batteryFallingOnAC:
            let drop = (peakPercentOnAC ?? s.percent) - s.percent
            return (s.onAC && drop >= cfg.threshold && !inBuffer,
                    "Battery has fallen \(Int(drop)) points to \(Int(s.percent))% while plugged in.")
        case .weakAdapter:
            return (s.onAC && s.ratedW > 0 && s.ratedW < cfg.threshold,
                    "This adapter has offered at most \(w(s.ratedW)), below your \(w(cfg.threshold)) minimum.")
        case .adapterNearMax:
            return (s.onAC && s.ratedW > 0 && s.adapterUse * 100 >= cfg.threshold,
                    "Adapter at \(Int(s.adapterUse * 100))% of its \(w(s.ratedW)) rating (\(w(s.inputW))).")
        case .notCharging:
            return (s.onAC && s.percent < cfg.threshold && s.batteryW < 0.5,
                    "Plugged in at \(Int(s.percent))% but the battery is not charging.")
        case .unplugged:
            return (!s.onAC, "Adapter disconnected. Running on battery at \(Int(s.percent))%.")
        case .lowBattery:
            return (s.percent > 0 && s.percent <= cfg.threshold && s.batteryW < 0.5,
                    "Battery at \(Int(s.percent))%.")
        case .highLoad:
            return (s.systemW >= cfg.threshold, "System load is \(w(s.systemW)).")
        case .hotBattery:
            guard let t = s.tempC else { return (false, "") }
            return (t >= cfg.threshold, "Battery temperature is \(String(format: "%.1f", t)) °C.")
        }
    }
}
