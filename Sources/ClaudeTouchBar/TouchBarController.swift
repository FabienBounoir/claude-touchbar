import AppKit
import DFRSupport

private extension NSTouchBarItem.Identifier {
    static let tray = Self("com.claude.touchbar.tray")
    static let close = Self("com.claude.touchbar.close")
    static let sessions = Self("com.claude.touchbar.sessions")
}

/// Shows the sessions system-wide in the Touch Bar, plus a button in the
/// Control Strip that opens and closes them.
final class TouchBarController: NSObject, NSTouchBarDelegate {
    // Measured on a 16" MacBook Pro. macOS silently drops an item that is too
    // wide, so these stay a little under what is available.
    private var width: CGFloat { config.fullWidth ? 950 : 610 }
    private static let spacing: CGFloat = 6

    private let bar = NSTouchBar()
    private let trayItem = NSCustomTouchBarItem(identifier: .tray)
    private let trayButton = NSButton(title: SessionPill.spark, target: nil, action: nil)
    private let content = NSView()          // everything below lives in here
    private let scroll = NSScrollView()
    private let strip = NSView()            // the pills
    private let mascot = Mascot()
    private let usageView = UsageView()
    private var actions: SessionActions?    // shown instead, after a long press

    private var config: Config
    private var sessions: [ClaudeSession] = []
    private var usage = Usage(json: [:])
    private var pills: [String: SessionPill] = [:]
    private var seen: [String: SessionState] = [:]    // alerts already tapped
    private var clock: Timer?
    private lazy var contentWidth = content.widthAnchor.constraint(equalToConstant: width)

