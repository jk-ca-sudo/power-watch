import Foundation

/// Drives the alert rules with made-up readings and checks what fires. Run with `--selftest`.
func runSelfTest() -> Bool {
    var failures = 0
    func check(_ name: String, _ ok: Bool) {
        print((ok ? "PASS  " : "FAIL  ") + name)
        if !ok { failures += 1 }
    }
    let cfg = SettingsData()
    let t0 = Date(timeIntervalSince1970: 1_000_000)
    func sample(_ dt: Double, ac: Bool = true, input: Double = 80, load: Double = 60, batt: Double = 10,
                pct: Double = 90, rated: Double = 140, temp: Double = 30) -> Sample {
        var s = Sample()
        s.time = t0.addingTimeInterval(dt); s.onAC = ac; s.inputW = input; s.systemW = load; s.batteryW = batt
        s.percent = pct; s.ratedW = rated; s.tempC = temp
        return s
    }
    func fired(_ ev: [AlertEvent]) -> [RuleID] { ev.compactMap { if case .fired(let a) = $0 { return a.rule }; return nil } }
    func resolved(_ ev: [AlertEvent]) -> [RuleID] { ev.compactMap { if case .resolved(let r) = $0 { return r }; return nil } }

    // 1. Healthy: nothing fires.
    var e = AlertEngine()
    var all: [AlertEvent] = []
    for i in 0..<30 { all += e.evaluate(sample(Double(i)), settings: cfg) }
    check("healthy adapter raises nothing", all.isEmpty)

    // 2. Drain on AC fires after the 5 s hold, not before, as an alarm; clears after recovery.
    e = AlertEngine(); all = []
    for i in 0..<5 { all += e.evaluate(sample(Double(i), input: 140, load: 165, batt: -25), settings: cfg) }
    check("drain does not fire before the hold time", !fired(all).contains(.drainOnAC))
    all += e.evaluate(sample(5, input: 140, load: 165, batt: -25), settings: cfg)
    check("drain fires at the hold time", fired(all).contains(.drainOnAC))
    check("drain is an alarm", e.active.first { $0.rule == .drainOnAC }?.level == .alarm)
    check("adapter near limit does not fire before its 10 s hold", !fired(all).contains(.adapterNearMax))
    var later: [AlertEvent] = []
    for i in 6..<20 { later += e.evaluate(sample(Double(i)), settings: cfg) }
    check("drain clears after recovery", resolved(later).contains(.drainOnAC) && e.active.isEmpty)

    // 3. A one-second dip is ignored.
    e = AlertEngine(); all = []
    for i in 0..<20 { all += e.evaluate(sample(Double(i), batt: i == 7 ? -30 : 5), settings: cfg) }
    check("brief dip is ignored", all.isEmpty)

    // 4. Small discharge under the threshold is ignored.
    e = AlertEngine(); all = []
    for i in 0..<20 { all += e.evaluate(sample(Double(i), batt: -1), settings: cfg) }
    check("discharge under the threshold is ignored", !fired(all).contains(.drainOnAC))

    // 5. Battery percentage sliding on AC.
    e = AlertEngine(); all = []
    for i in 0..<10 { all += e.evaluate(sample(Double(i), batt: -1, pct: 90 - Double(i) * 0.5), settings: cfg) }
    check("falling charge on adapter fires", fired(all).contains(.batteryFallingOnAC))

    // 5b. Battery buffer: both drain alerts stay quiet above the floor and work at or below it.
    var buf = SettingsData(); buf.bufferEnabled = true; buf.bufferFloor = 80
    e = AlertEngine(); all = []
    for i in 0..<60 { all += e.evaluate(sample(Double(i), input: 140, load: 165, batt: -25, pct: 100 - Double(i) * 0.3), settings: buf) }
    check("buffer: no drain alert from 100% down to 82%", !fired(all).contains(.drainOnAC) && !fired(all).contains(.batteryFallingOnAC))
    for i in 60..<63 { all += e.evaluate(sample(Double(i), input: 140, load: 165, batt: -25, pct: 81), settings: buf) }
    check("buffer: still quiet at 81%", fired(all).filter { $0 == .drainOnAC || $0 == .batteryFallingOnAC }.isEmpty)
    all = []
    all += e.evaluate(sample(63, input: 140, load: 165, batt: -25, pct: 80), settings: buf)
    check("buffer: falling-charge alert fires on reaching 80%", fired(all).contains(.batteryFallingOnAC))
    check("buffer: watt drain alert waits for its own delay at 80%", !fired(all).contains(.drainOnAC))
    for i in 64..<70 { all += e.evaluate(sample(Double(i), input: 140, load: 165, batt: -25, pct: 80), settings: buf) }
    check("buffer: watt drain alert fires at 80% after its delay", fired(all).contains(.drainOnAC))
    var back: [AlertEvent] = []
    for i in 70..<80 { back += e.evaluate(sample(Double(i), batt: 20, pct: 81), settings: buf) }
    check("buffer: both clear once the charge is back above the floor", resolved(back).contains(.drainOnAC) && resolved(back).contains(.batteryFallingOnAC) && e.active.isEmpty)
    e = AlertEngine(); all = []
    for i in 0..<20 { all += e.evaluate(sample(Double(i), input: 140, load: 165, batt: -25, pct: 70), settings: buf) }
    check("buffer: a drain that starts below the floor alarms as before", fired(all).contains(.drainOnAC))
    check("buffer: off by default", !SettingsData().bufferEnabled && !SettingsData().inBuffer(100))
    let old = (try? JSONDecoder().decode(SettingsData.self, from: Data("{\"refreshInterval\":1}".utf8))) ?? buf
    check("buffer: settings saved by an older version load with the buffer off", !old.bufferEnabled && old.bufferFloor == 80)

    // 5c. Load is worked out from the same second's adapter and battery readings.
    #if arch(arm64)
    check("load: adapter in less battery charging", PowerReader.alignedLoad(reported: 40, inputW: 100, batteryW: 30, hasBattery: true) == 70)
    check("load: adapter in plus battery draining", PowerReader.alignedLoad(reported: 40, inputW: 87, batteryW: -25, hasBattery: true) == 112)
    check("load: on battery alone", PowerReader.alignedLoad(reported: 40, inputW: 0, batteryW: -33, hasBattery: true) == 33)
    #endif
    check("load: a desktop keeps the reported figure", PowerReader.alignedLoad(reported: 40, inputW: 0, batteryW: 0, hasBattery: false) == 40)

    // 6. Weak adapter.
    e = AlertEngine(); all = []
    for i in 0..<25 { all += e.evaluate(sample(Double(i), input: 50, load: 40, rated: 60), settings: cfg) }
    check("underpowered adapter fires", fired(all).contains(.weakAdapter))

    // 7. Unplug: silent when starting on battery, fires on a real disconnect.
    e = AlertEngine(); all = []
    for i in 0..<6 { all += e.evaluate(sample(Double(i), ac: false, input: 0, batt: -30, rated: 0), settings: cfg) }
    check("starting on battery is not announced", !fired(all).contains(.unplugged))
    e = AlertEngine(); all = []
    for i in 0..<5 { all += e.evaluate(sample(Double(i)), settings: cfg) }
    for i in 5..<10 { all += e.evaluate(sample(Double(i), ac: false, input: 0, batt: -30, rated: 0), settings: cfg) }
    check("pulling the adapter fires", fired(all).contains(.unplugged))
    check("no drain alarm when simply on battery", !fired(all).contains(.drainOnAC))

    // 8. Disabled rule stays quiet; custom threshold is honored.
    var custom = SettingsData()
    custom.rules[RuleID.drainOnAC.rawValue] = RuleConfig(enabled: false, threshold: 2, holdSeconds: 5, level: .alarm)
    e = AlertEngine(); all = []
    for i in 0..<20 { all += e.evaluate(sample(Double(i), batt: -25), settings: custom) }
    check("disabled rule stays quiet", !fired(all).contains(.drainOnAC))
    custom.rules[RuleID.drainOnAC.rawValue] = RuleConfig(enabled: true, threshold: 30, holdSeconds: 0, level: .notify)
    e = AlertEngine(); all = []
    for i in 0..<5 { all += e.evaluate(sample(Double(i), batt: -25), settings: custom) }
    check("custom threshold is honored (25 W under a 30 W trigger)", !fired(all).contains(.drainOnAC))
    all += e.evaluate(sample(6, batt: -31), settings: custom)
    check("custom threshold and zero hold fire at once", fired(all).contains(.drainOnAC))

    // 9. Low battery and hot battery.
    e = AlertEngine(); all = []
    for i in 0..<40 { all += e.evaluate(sample(Double(i), ac: false, input: 0, batt: -20, pct: 15, rated: 0, temp: 50), settings: cfg) }
    check("low battery fires", fired(all).contains(.lowBattery))
    check("hot battery fires", fired(all).contains(.hotBattery))

    // 10. Live sensors answer on this Mac.
    let r = PowerReader()
    let s = r.read()
    print("      reading: " + line(s))
    check("live sensors available", r.hasSMC && s.live)
    check("reading is plausible", s.systemW > 1 && s.systemW < 400 && s.percent > 0 && s.percent <= 100)

    print(failures == 0 ? "ALL PASSED" : "\(failures) FAILED")
    return failures == 0
}

