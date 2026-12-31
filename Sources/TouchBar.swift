import AppKit
import Darwin

/// One session on the Touch Bar: status dot, title, one-line preview.
final class SessionCard: NSButton {
    var session: Session { didSet { invalidateIntrinsicContentSize(); needsDisplay = true } }
    private let titleFont = NSFont.systemFont(ofSize: 12, weight: .semibold)
    private let previewFont = NSFont.systemFont(ofSize: 10)

    init(session: Session, target: AnyObject, action: Selector) {
        self.session = session
        super.init(frame: .zero)
        self.target = target
        self.action = action
        title = ""
        isBordered = false
    }
    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize {
        let t = (session.title as NSString).size(withAttributes: [.font: titleFont]).width
        let p = (session.preview as NSString).size(withAttributes: [.font: previewFont]).width
        return NSSize(width: ceil(min(max(t, p, 110), 230)) + 32, height: 30)
    }

    override func accessibilityLabel() -> String? { "\(session.title), \(session.state.label)" }

    override func draw(_ dirtyRect: NSRect) {
        let waiting = session.state == .needsInput
        let fill = waiting ? NSColor.systemOrange.withAlphaComponent(0.32) : NSColor(white: 0.21, alpha: 1)
        (isHighlighted ? NSColor(white: 0.45, alpha: 1) : fill).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill()

        session.state.color.setFill()
        NSBezierPath(ovalIn: NSRect(x: 9, y: bounds.midY - 4, width: 8, height: 8)).fill()

        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        let width = bounds.width - 32
        let top: CGFloat = isFlipped ? 1 : 14, bottom: CGFloat = isFlipped ? 16 : 1
        (session.title as NSString).draw(
            in: NSRect(x: 24, y: top, width: width, height: 15),
            withAttributes: [.font: titleFont, .foregroundColor: NSColor.white, .paragraphStyle: style])
        (session.preview as NSString).draw(
            in: NSRect(x: 24, y: bottom, width: width, height: 13),
            withAttributes: [.font: previewFont, .foregroundColor: NSColor(white: 0.75, alpha: 1), .paragraphStyle: style])
    }
}

/// Puts a button in the Control Strip and a scrollable list over the Touch Bar.
/// macOS has no public API for this, so it uses the private DFRFoundation calls.
final class TouchBarController: NSObject, NSTouchBarDelegate {
    private static let trayID = "io.github.omarrayan-svg.sessionbar.tray"
    private static let listID = NSTouchBarItem.Identifier("io.github.omarrayan-svg.sessionbar.list")

    /// Every MacBook Pro that shipped with a Touch Bar.
    static var isSupported: Bool {
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        guard size > 0 else { return false }
        var model = [CChar](repeating: 0, count: size)
        sysctlbyname("hw.model", &model, &size, nil, 0)
        return ["MacBookPro13,2", "MacBookPro13,3", "MacBookPro14,2", "MacBookPro14,3",
                "MacBookPro15,1", "MacBookPro15,2", "MacBookPro15,3", "MacBookPro15,4",
                "MacBookPro16,1", "MacBookPro16,2", "MacBookPro16,3", "MacBookPro16,4",
                "MacBookPro17,1", "Mac14,7"].contains(String(cString: model))
    }

    private let dfr = dlopen("/System/Library/PrivateFrameworks/DFRFoundation.framework/DFRFoundation", RTLD_NOW)
    private let tray = NSCustomTouchBarItem(identifier: NSTouchBarItem.Identifier(TouchBarController.trayID))
    private let trayButton = NSButton(title: "✳︎", target: nil, action: nil)
    private let stack = NSStackView()
    private let scroll = NSScrollView()
    /// Close button and list share one item: the Touch Bar drops items that don't fit side by side.
    private let content = NSView()
    private let empty = NSTextField(labelWithString: "No Claude Code sessions running")
    private var bar: NSTouchBar?
    private var sessions: [Session] = []
    private var cards: [String: SessionCard] = [:]
    private var order: [String] = []

    private let clearButton = NSButton(title: "Clear", target: nil, action: nil)
    private var hiddenCount = 0

    var onSelect: ((Session) -> Void)?
    var onClear: (() -> Void)?
    var onRestore: (() -> Void)?
    private(set) var isInstalled = false