    init(config: Config) {
        self.config = config
        super.init()

        scroll.documentView = strip
        scroll.drawsBackground = false
        scroll.hasHorizontalScroller = false
        scroll.horizontalScrollElasticity = .allowed
        scroll.verticalScrollElasticity = .none
        [scroll, mascot, usageView].forEach(content.addSubview)
        contentWidth.isActive = true
        content.heightAnchor.constraint(equalToConstant: SessionPill.height).isActive = true
        bar.delegate = self
        applyWidth()

        trayButton.target = self
        trayButton.action = #selector(toggle)
        trayItem.view = trayButton
        ClaudeAddTrayItem(trayItem)

        // The Control Strip forgets us while the Mac sleeps.
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(show), name: NSWorkspace.screensDidWakeNotification, object: nil)
    }

    // MARK: - Opening and closing

    @objc private func toggle() {
        bar.isVisible ? ClaudeDismissTouchBar(bar) : show()
    }

    /// Put everything on the hardware, again if need be. Called when the first
    /// session appears, after a wake, and from the menus; never on a mere
    /// update, so that a bar closed by the user stays closed.
    @objc func show() {
        ClaudeAddTrayItem(trayItem)
        ClaudeDismissTouchBar(bar)
        guard !sessions.isEmpty else { return }
        ClaudePresentTouchBar(bar, config.fullWidth, trayItem.identifier.rawValue)
    }

    // MARK: - Updates

    func apply(config: Config) {
        let resized = config.fullWidth != self.config.fullWidth
        self.config = config
        if resized { applyWidth(); show() }
    }

    private func applyWidth() {
        contentWidth.constant = width
        // Next to the Control Strip, the system provides the close box.
        bar.defaultItemIdentifiers = config.fullWidth ? [.close, .sessions] : [.sessions]
    }

    func update(sessions: [ClaudeSession], usage: Usage) {
        let wasEmpty = self.sessions.isEmpty
        let finished = sessions.contains { new in
            new.state == .done && self.sessions.contains { $0.id == new.id && $0.state.isWorking }
        }
        self.sessions = sessions
        self.usage = usage
        seen = seen.filter { id, state in sessions.contains { $0.id == id && $0.state == state } }
        updateTray()
        render(animated: !wasEmpty)
        if finished { mascot.celebrate() }
        // With nothing to show, give the Touch Bar back to the front app.
        if wasEmpty != sessions.isEmpty { show() }
    }

    private func updateTray() {
        let alerts = sessions.filter { $0.state.needsAttention }.count
        let working = sessions.contains { $0.state.isWorking }
        let count = alerts > 0 ? alerts : sessions.count
        trayButton.attributedTitle = NSAttributedString(
            string: count > 0 ? "\(SessionPill.spark) \(count)" : SessionPill.spark,
            attributes: [
                .font: NSFont.systemFont(ofSize: 15, weight: .semibold),
                .foregroundColor: working || alerts > 0 ? NSColor.white : SessionPill.claudeOrange,
            ])
        trayButton.bezelColor = alerts > 0 ? .systemRed : working ? SessionPill.claudeOrange : nil
    }

    // MARK: - Pills

    private func render(animated: Bool) {
        let now = Date()
        let room = width - (usage.isEmpty ? 0 : UsageView.width + Self.spacing)
            - (config.mascot ? Mascot.minWidth + Self.spacing : 0)
        // Two sessions in the same folder: show their names instead.
        let folders = Dictionary(grouping: sessions, by: \.folder)
        let titles = sessions.map { folders[$0.folder]!.count > 1 && !$0.title.isEmpty ? $0.title : $0.folder }
        let widths = Self.fit(zip(sessions, titles).map {
            SessionPill.idealWidth($0, title: $1, config: config, now: now)
        }, quiet: sessions.map { !$0.state.isWorking && !$0.state.needsAttention }, into: room, spacing: Self.spacing)

        for (id, pill) in pills where !sessions.contains(where: { $0.id == id }) {
            pills[id] = nil
            NSAnimationContext.runAnimationGroup({ _ in pill.animator().alphaValue = 0 },
                                                 completionHandler: { pill.removeFromSuperview() })
        }

        var frames: [(SessionPill, NSRect)] = []
        var x: CGFloat = 0
        for (i, session) in sessions.enumerated() {
            let frame = NSRect(x: x, y: 0, width: widths[i], height: SessionPill.height)
            x = frame.maxX + Self.spacing
            let pill = pills[session.id] ?? {
                let pill = SessionPill(session: session)
                pill.target = self
                pill.action = #selector(tapped)
                let press = NSPressGestureRecognizer(target: self, action: #selector(pressed))
                press.allowedTouchTypes = .direct
                press.minimumPressDuration = 0.45
                pill.addGestureRecognizer(press)
                pill.frame = frame.offsetBy(dx: animated ? 40 : 0, dy: 0)
                pill.alphaValue = animated ? 0 : 1
                strip.addSubview(pill)
                pills[session.id] = pill
                return pill
            }()
            let style = config.style(for: session.state)
            pill.update(session, title: titles[i], config: config,
                        blink: config.blinkEnabled && style.blink && seen[session.id] == nil, now: now)
            frames.append((pill, frame))
        }
        scroll.frame = NSRect(x: 0, y: 0, width: room, height: SessionPill.height)
        strip.setFrameSize(NSSize(width: max(room, x - Self.spacing), height: SessionPill.height))

        NSAnimationContext.runAnimationGroup { context in
            context.duration = animated ? 0.35 : 0
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1)
            for (pill, frame) in frames where pill.frame != frame || pill.alphaValue != 1 {
                pill.animator().frame = frame
                pill.animator().alphaValue = 1
            }
        }
        // The mascot gets whatever the pills leave, and at least its corner.
        let free = min(x, room + Self.spacing)
        mascot.isHidden = !config.mascot
        mascot.frame = NSRect(x: free, y: 0, width: room + Self.spacing + Mascot.minWidth - free, height: SessionPill.height)
        mascot.update(Mascot.mood(for: sessions))
        usageView.isHidden = usage.isEmpty
        usageView.setFrameOrigin(NSPoint(x: width - UsageView.width, y: 0))
        usageView.update(usage)

        if let actions, !sessions.contains(where: { $0.id == actions.session.id }) { closeActions() }
        updateClock()
    }

    /// Make everything fit: finished and idle sessions give up room first, then
    /// the widest pills, down to a readable minimum. Past that the bar scrolls.
    static func fit(_ ideal: [CGFloat], quiet: [Bool], into width: CGFloat, spacing: CGFloat) -> [CGFloat] {
        let available = width - spacing * CGFloat(max(0, ideal.count - 1))
        var widths = ideal
        for group in [quiet, quiet.map { _ in true }] {
            var cap = ideal.max() ?? 0
            while cap > 100, widths.reduce(0, +) > available {
                cap -= 1
                for i in widths.indices where group[i] { widths[i] = min(widths[i], cap) }
            }
        }
        return widths
    }

    /// One tick per second, only while an elapsed time is on screen.
    private func updateClock() {
        let needed = bar.isVisible && !config.compact && sessions.contains { $0.state == .thinking }
        if needed, clock == nil {
            clock = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                self?.pills.values.forEach { $0.tick(now: Date()) }
            }
        } else if !needed {
            clock?.invalidate()
            clock = nil
        }
    }

    @objc private func tapped(_ pill: SessionPill) {
        guard actions == nil else { return }            // end of a long press
        seen[pill.session.id] = pill.session.state      // stop pulsing, message received
        render(animated: true)
        WindowFocuser.focus(session: pill.session)
    }

    // MARK: - Long press

    @objc private func pressed(_ press: NSPressGestureRecognizer) {
        guard press.state == .began, let pill = press.view as? SessionPill else { return }
        openActions(for: pill.session)
    }

    private func openActions(for session: ClaudeSession) {
        closeActions()
        let view = SessionActions(session: session) { [weak self] in self?.closeActions() }
        view.frame = NSRect(x: 0, y: 0, width: width, height: SessionPill.height)
        content.addSubview(view)
        actions = view
        scroll.superview?.subviews.forEach { $0.animator().alphaValue = $0 === view ? 1 : 0 }
        // Nobody chose anything: back to the sessions.
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self, weak view] in
            if let view, self?.actions === view { self?.closeActions() }
        }
    }

    private func closeActions() {
        actions?.removeFromSuperview()
        actions = nil
        content.subviews.forEach { $0.animator().alphaValue = 1 }
    }

    // MARK: - NSTouchBarDelegate

    func touchBar(_ touchBar: NSTouchBar,
                  makeItemForIdentifier identifier: NSTouchBarItem.Identifier) -> NSTouchBarItem? {
        let item = NSCustomTouchBarItem(identifier: identifier)
        switch identifier {
        case .close:
            let button = NSButton(image: NSImage(systemSymbolName: "xmark", accessibilityDescription: "Fermer")!,
                                  target: self, action: #selector(toggle))
            button.isBordered = false
            button.widthAnchor.constraint(equalToConstant: 28).isActive = true
            item.view = button
        case .sessions:
            item.view = content
        default:
            return nil
        }
        return item
    }
}
