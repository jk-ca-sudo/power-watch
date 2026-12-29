import Foundation
import Combine
import IOKit

enum RuleID: String, CaseIterable, Codable, Identifiable {
    case drainOnAC, batteryFallingOnAC, weakAdapter, adapterNearMax, notCharging, unplugged, lowBattery, highLoad, hotBattery
    var id: String { rawValue }
}

enum AlertLevel: String, Codable, CaseIterable, Identifiable {
    case notify   // one notification and one sound
    case alarm    // on-screen banner and a repeating alarm until it clears or is silenced
    var id: String { rawValue }
    var label: String { self == .notify ? "Notify" : "Alarm" }
}

struct RuleConfig: Codable, Equatable {
    var enabled: Bool
    var threshold: Double
    var holdSeconds: Double
    var level: AlertLevel
}

/// Static description of a rule: wording, units and the allowed threshold range.
struct RuleInfo {
    let id: RuleID
    let title: String
    let detail: String
    let unit: String
    let range: ClosedRange<Double>
    let step: Double
    let hasThreshold: Bool
    let defaults: RuleConfig

    /// A sensible "too weak" line for this Mac, judged by battery size:
    /// 16-inch MacBook Pro class 130 W, 14-inch class 65 W, MacBook Air class 30 W.
    static let expectedAdapterWatts: Double = {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return 60 }
        defer { IOObjectRelease(service) }
        func number(_ key: String) -> Any? {
            IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
        }
        let top = (number("DesignCapacity") as? NSNumber)?.doubleValue
        let nested = ((number("BatteryData") as? [String: Any])?["DesignCapacity"] as? NSNumber)?.doubleValue
        let mah = top ?? nested ?? 0
        if mah <= 0 { return 60 }
        return mah >= 8000 ? 130 : mah >= 5500 ? 65 : 30
    }()

    static let all: [RuleInfo] = [
        RuleInfo(id: .drainOnAC, title: "Draining while plugged in",
                 detail: "The adapter cannot keep up, so the battery is making up the difference. Trigger when the battery gives up at least this many watts.",
                 unit: "W", range: 0.5...50, step: 0.5, hasThreshold: true,
                 defaults: RuleConfig(enabled: true, threshold: 2, holdSeconds: 5, level: .alarm)),
        RuleInfo(id: .batteryFallingOnAC, title: "Battery level falling on adapter",
                 detail: "Catches a slow drain. Trigger when the charge has dropped this many points below its high mark since plugging in.",
                 unit: "pts", range: 1...20, step: 1, hasThreshold: true,
                 defaults: RuleConfig(enabled: true, threshold: 2, holdSeconds: 0, level: .alarm)),
        RuleInfo(id: .weakAdapter, title: "Underpowered adapter",
                 detail: "Trigger when the connected adapter has never offered this many watts (wrong charger, weak cable, hub or dock port). macOS reports only the wattage in force now, so a charger new to Power Watch can read low until the Mac asks it for more.",
                 unit: "W", range: 20...240, step: 5, hasThreshold: true,
                 defaults: RuleConfig(enabled: true, threshold: RuleInfo.expectedAdapterWatts, holdSeconds: 20, level: .notify)),
        RuleInfo(id: .adapterNearMax, title: "Adapter near its limit",
                 detail: "Trigger when the Mac pulls at least this share of the adapter's rating. The next step up is battery drain.",
                 unit: "%", range: 50...100, step: 1, hasThreshold: true,
                 defaults: RuleConfig(enabled: true, threshold: 95, holdSeconds: 10, level: .notify)),
        RuleInfo(id: .notCharging, title: "Plugged in but not charging",
                 detail: "Trigger when the battery is below this level, on the adapter, and gaining nothing.",
                 unit: "%", range: 10...95, step: 5, hasThreshold: true,
                 defaults: RuleConfig(enabled: true, threshold: 75, holdSeconds: 120, level: .notify)),
        RuleInfo(id: .unplugged, title: "Adapter disconnected",
                 detail: "Trigger when the Mac switches to battery power (cable pulled, outlet dead, charger failed).",
                 unit: "", range: 0...1, step: 1, hasThreshold: false,
                 defaults: RuleConfig(enabled: true, threshold: 0, holdSeconds: 2, level: .notify)),
        RuleInfo(id: .lowBattery, title: "Low battery",
                 detail: "Trigger when the charge is at or below this level and not rising.",
                 unit: "%", range: 5...60, step: 1, hasThreshold: true,
                 defaults: RuleConfig(enabled: true, threshold: 20, holdSeconds: 5, level: .alarm)),
        RuleInfo(id: .highLoad, title: "High system load",
                 detail: "Trigger when the Mac itself consumes at least this many watts.",
                 unit: "W", range: 20...250, step: 5, hasThreshold: true,
                 defaults: RuleConfig(enabled: false, threshold: 130, holdSeconds: 15, level: .notify)),
        RuleInfo(id: .hotBattery, title: "Hot battery",
                 detail: "Trigger when the battery reaches this temperature.",
                 unit: "°C", range: 30...60, step: 1, hasThreshold: true,
                 defaults: RuleConfig(enabled: true, threshold: 45, holdSeconds: 30, level: .notify)),
    ]
    static func info(_ id: RuleID) -> RuleInfo { all.first { $0.id == id }! }
}

enum MenuBarMode: String, Codable, CaseIterable, Identifiable {
    case input, system, battery, inputAndSystem, percentOfAdapter
    var id: String { rawValue }
    var label: String {
        switch self {
        case .input: return "Adapter input (W)"
        case .system: return "System load (W)"
        case .battery: return "Battery flow (W)"
        case .inputAndSystem: return "Input and load (W)"
        case .percentOfAdapter: return "Share of adapter (%)"
        }
    }
}

struct SettingsData: Codable, Equatable {
    var refreshInterval = 1.0
    var menuBarMode = MenuBarMode.input
    var rules: [String: RuleConfig] = [:]
    var alarmSound = "Siren"
    var notifySound = "Funk"
    var alarmRepeatSeconds = 3.0
    var speakAlarms = true
    var showOverlay = true
    var sendNotifications = true
    var renotifyMinutes = 10.0
    var forceVolume = false
    var forceVolumeLevel = 60.0
    var historyMinutes = 5.0

    func rule(_ id: RuleID) -> RuleConfig { rules[id.rawValue] ?? RuleInfo.info(id).defaults }
}

final class Settings: ObservableObject {
    static let key = "settings.v1"
    @Published var data: SettingsData { didSet { if data != oldValue { save() } } }

    init() {
        if let raw = UserDefaults.standard.data(forKey: Settings.key),
           let d = try? JSONDecoder().decode(SettingsData.self, from: raw) {
            data = d
        } else {
            data = SettingsData()
        }
    }

    private func save() {
        if let raw = try? JSONEncoder().encode(data) { UserDefaults.standard.set(raw, forKey: Settings.key) }
    }

    func resetRules() { data.rules = [:] }
}