import SwiftUI

/// Draws the dashboard and the alarm banner to PNG files for a look without opening the app (`--render <folder>`).
@MainActor func renderPreviews(to dir: String) {
    let settings = Settings()
    settings.persist = false
    settings.data = SettingsData()   // show the defaults, not the owner's own choices
    let monitor = Monitor(settings: settings)
    // Half a minute of real readings, so the chart has something to show.
    for _ in 0..<60 { monitor.tick(); Thread.sleep(forTimeInterval: 0.5) }
    _ = NSApplication.shared
    func save<V: View>(_ v: V, _ name: String, dark: Bool = false) {
        NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let r = ImageRenderer(content: v.background(Color(nsColor: .windowBackgroundColor)).environment(\.colorScheme, dark ? .dark : .light))
        r.scale = 2
        guard let img = r.nsImage, let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else { print("render failed: \(name)"); return }
        try? png.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name))
        print("wrote \(name)")
    }
    for d in Density.allCases {
        settings.data.density = d
        for tab in Tab.allCases where d == .normal || tab == .now || tab == .alerts {
            settings.data.bufferEnabled = tab == .alerts   // show the buffer card opened up
            save(RootView(monitor: monitor, settings: settings, quit: {}, tab: tab, flat: true), "\(tab.rawValue)-\(d.rawValue).png")
            if d == .normal {
                save(RootView(monitor: monitor, settings: settings, quit: {}, tab: tab, flat: true), "\(tab.rawValue)-\(d.rawValue)-dark.png", dark: true)
            }
        }
    }
    settings.data.density = .normal
    monitor.runDrill(seconds: 60)
    for _ in 0..<26 { monitor.tick(); Thread.sleep(forTimeInterval: 0.5) }
    save(RootView(monitor: monitor, settings: settings, quit: {}, tab: .now, flat: true), "now-alarm.png")
    save(RootView(monitor: monitor, settings: settings, quit: {}, tab: .now, flat: true), "now-alarm-dark.png", dark: true)
    save(OverlayView(monitor: monitor), "banner.png")
}
