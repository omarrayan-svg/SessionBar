import AppKit

/// The menu bar icon and its menu: sessions grouped by what they need from you.
final class MenuBarController: NSObject, NSMenuDelegate {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private var items: [String: NSMenuItem] = [:]
    private var sessions: [Session] = []
    private var hiddenCount = 0

    var onSelect: ((Session) -> Void)?
    /// Builds the commands under the list; called each time the menu opens.
    var commands: ((_ visible: Int, _ hidden: Int) -> [NSMenuItem])?

    override init() {
        super.init()
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        statusItem.button?.imagePosition = .imageLeading
        updateIcon()
    }

    func update(_ new: [Session], hidden: Int) {
        guard new != sessions || hidden != hiddenCount else { return }
        sessions = new
        hiddenCount = hidden
        updateIcon()
        // If the menu is open, refresh rows in place so nothing moves under the pointer.
        for s in new { items[s.id].map { fill($0, with: s) } }
    }

    func open() { statusItem.button?.performClick(nil) }

    private func updateIcon() {
        let waiting = sessions.filter { $0.state == .needsInput }.count
        let summary = SessionState.allCases.compactMap { state -> String? in
            let n = sessions.filter { $0.state == state }.count
            return n > 0 ? "\(n) \(state.label.lowercased())" : nil
        }.joined(separator: ", ")
        let text = summary.isEmpty ? "No Claude Code sessions" : "Claude Code: \(summary)"

        var image = NSImage(systemSymbolName: waiting > 0 ? "exclamationmark.bubble.fill" : "asterisk", accessibilityDescription: text)
        if waiting > 0 { image = image?.withSymbolConfiguration(.init(paletteColors: [.white, .systemOrange])) }
        statusItem.button?.image = image
        let count = waiting > 0 ? waiting : sessions.count
        statusItem.button?.title = count > 0 ? " \(count)" : ""
        statusItem.button?.toolTip = text
    }

    // MARK: Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        items = [:]
        if sessions.isEmpty {
            menu.addItem(hiddenCount > 0
                ? note("List cleared", "Sessions return when something new happens")
                : note("No sessions running", "Start Claude Code and it will show up here"))
        }
        for state in SessionState.allCases {
            let group = sessions.filter { $0.state == state }
            if group.isEmpty { continue }
            menu.addItem(header(state.label))
            for s in group {
                let item = NSMenuItem(title: "", action: #selector(pick(_:)), keyEquivalent: "")
                item.target = self
                fill(item, with: s)
                items[s.id] = item
                menu.addItem(item)
            }
        }
        menu.addItem(.separator())
        commands?(sessions.count, hiddenCount).forEach(menu.addItem)
    }

    func menuDidClose(_ menu: NSMenu) { items = [:] }

    private func fill(_ item: NSMenuItem, with s: Session) {
        setText(item, shorten(s.title, 45), shorten(s.preview, 55))
        item.representedObject = s
        item.toolTip = "\(s.folder)\n\(s.preview)"
        item.image = NSImage(systemSymbolName: s.state.symbol, accessibilityDescription: s.state.label)?
            .withSymbolConfiguration(.init(paletteColors: s.state == .working ? [s.state.color] : [.white, s.state.color]))
    }

    private func setText(_ item: NSMenuItem, _ title: String, _ detail: String) {
        item.title = title
        if #available(macOS 14.4, *) {
            item.subtitle = detail
        } else {
            let text = NSMutableAttributedString(string: title, attributes: [.font: NSFont.menuFont(ofSize: 0)])
            text.append(NSAttributedString(string: "\n" + detail, attributes: [
                .font: NSFont.menuFont(ofSize: NSFont.smallSystemFontSize), .foregroundColor: NSColor.secondaryLabelColor]))
            item.attributedTitle = text
        }
    }

    private func header(_ title: String) -> NSMenuItem {
        if #available(macOS 14, *) { return .sectionHeader(title: title) }
        return NSMenuItem(title: title, action: nil, keyEquivalent: "")
    }

    private func note(_ title: String, _ detail: String) -> NSMenuItem {
        let item = NSMenuItem()
        setText(item, title, detail)
        return item
    }

    private func shorten(_ text: String, _ limit: Int) -> String {
        text.count <= limit ? text : text.prefix(limit - 1).trimmingCharacters(in: .whitespaces) + "…"
    }

    @objc private func pick(_ sender: NSMenuItem) {
        if let s = sender.representedObject as? Session { onSelect?(s) }
    }
}
