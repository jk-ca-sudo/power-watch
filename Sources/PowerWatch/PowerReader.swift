import Foundation
import IOKit
import IOKit.ps

/// One instantaneous reading of the Mac's power flows. Watts throughout.
struct Sample {
    var time = Date()
    var onAC = false
    var inputW = 0.0        // power arriving from the adapter (DC in)
    var systemW = 0.0       // what the Mac itself is consuming
    var batteryW = 0.0      // + charging, - discharging
    var percent = 0.0
    var ratedW = 0.0        // the most this adapter is known to offer
    var contractW = 0.0     // what the Mac and adapter have agreed on right now (it moves)
    var contractV = 0.0
    var adapterKey = ""
    var adapterName = ""
    var inputV = 0.0
    var inputA = 0.0
    var tempC: Double? = nil
    var live = true         // false when falling back to the slow registry values
    var simulated = false

    /// Share of the adapter's rating currently in use (0...1+).
    var adapterUse: Double { ratedW > 0 ? inputW / ratedW : 0 }
    var drainingOnAC: Bool { onAC && batteryW < 0 }
}

/// macOS reports only the wattage of the power contract in force, and a big charger steps down
/// (for example 140 W at 28 V to 94 W at 20 V) when the Mac needs little. This remembers the
/// highest wattage each charger has shown, so the rating stays put.
enum AdapterMemory {
    private static let key = "adapters.v1"

    static func fingerprint(_ d: [String: Any]) -> String {
        var parts = ["FamilyCode", "AdapterID", "Name", "Description", "Model", "Manufacturer", "SerialString"].map { "\(d[$0] ?? "")" }
        if let menu = d["UsbHvcMenu"] as? [[String: Any]] {
            parts += menu.compactMap { e in
                guard let v = (e["MaxVoltage"] as? NSNumber)?.intValue, let c = (e["MaxCurrent"] as? NSNumber)?.intValue, v != 65535 else { return nil }
                return "\(v)x\(c)"
            }
        }
        return parts.joined(separator: "|")
    }

    static func rating(key k: String, contract: Double) -> Double {
        var all = UserDefaults.standard.dictionary(forKey: key) as? [String: Double] ?? [:]
        let known = all[k] ?? 0
        if contract > known {
            all[k] = contract
            UserDefaults.standard.set(all, forKey: key)
            return contract
        }
        return known
    }

    /// Lets the owner state a charger's rating outright.
    static func set(key k: String, watts: Double) {
        var all = UserDefaults.standard.dictionary(forKey: key) as? [String: Double] ?? [:]
        all[k] = watts
        UserDefaults.standard.set(all, forKey: key)
    }

    static func forgetAll() { UserDefaults.standard.removeObject(forKey: key) }
}

final class PowerReader {
    private let smc = SMC()
    var hasSMC: Bool { smc != nil }

    /// The Mac's own load figure (`PSTR`) runs a second behind the adapter and battery figures on
    /// Apple silicon: it is last second's adapter input minus an older battery reading. So on a
    /// laptop the load is worked out from this second's readings instead: what comes in from the
    /// adapter, less what goes into the battery (or plus what comes out of it). The three numbers
    /// on screen then always add up. Desktops and Intel Macs keep the reported figure.
    static func alignedLoad(reported: Double, inputW: Double, batteryW: Double, hasBattery: Bool) -> Double {
        #if arch(arm64)
        guard hasBattery else { return reported }
        return max(0, inputW - batteryW)
        #else
        return reported
        #endif
    }

    func read() -> Sample {
        var s = Sample()

        // Adapter presence and rating: IOKit power-source API (updates on plug events).
        if let type = IOPSGetProvidingPowerSourceType(nil)?.takeRetainedValue() as String? {
            s.onAC = (type == kIOPMACPowerKey)
        }
        if let d = IOPSCopyExternalPowerAdapterDetails()?.takeRetainedValue() as? [String: Any] {
            s.contractW = (d[kIOPSPowerAdapterWattsKey] as? NSNumber)?.doubleValue ?? 0
            s.contractV = ((d["AdapterVoltage"] as? NSNumber)?.doubleValue ?? 0) / 1000
            s.adapterName = (d["Name"] as? String) ?? (d["Description"] as? String) ?? ""
            s.adapterKey = AdapterMemory.fingerprint(d)
            s.ratedW = AdapterMemory.rating(key: s.adapterKey, contract: s.contractW)
            if !s.onAC, s.contractW > 0 { s.onAC = true }
        }

        if let smc, let pdtr = smc.double("PDTR"), let pstr = smc.double("PSTR") {
            s.inputW = max(0, pdtr)
            s.systemW = max(0, pstr)
            if let mw = smc.double("B0AP") {
                s.batteryW = mw / 1000
            } else if let ma = smc.double("B0AC"), let mv = smc.double("B0AV") {
                s.batteryW = ma * mv / 1_000_000
            }
            s.inputV = smc.double("VD0R") ?? 0
            s.inputA = smc.double("ID0R") ?? 0
            s.systemW = PowerReader.alignedLoad(reported: s.systemW, inputW: s.onAC ? s.inputW : 0, batteryW: s.batteryW, hasBattery: true)
            s.percent = smc.double("BUIC") ?? smc.double("BRSC") ?? 0
            if let t = smc.double("B0AT") {
                let c = t / 10 - 273.15
                if c > -20 && c < 100 { s.tempC = c }
            }
            if !s.onAC { s.inputW = 0; s.inputV = 0; s.inputA = 0 }
        } else {
            s.live = false
            readRegistry(into: &s)
        }
        if s.percent == 0 { s.percent = registryPercent() }
        return s
    }

    /// Slow fallback (values refresh only every ~30 s) for a Mac whose SMC lacks the power keys.
    private func readRegistry(into s: inout Sample) {
        guard let p = batteryProperties() else { return }
        func signed(_ any: Any?) -> Double {
            guard let n = any as? NSNumber else { return 0 }
            return Double(n.int64Value)
        }
        let mv = signed(p["Voltage"]), ma = signed(p["InstantAmperage"] ?? p["Amperage"])
        s.batteryW = mv * ma / 1_000_000
        if let t = p["PowerTelemetryData"] as? [String: Any] {
            s.inputW = signed(t["SystemPowerIn"]) / 1000
            s.systemW = signed(t["SystemLoad"]) / 1000
            s.inputV = signed(t["SystemVoltageIn"]) / 1000
            s.inputA = signed(t["SystemCurrentIn"]) / 1000
        }
        s.percent = signed(p["CurrentCapacity"])
        let t = signed(p["Temperature"])
        if t > 0 { s.tempC = t / 100 }
    }

    private func registryPercent() -> Double {
        (batteryProperties()?["CurrentCapacity"] as? NSNumber)?.doubleValue ?? 0
    }

    private func batteryProperties() -> [String: Any]? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        var props: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &props, kCFAllocatorDefault, 0) == kIOReturnSuccess else { return nil }
        return props?.takeRetainedValue() as? [String: Any]
    }

    /// Diagnostic dump of the raw sensor keys (`--probe`).
    func probe() -> String {
        guard let smc else { return "SMC not available" }
        return ["PDTR", "PSTR", "B0AP", "B0AC", "B0AV", "VD0R", "ID0R", "BUIC", "BRSC", "B0AT", "AC-W", "ACPW", "ACDI"].map { k in
            guard let v = smc.read(k) else { return "\(k): missing" }
            return "\(k) [\(v.type)] = \(v.double.map { String($0) } ?? "?")"
        }.joined(separator: "\n")
    }
}
