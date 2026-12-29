import AppKit
import AVFoundation
import SwiftUI
import UserNotifications

enum Sounds {
    static let system = ["Basso", "Blow", "Bottle", "Frog", "Funk", "Glass", "Hero", "Morse", "Ping", "Pop", "Purr", "Sosumi", "Submarine", "Tink"]
    static let alarmChoices = ["Siren"] + system + ["None"]
    static let notifyChoices = system + ["Siren", "None"]

    private static var player: AVAudioPlayer?
    private static let sirenData: Data = makeSiren()

    /// Set by `--silent` so a test run makes no noise.
    static var muted = false

    static func play(_ name: String) {
        if muted { return }
        switch name {
        case "None": return
        case "Siren":
            player = try? AVAudioPlayer(data: sirenData)
            player?.volume = 1
            player?.play()
        default:
            NSSound(named: NSSound.Name(name))?.play()
        }
    }

    /// A two-tone warning, generated in memory so the app ships no audio files.
    private static func makeSiren() -> Data {
        let rate = 44_100.0, seconds = 1.2
        let n = Int(rate * seconds)
        var pcm = Data(capacity: n * 2)
        for i in 0..<n {
            let t = Double(i) / rate
            let f = Int(t / 0.3) % 2 == 0 ? 960.0 : 770.0
            let inSeg = t.truncatingRemainder(dividingBy: 0.3)
            let env = min(1, inSeg / 0.01, (0.3 - inSeg) / 0.01)
            let v = (sin(2 * .pi * f * t) + 0.35 * sin(2 * .pi * 3 * f * t)) / 1.35 * 0.9 * env
            let s = Int16(max(-1, min(1, v)) * 32767)
            withUnsafeBytes(of: s.littleEndian) { pcm.append(contentsOf: $0) }
        }
        var wav = Data()
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { wav.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { wav.append(contentsOf: $0) } }
        wav.append("RIFF".data(using: .ascii)!); u32(UInt32(36 + pcm.count)); wav.append("WAVEfmt ".data(using: .ascii)!)
        u32(16); u16(1); u16(1); u32(UInt32(rate)); u32(UInt32(rate) * 2); u16(2); u16(16)
        wav.append("data".data(using: .ascii)!); u32(UInt32(pcm.count)); wav.append(pcm)
        return wav
    }
}

enum EventLog {
    static let url: URL = {
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/PowerWatch")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("events.log")
    }()
    private static let fmt: DateFormatter = { let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH:mm:ss"; return f }()

    static func write(_ line: String) {
        let text = "\(fmt.string(from: Date()))  \(line)\n"
        guard let data = text.data(using: .utf8) else { return }
        if let h = try? FileHandle(forWritingTo: url) {
            defer { try? h.close() }
            _ = try? h.seekToEnd()
            try? h.write(contentsOf: data)
        } else {
            try? data.write(to: url)
        }
    }
}

/// Carries out what the alert engine decides: notifications, sounds, speech and the on-screen banner.
final class Alerter: NSObject, UNUserNotificationCenterDelegate {
    private let settings: Settings
    private weak var monitor: Monitor?
    private var alarmTimer: Timer?
    private var overlay: NSPanel?
    private var lastNotified: [RuleID: Date] = [:]
    private let speech = AVSpeechSynthesizer()
    private let canNotify = Bundle.main.bundleIdentifier != nil

    /// AI Watch carries every Power Watch alert. When it is running, Power Watch keeps watching
    /// and logging but stays quiet, so one event never sounds twice.
    private var quietChecked = Date.distantPast
    private var quietCached = false
    var deferringToAIWatch: Bool {
        if Date().timeIntervalSince(quietChecked) > 5 {
            quietChecked = Date()
            quietCached = !NSRunningApplication.runningApplications(withBundleIdentifier: "local.aiwatch").isEmpty
        }
        return quietCached
    }

    init(settings: Settings, monitor: Monitor) {
        self.settings = settings
        self.monitor = monitor
        super.init()
        if canNotify {
            let c = UNUserNotificationCenter.current()
            c.delegate = self
            c.requestAuthorization(options: [.alert, .sound]) { _, _ in }
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list])
    }

