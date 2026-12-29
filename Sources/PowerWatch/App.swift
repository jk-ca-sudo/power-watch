import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    let settings = Settings()
    lazy var monitor = Monitor(settings: settings)
    private var item: NSStatusItem!
    private let popover = NSPopover()
    private var settingsWindow: NSWindow?
    private var flash = false
    private var lastTitle = ""

    func applicationDidFinishLaunching(_ note: Notification) {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.target = self
        item.button?.action = #selector(toggle)
        item.button?.imagePosition = .imageLeading
        popover.behavior = .transient
        popover.delegate = self

        monitor.alerter = Alerter(settings: settings, monitor: monitor)
        monitor.onTick = { [weak self] in self?.render() }
        monitor.start()
        EventLog.write("START Power Watch (live sensors: \(monitor.reader.hasSMC ? "yes" : "no"))")
        Sounds.muted = CommandLine.arguments.contains("--silent")
        if CommandLine.arguments.contains("--settings") { openSettings() }
        if CommandLine.arguments.contains("--drill") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self.monitor.runDrill() }
        }
    }

    private func render() {
        guard let button = item.button else { return }
        let s = monitor.latest
        let mode = settings.data.menuBarMode
        func w(_ v: Double) -> String { String(format: "%.0fW", abs(v) < 0.5 ? 0 : v) }

        var text: String
        var symbol: String
        let draining = s.drainingOnAC && -s.batteryW >= 0.5
        if !s.onAC {
            symbol = "battery.50percent"
            text = mode == .battery || mode == .input || mode == .percentOfAdapter ? "−" + w(-s.batteryW) : w(s.systemW)
        } else {
            symbol = draining ? "exclamationmark.triangle.fill" : (s.batteryW > 0.5 ? "bolt.fill" : "powerplug.fill")
            switch mode {
            case .input: text = w(s.inputW)
            case .system: text = w(s.systemW)
            case .battery: text = (s.batteryW < -0.5 ? "−" : s.batteryW > 0.5 ? "+" : "") + w(abs(s.batteryW))
            case .inputAndSystem: text = "\(w(s.inputW)) › \(w(s.systemW))"
            case .percentOfAdapter: text = "\(Int((s.adapterUse * 100).rounded()))%"
            }
            if draining && mode != .battery { text += " −" + w(-s.batteryW) }
        }

        let sounding = !monitor.soundingAlarms.isEmpty
        flash = sounding ? !flash : false
        let color: NSColor? = monitor.hasAlarm || draining ? .systemRed : (monitor.active.contains { $0.rule != .unplugged } ? .systemOrange : nil)
        let key = "\(symbol)|\(text)|\(color?.description ?? "")|\(flash)"
        guard key != lastTitle else { return }
        lastTitle = key

        let img = NSImage(systemSymbolName: symbol, accessibilityDescription: "Power")
        img?.isTemplate = color == nil
        if let color, let img {
            button.image = img.withSymbolConfiguration(NSImage.SymbolConfiguration(paletteColors: [color]))
        } else {
            button.image = img
        }
        var attrs: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)]
        if let color { attrs[.foregroundColor] = color }
        button.attributedTitle = NSAttributedString(string: " " + text, attributes: attrs)
        button.wantsLayer = true
        button.layer?.cornerRadius = 4
        button.layer?.backgroundColor = flash ? NSColor.systemRed.withAlphaComponent(0.35).cgColor : nil
        button.toolTip = monitor.headline
    }

    @objc private func toggle() {
        if popover.isShown { popover.performClose(nil); return }
        guard let button = item.button else { return }
        popover.contentViewController = NSHostingController(rootView: DashboardView(
            monitor: monitor,
            openSettings: { [weak self] in self?.popover.performClose(nil); self?.openSettings() },
            quit: { NSApp.terminate(nil) }))
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    func popoverDidClose(_ notification: Notification) {
        popover.contentViewController = nil   // stop redrawing the dashboard while hidden
    }

    func openSettings() {
        if settingsWindow == nil {
            let w = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
            w.title = "Power Watch Settings"
            w.isReleasedWhenClosed = false
            w.contentViewController = NSHostingController(rootView: SettingsView(settings: settings, monitor: monitor))
            w.center()
            settingsWindow = w
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }
}
