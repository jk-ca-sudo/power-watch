import AppKit
import SwiftUI
import Combine

final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    let settings = Settings()
    lazy var monitor = Monitor(settings: settings)
    private var item: NSStatusItem!
    private let popover = NSPopover()
    private var flash = false
    private var lastTitle = ""
    private var densityWatch: AnyCancellable?

    func applicationDidFinishLaunching(_ note: Notification) {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.target = self
        item.button?.action = #selector(toggle)
        item.button?.imagePosition = .imageLeading
        popover.behavior = .transient
        popover.delegate = self

        monitor.alerter = Alerter(settings: settings, monitor: monitor)
        monitor.onTick = { [weak self] in self?.render() }
        // Resize the open panel once when the text size changes (not on every layout pass).
        densityWatch = settings.$data.map(\.density).removeDuplicates().dropFirst().sink { [weak self] _ in
            DispatchQueue.main.async {
                guard let self, self.popover.isShown else { return }
                self.popover.contentSize = self.panelSize
                self.lastTitle = ""; self.render()
            }
        }
        monitor.start()
        EventLog.write("START Power Watch (live sensors: \(monitor.reader.hasSMC ? "yes" : "no"))")
        Sounds.muted = CommandLine.arguments.contains("--silent")
        if CommandLine.arguments.contains("--open") { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.toggle() } }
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
        let draining = monitor.isDraining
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
            if (draining || monitor.usingBuffer) && mode != .battery { text += " −" + w(-s.batteryW) }
        }

        let sounding = !monitor.soundingAlarms.isEmpty
        flash = sounding ? !flash : false
        let color: NSColor? = monitor.hasAlarm || draining ? .systemRed : (monitor.active.contains { $0.rule != .unplugged } ? .systemOrange : nil)
        let key = "\(symbol)|\(text)|\(color?.description ?? "")|\(flash)|\(settings.data.density)"
        guard key != lastTitle else { return }
        lastTitle = key

        let img = NSImage(systemSymbolName: symbol, accessibilityDescription: "Power")
        img?.isTemplate = color == nil
        if let color, let img {
            button.image = img.withSymbolConfiguration(NSImage.SymbolConfiguration(paletteColors: [color]))
        } else {
            button.image = img
        }
        var attrs: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: settings.data.density.menuBarPoints, weight: .medium)]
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
        // A plain view controller with a fixed-size hosting view. Letting SwiftUI and the popover
        // negotiate the size made them re-lay each other out on every frame.
        let view = NSHostingView(rootView: RootView(monitor: monitor, settings: settings, quit: { NSApp.terminate(nil) }))
        view.sizingOptions = []
        view.translatesAutoresizingMaskIntoConstraints = true
        view.frame = NSRect(origin: .zero, size: panelSize)
        let controller = NSViewController()
        controller.view = view
        popover.contentViewController = controller
        popover.contentSize = panelSize
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        view.window?.makeKey()
    }

    private var panelSize: NSSize {
        let ui = UI(scale: settings.data.density.scale)
        return NSSize(width: ui.width, height: ui.height)
    }

    func popoverDidClose(_ notification: Notification) {
        popover.contentViewController = nil   // stop redrawing the panel while hidden
    }
}
