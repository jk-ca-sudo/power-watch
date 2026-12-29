import AppKit
import Foundation
import ServiceManagement

let args = CommandLine.arguments

func line(_ s: Sample) -> String {
    String(format: "%@  AC=%@  in=%6.1fW  load=%6.1fW  batt=%+6.1fW  %3.0f%%  rated=%3.0fW  contract=%3.0fW  %.1fV x %.2fA  temp=%@  %@",
           ISO8601DateFormatter().string(from: s.time), s.onAC ? "yes" : "no ", s.inputW, s.systemW, s.batteryW, s.percent, s.ratedW, s.contractW,
           s.inputV, s.inputA, s.tempC.map { String(format: "%.1fC", $0) } ?? "?", s.live ? "live" : "SLOW")
}

if args.contains("--probe") {
    print(PowerReader().probe())
    exit(0)
}
if let i = args.firstIndex(of: "--sample") {
    let n = args.count > i + 1 ? Int(args[i + 1]) ?? 5 : 5
    let r = PowerReader()
    for k in 0..<n { print(line(r.read())); if k < n - 1 { Thread.sleep(forTimeInterval: 1) } }
    exit(0)
}
if let i = args.firstIndex(of: "--set-adapter-rating"), args.count > i + 1, let wv = Double(args[i + 1]) {
    let s = PowerReader().read()
    guard s.onAC, !s.adapterKey.isEmpty else { print("No adapter connected"); exit(1) }
    AdapterMemory.set(key: s.adapterKey, watts: max(wv, s.contractW))
    print("Saved \(Int(max(wv, s.contractW))) W for the connected adapter")
    exit(0)
}
if let i = args.firstIndex(of: "--render"), args.count > i + 1 {
    Sounds.muted = true
    MainActor.assumeIsolated { renderPreviews(to: args[i + 1]) }
    exit(0)
}
if let i = args.firstIndex(of: "--login-item"), args.count > i + 1 {
    do {
        if args[i + 1] == "on" { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
    } catch { print("Login item change failed: \(error.localizedDescription)") }
    print("Open at login: \(SMAppService.mainApp.status == .enabled ? "on" : "off")")
    exit(0)
}
if args.contains("--selftest") {
    exit(runSelfTest() ? 0 : 1)
}

// One copy only.
if let id = Bundle.main.bundleIdentifier,
   NSRunningApplication.runningApplications(withBundleIdentifier: id).count > 1 {
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
