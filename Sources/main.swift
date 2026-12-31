import AppKit
import ServiceManagement

let args = CommandLine.arguments
let isDemo = args.contains("--demo")

// Commands for the running app, handy for scripts and screenshots.
let remoteFlags = ["--menu", "--show", "--hide", "--end", "--clear", "--restore"]
func notification(_ flag: String) -> Notification.Name { .init("sessionbar" + flag) }

if args.contains("--list") {
    for s in SessionReader().read() {
        print("[\(s.state.label)] \(s.title) — \(s.folder)\n    \(s.preview)\n    id \(s.id)")
    }
    exit(0)
}
if let flag = remoteFlags.first(where: args.contains) {
    DistributedNotificationCenter.default().postNotificationName(
        notification(flag), object: nil, userInfo: nil, deliverImmediately: true)
    exit(0)
}
if let i = args.firstIndex(of: "--open"), i + 1 < args.count {
    guard let s = SessionReader().read().first(where: { $0.id == args[i + 1] }) else { print("No such session"); exit(1) }
    exit(openSession(s) ? 0 : 1)
}
if args.contains("--login-on") || args.contains("--login-off") {
    do {
        if args.contains("--login-on") { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        exit(0)
    } catch { print(error.localizedDescription); exit(1) }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let reader = SessionReader()
    private let queue = DispatchQueue(label: "sessionbar.reader", qos: .utility)
    private let menuBar = MenuBarController()
    /// Nil on Macs without a Touch Bar, where the menu bar does everything.
    private let touchBar = TouchBarController.isSupported && !args.contains("--no-touch-bar") ? TouchBarController() : nil
    private var timer: Timer?
    private var ticks = 0
    private var all: [Session] = []
    private var sessions: [Session] = []
    /// Session id to its stamp when cleared. A different stamp means news, so the card returns.
    private var cleared = UserDefaults.standard.dictionary(forKey: "cleared") as? [String: String] ?? [:]

    func applicationDidFinishLaunching(_ note: Notification) {
        menuBar.onSelect = { openSession($0) }
        menuBar.commands = { [weak self] in self?.commands(visible: $0, hidden: $1) ?? [] }
        touchBar?.onSelect = { openSession($0) }
        touchBar?.onClear = { [weak self] in self?.clearList() }
        touchBar?.onRestore = { [weak self] in self?.restoreList() }
        for flag in remoteFlags {
            DistributedNotificationCenter.default().addObserver(
                self, selector: #selector(remote(_:)), name: notification(flag), object: nil, suspensionBehavior: .deliverImmediately)
        }
        refresh()
        let timer = Timer(timeInterval: 1.5, repeats: true) { [weak self] _ in self?.refresh() }
        timer.tolerance = 0.5
        RunLoop.main.add(timer, forMode: .common) // keeps going while the menu is open
        self.timer = timer
    }

    func applicationWillTerminate(_ note: Notification) { touchBar?.uninstall() }

    private func refresh() {
        ticks += 1
        if ticks % 7 == 0 { touchBar?.claimSlot() } // about every 10 seconds
        queue.async { [reader] in
            let new = isDemo ? demoSessions : reader.read()
            DispatchQueue.main.async { [weak self] in
                self?.all = new
                self?.applyCleared()
            }
        }
    }

    private func applyCleared() {
        let stamps = Dictionary(all.map { ($0.id, $0.stamp) }, uniquingKeysWith: { a, _ in a })
        let kept = cleared.filter { stamps[$0.key] == $0.value }
        if !isDemo, kept != UserDefaults.standard.dictionary(forKey: "cleared") as? [String: String] ?? [:] {
            UserDefaults.standard.set(kept, forKey: "cleared")
        }
        cleared = kept
        sessions = all.filter { kept[$0.id] == nil }
        let hidden = all.count - sessions.count
        menuBar.update(sessions, hidden: hidden)
        touchBar?.update(sessions, hidden: hidden)
    }

    private func commands(visible: Int, hidden: Int) -> [NSMenuItem] {
        var items: [NSMenuItem] = []
        func add(_ title: String, _ action: Selector, _ key: String = "") {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.target = self
            items.append(item)
        }
        if visible > 0 { add("Clear List", #selector(clearList)) }
        if hidden > 0 { add("Show Cleared (\(hidden))", #selector(restoreList)) }
        if touchBar != nil { add("Show on Touch Bar", #selector(showOnTouchBar)) }
        if !items.isEmpty { items.append(.separator()) }
        add("Open at Login", #selector(toggleLogin))
        items.last?.state = SMAppService.mainApp.status == .enabled ? .on : .off
        add("Quit SessionBar", #selector(quit), "q")
        return items
    }

    @objc private func remote(_ note: Notification) {
        switch note.name {
        case notification("--menu"): menuBar.open()
        case notification("--show"): touchBar?.show()
        case notification("--hide"): touchBar?.dismiss()
        case notification("--end"): touchBar?.scrollToEnd()
        case notification("--clear"): clearList()
        case notification("--restore"): restoreList()
        default: break
        }
    }

    @objc private func clearList() {
        for s in sessions { cleared[s.id] = s.stamp }
        applyCleared()
    }

    @objc private func restoreList() {
        cleared = [:]
        applyCleared()
    }

    @objc private func showOnTouchBar() { touchBar?.show() }
    @objc private func quit() { NSApp.terminate(nil) }
    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
            else { try SMAppService.mainApp.register() }
        } catch { NSAlert(error: error).runModal() }
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