    func handle(_ events: [AlertEvent]) {
        let cfg = settings.data
        for e in events {
            switch e {
            case .fired(let a):
                EventLog.write("ALERT [\(a.level.rawValue)] \(RuleInfo.info(a.rule).title): \(a.message)")
                lastNotified[a.rule] = Date()
                guard !(monitor?.isSnoozed ?? false), !deferringToAIWatch else { continue }
                notify(title: RuleInfo.info(a.rule).title, body: a.message, id: a.rule.rawValue)
                if a.level == .notify {
                    Sounds.play(cfg.notifySound)
                } else {
                    if cfg.forceVolume { raiseVolume(to: cfg.forceVolumeLevel) }
                    if cfg.speakAlarms { speak("Warning. \(RuleInfo.info(a.rule).title).") }
                }
            case .resolved(let id):
                EventLog.write("CLEAR \(RuleInfo.info(id).title)")
                lastNotified[id] = nil
                if canNotify { UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [id.rawValue]) }
            }
        }
        refresh()
    }

    /// Called every tick: keeps the alarm, banner and reminders in step with what is active.
    func refresh() {
        guard let monitor else { return }
        let cfg = settings.data
        let sounding = deferringToAIWatch ? [] : monitor.soundingAlarms
        if sounding.isEmpty {
            stopAlarm()
        } else {
            if alarmTimer == nil || alarmTimer?.timeInterval != cfg.alarmRepeatSeconds {
                alarmTimer?.invalidate()
                Sounds.play(cfg.alarmSound)
                let t = Timer(timeInterval: max(1.5, cfg.alarmRepeatSeconds), repeats: true) { [weak self] _ in
                    Sounds.play(self?.settings.data.alarmSound ?? "Siren")
                }
                RunLoop.main.add(t, forMode: .common)
                alarmTimer = t
            }
        }
        if cfg.showOverlay && !sounding.isEmpty { showOverlay() } else { hideOverlay() }

        // Remind about long-running notify-level alerts.
        if cfg.renotifyMinutes > 0, !monitor.isSnoozed, !deferringToAIWatch {
            for a in monitor.active where a.level == .notify && a.rule != .unplugged && !monitor.silenced.contains(a.rule) {
                if let last = lastNotified[a.rule], Date().timeIntervalSince(last) >= cfg.renotifyMinutes * 60 {
                    lastNotified[a.rule] = Date()
                    notify(title: RuleInfo.info(a.rule).title, body: a.message, id: a.rule.rawValue)
                    Sounds.play(cfg.notifySound)
                }
            }
        }
    }

    private func stopAlarm() {
        alarmTimer?.invalidate()
        alarmTimer = nil
    }

    private func notify(title: String, body: String, id: String) {
        guard canNotify, settings.data.sendNotifications else { return }
        let c = UNMutableNotificationContent()
        c.title = title
        c.body = body
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: c, trigger: nil))
    }

    private func speak(_ text: String) {
        if Sounds.muted { return }
        let u = AVSpeechUtterance(string: text)
        u.volume = 1
        speech.speak(u)
    }

    private func raiseVolume(to level: Double) {
        let l = Int(max(10, min(100, level)))
        let src = """
        set v to get volume settings
        if (output muted of v) or ((output volume of v) < \(l)) then set volume output volume \(l) without output muted
        """
        var err: NSDictionary?
        NSAppleScript(source: src)?.executeAndReturnError(&err)
    }

    func testAlarm() {
        if settings.data.forceVolume { raiseVolume(to: settings.data.forceVolumeLevel) }
        Sounds.play(settings.data.alarmSound)
    }

    // MARK: On-screen banner

    private func showOverlay() {
        guard overlay == nil, let monitor else { return }
        let size = NSSize(width: 600, height: 118)
        let p = NSPanel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        p.hidesOnDeactivate = false
        p.contentView = NSHostingView(rootView: OverlayView(monitor: monitor))
        let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
        if let f = screen?.visibleFrame {
            p.setFrameOrigin(NSPoint(x: f.midX - size.width / 2, y: f.maxY - size.height - 12))
        }
        p.orderFrontRegardless()
        overlay = p
    }

    private func hideOverlay() {
        overlay?.orderOut(nil)
        overlay = nil
    }
}

struct OverlayView: View {
    @ObservedObject var monitor: Monitor
    @State private var pulse = false

    var body: some View {
        let alarms = monitor.soundingAlarms
        HStack(spacing: 14) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 40))
                .opacity(pulse ? 1 : 0.45)
            VStack(alignment: .leading, spacing: 3) {
                Text(alarms.first.map { RuleInfo.info($0.rule).title.uppercased() } ?? "POWER ALARM")
                    .font(.system(size: 17, weight: .heavy))
                Text(alarms.first?.message ?? "")
                    .font(.system(size: 13, weight: .medium))
                    .fixedSize(horizontal: false, vertical: true)
                if alarms.count > 1 {
                    Text("+ \(alarms.count - 1) more").font(.system(size: 11))
                }
            }
            Spacer(minLength: 4)
            VStack(spacing: 6) {
                Button("Silence") { monitor.silenceAll() }
                Button("Snooze 15 min") { monitor.snooze(minutes: 15) }
            }
            .buttonStyle(.bordered)
            .tint(.white)
        }
        .foregroundStyle(.white)
        .padding(16)
        .frame(width: 600, height: 118)
        .background(RoundedRectangle(cornerRadius: 16).fill(Color(red: 0.78, green: 0.06, blue: 0.08)))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(.white.opacity(0.5), lineWidth: 1))
        .onAppear { withAnimation(.easeInOut(duration: 0.5).repeatForever()) { pulse = true } }
    }
}