    override init() {
        super.init()
        trayButton.target = self
        trayButton.action = #selector(show)
        tray.view = trayButton

        stack.orientation = .horizontal
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = stack
        scroll.drawsBackground = false
        scroll.hasHorizontalScroller = false
        scroll.horizontalScrollElasticity = .allowed
        scroll.verticalScrollElasticity = .none
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            stack.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            stack.heightAnchor.constraint(equalToConstant: 30),
        ])
        let close = NSButton(image: NSImage(systemSymbolName: "xmark", accessibilityDescription: "Close")!,
                             target: self, action: #selector(dismiss))
        clearButton.target = self
        clearButton.action = #selector(clearOrRestore)
        clearButton.setContentHuggingPriority(.required, for: .horizontal)
        clearButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        for view in [close, scroll, clearButton] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }
        NSLayoutConstraint.activate([
            close.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            close.centerYAnchor.constraint(equalTo: content.centerYAnchor),
            close.widthAnchor.constraint(equalToConstant: 44),
            scroll.leadingAnchor.constraint(equalTo: close.trailingAnchor, constant: 8),
            scroll.trailingAnchor.constraint(equalTo: clearButton.leadingAnchor, constant: -8),
            clearButton.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            clearButton.centerYAnchor.constraint(equalTo: content.centerYAnchor),
            scroll.topAnchor.constraint(equalTo: content.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            content.heightAnchor.constraint(equalToConstant: 30),
        ])
        // The full Touch Bar. Any wider and the right end is cut off, along with the last cards.
        content.widthAnchor.constraint(equalToConstant: 1004).isActive = true
        empty.textColor = .secondaryLabelColor
        installTray()
    }

    func update(_ new: [Session], hidden: Int) {
        guard new != sessions || hidden != hiddenCount else { return }
        sessions = new
        hiddenCount = hidden
        // With nothing left to clear, the same button undoes the clear.
        clearButton.title = new.isEmpty && hidden > 0 ? "Show all" : "Clear"
        clearButton.isHidden = new.isEmpty && hidden == 0
        empty.stringValue = hidden > 0 ? "List cleared. Sessions return when something new happens."
                                       : "No Claude Code sessions running"
        let waiting = new.filter { $0.state == .needsInput }.count
        trayButton.title = waiting > 0 ? "✳︎ \(waiting)!" : "✳︎ \(new.count)"
        trayButton.bezelColor = waiting > 0 ? .systemOrange : nil
        layoutCards()
    }

    /// While the list is open, cards keep their places so one can't move under a finger.
    private func layoutCards() {
        let ids = sessions.map(\.id)
        let next = bar == nil ? ids : order.filter(ids.contains) + ids.filter { !order.contains($0) }
        for s in sessions {
            if let card = cards[s.id] { card.session = s }
            else {
                let card = SessionCard(session: s, target: self, action: #selector(tapped(_:)))
                card.heightAnchor.constraint(equalToConstant: 30).isActive = true
                cards[s.id] = card
            }
        }
        cards = cards.filter { ids.contains($0.key) }
        if next != order || stack.arrangedSubviews.isEmpty {
            order = next
            stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
            let views: [NSView] = next.isEmpty ? [empty] : next.compactMap { cards[$0] }
            views.forEach(stack.addArrangedSubview)
        }
    }

    @objc func show() {
        dismiss()
        layoutCards()
        scroll.contentView.scroll(to: .zero)
        let new = NSTouchBar()
        new.delegate = self
        new.defaultItemIdentifiers = [Self.listID]
        bar = new
        // Placement 1 covers the whole bar, so more cards fit. It has no system close box, hence our own.
        let sel = NSSelectorFromString("presentSystemModalTouchBar:placement:systemTrayItemIdentifier:")
        guard let method = class_getClassMethod(NSTouchBar.self, sel) else { bar = nil; return }
        typealias Present = @convention(c) (AnyClass, Selector, NSTouchBar, Int64, NSString) -> Void
        unsafeBitCast(method_getImplementation(method), to: Present.self)(NSTouchBar.self, sel, new, 1, Self.trayID as NSString)
    }

    func scrollToEnd() {
        scroll.contentView.scroll(to: NSPoint(x: max(0, stack.frame.width - scroll.contentView.bounds.width), y: 0))
    }

    @objc func dismiss() {
        guard let old = bar else { return }
        bar = nil
        let sel = NSSelectorFromString("dismissSystemModalTouchBar:")
        if NSTouchBar.responds(to: sel) { _ = (NSTouchBar.self as AnyObject).perform(sel, with: old) }
        claimSlot()
    }

    /// The Control Strip has a single slot for third-party apps, and it goes to whoever asked last.
    func claimSlot() {
        if bar == nil { _ = setPresence(true) }
    }

    func touchBar(_ touchBar: NSTouchBar, makeItemForIdentifier identifier: NSTouchBarItem.Identifier) -> NSTouchBarItem? {
        guard identifier == Self.listID else { return nil }
        let item = NSCustomTouchBarItem(identifier: identifier)
        item.view = content
        return item
    }

    @objc private func clearOrRestore() { sessions.isEmpty ? onRestore?() : onClear?() }

    @objc private func tapped(_ sender: SessionCard) {
        dismiss()
        onSelect?(sender.session)
    }

    // MARK: Private API

    private func installTray() {
        let sel = NSSelectorFromString("addSystemTrayItem:")
        guard NSTouchBarItem.responds(to: sel) else { return }
        _ = (NSTouchBarItem.self as AnyObject).perform(sel, with: tray)
        isInstalled = setPresence(true)
    }

    func uninstall() {
        dismiss()
        _ = setPresence(false)
        let sel = NSSelectorFromString("removeSystemTrayItem:")
        if NSTouchBarItem.responds(to: sel) { _ = (NSTouchBarItem.self as AnyObject).perform(sel, with: tray) }
    }

    private func setPresence(_ on: Bool) -> Bool {
        guard let dfr, let f = dlsym(dfr, "DFRElementSetControlStripPresenceForIdentifier") else { return false }
        unsafeBitCast(f, to: (@convention(c) (CFString, Bool) -> Void).self)(Self.trayID as CFString, on)
        return true
    }
}
