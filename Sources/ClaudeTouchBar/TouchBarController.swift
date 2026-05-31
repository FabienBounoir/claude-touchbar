import AppKit
import DFRSupport

extension NSTouchBarItem.Identifier {
    static let claudeLabel = NSTouchBarItem.Identifier("com.claude.touchbar.label")
    static let claudeSessions = NSTouchBarItem.Identifier("com.claude.touchbar.sessions")
}

private let scrubberItemID = NSUserInterfaceItemIdentifier("com.claude.scrubber.item")

/// Builds and presents the system-wide Touch Bar of Claude sessions, using an
/// NSScrubber so any number of sessions can scroll horizontally.
final class TouchBarController: NSObject, NSTouchBarDelegate,
                                NSScrubberDataSource, NSScrubberDelegate, NSScrubberFlowLayoutDelegate {
    private var touchBar: NSTouchBar?
    private var scrubber: NSScrubber?
    private var sessions: [ClaudeSession] = []
    private var presented = false
    private var lastIdentifiers: [NSTouchBarItem.Identifier] = []
    private var lastSignature = ""

    private var config: Config
    private var blinkTimer: Timer?
    private var blinkOn = true

    private static let font = NSFont.systemFont(ofSize: 14)

    init(config: Config) {
        self.config = config
        super.init()
    }

    func update(sessions: [ClaudeSession]) {
        self.sessions = sessions
        ensureTouchBar()

        let identifiers = desiredIdentifiers()
        let signature = currentSignature()

        if identifiers != lastIdentifiers || !presented {
            touchBar?.defaultItemIdentifiers = identifiers
            lastIdentifiers = identifiers
            present()
            lastSignature = signature
            scrubber?.reloadData()
        } else if signature != lastSignature {
            lastSignature = signature
            scrubber?.reloadData()
        }
        updateBlinkTimer()
    }

    /// Live config reload — restyle everything.
    func apply(config: Config) {
        self.config = config
        blinkTimer?.invalidate()
        blinkTimer = nil
        lastSignature = ""          // force a reload on the next update()
    }

    // MARK: - Blink

    private func shouldBlink(_ state: SessionState) -> Bool {
        config.blinkEnabled && config.style(for: state).blink
    }

    private func updateBlinkTimer() {
        let anyBlink = sessions.contains { shouldBlink($0.state) }
        if anyBlink {
            if blinkTimer == nil {
                blinkOn = true
                blinkTimer = Timer.scheduledTimer(withTimeInterval: config.blinkInterval, repeats: true) {
                    [weak self] _ in self?.tickBlink()
                }
            }
        } else {
            blinkTimer?.invalidate()
            blinkTimer = nil
            blinkOn = true
        }
    }

    private func tickBlink() {
        blinkOn.toggle()
        guard let scrubber = scrubber else { return }
        for (index, session) in sessions.enumerated() where shouldBlink(session.state) {
            if let view = scrubber.itemViewForItem(at: index) as? SessionScrubberItemView {
                style(view, with: session)
            }
        }
    }

    // MARK: - Touch Bar plumbing

    private func ensureTouchBar() {
        guard touchBar == nil else { return }
        let bar = NSTouchBar()
        bar.delegate = self
        bar.customizationIdentifier = NSTouchBar.CustomizationIdentifier("com.claude.touchbar")
        touchBar = bar
    }

    private func desiredIdentifiers() -> [NSTouchBarItem.Identifier] {
        sessions.isEmpty ? [.claudeLabel] : [.claudeSessions]
    }

    private func currentSignature() -> String {
        let body = sessions.map { "\($0.id):\($0.state.rawValue):\($0.label)" }.joined(separator: "|")
        return "\(config.compact)|\(config.sort.rawValue)|\(body)"
    }

    private func present() {
        guard let touchBar = touchBar else { return }
        ClaudePresentTouchBar(touchBar, NSTouchBarItem.Identifier.claudeLabel.rawValue)
        presented = true
    }

    // MARK: - Item content

    private func text(for session: ClaudeSession) -> String {
        let s = config.style(for: session.state)
        if config.compact { return s.symbol.isEmpty ? s.icon : "" }
        return s.symbol.isEmpty ? "\(s.icon) \(session.label)" : session.label
    }

    private func style(_ view: SessionScrubberItemView, with session: ClaudeSession) {
        let s = config.style(for: session.state)
        let dimmed = shouldBlink(session.state) && !blinkOn
        let bgAlpha = dimmed ? config.blinkDimAlpha : config.baseAlpha
        let symbol = s.symbol.isEmpty ? nil
            : NSImage(systemSymbolName: s.symbol, accessibilityDescription: nil)
        view.configure(text: text(for: session),
                       symbol: symbol,
                       background: s.color.withAlphaComponent(bgAlpha),
                       tint: dimmed ? s.color.withAlphaComponent(0.4) : s.color)
    }

    // MARK: - NSTouchBarDelegate

    func touchBar(_ touchBar: NSTouchBar,
                  makeItemForIdentifier identifier: NSTouchBarItem.Identifier) -> NSTouchBarItem? {
        if identifier == .claudeLabel {
            let item = NSCustomTouchBarItem(identifier: identifier)
            let label = NSTextField(labelWithString: "No Claude sessions")
            label.textColor = .systemGray
            item.view = label
            return item
        }

        if identifier == .claudeSessions {
            let item = NSCustomTouchBarItem(identifier: identifier)
            let scrubber = NSScrubber()
            scrubber.dataSource = self
            scrubber.delegate = self
            scrubber.mode = .free
            scrubber.showsArrowButtons = false
            scrubber.selectionBackgroundStyle = nil
            scrubber.selectionOverlayStyle = nil
            scrubber.backgroundColor = .clear
            let layout = NSScrubberFlowLayout()
            layout.itemSpacing = 8
            scrubber.scrubberLayout = layout
            scrubber.register(SessionScrubberItemView.self, forItemIdentifier: scrubberItemID)
            scrubber.widthAnchor.constraint(lessThanOrEqualToConstant: 620).isActive = true
            self.scrubber = scrubber
            item.view = scrubber
            return item
        }
        return nil
    }

    // MARK: - NSScrubberDataSource / Delegate

    func numberOfItems(for scrubber: NSScrubber) -> Int { sessions.count }

    func scrubber(_ scrubber: NSScrubber, viewForItemAt index: Int) -> NSScrubberItemView {
        let view = scrubber.makeItem(withIdentifier: scrubberItemID, owner: nil) as? SessionScrubberItemView
            ?? SessionScrubberItemView()
        if index < sessions.count { style(view, with: sessions[index]) }
        return view
    }

    func scrubber(_ scrubber: NSScrubber, didSelectItemAt index: Int) {
        guard index < sessions.count else { return }
        WindowFocuser.focus(session: sessions[index])
    }

    func scrubber(_ scrubber: NSScrubber, layout: NSScrubberFlowLayout, sizeForItemAt index: Int) -> NSSize {
        guard index < sessions.count else { return NSSize(width: 40, height: 30) }
        let session = sessions[index]
        let hasImage = !config.style(for: session.state).symbol.isEmpty
        let txt = text(for: session)

        var width: CGFloat = 18   // horizontal padding
        if hasImage { width += 18 + (txt.isEmpty ? 0 : 6) }
        if !txt.isEmpty {
            let size = (txt as NSString).size(withAttributes: [.font: Self.font])
            width += ceil(size.width)
        }
        if config.compact && !hasImage { width = max(width, 42) }
        return NSSize(width: min(max(width, 38), 260), height: 30)
    }
}

/// A pill-shaped scrubber item: coloured rounded background + optional SF Symbol
/// + label.
final class SessionScrubberItemView: NSScrubberItemView {
    private let label = NSTextField(labelWithString: "")
    private let imageView = NSImageView()
    private let stack = NSStackView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.masksToBounds = true

        label.font = NSFont.systemFont(ofSize: 14)
        label.lineBreakMode = .byTruncatingTail
        label.alignment = .center
        imageView.imageScaling = .scaleProportionallyDown

        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 4
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(imageView)
        stack.addArrangedSubview(label)
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 8),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(text: String, symbol: NSImage?, background: NSColor, tint: NSColor) {
        layer?.backgroundColor = background.cgColor
        if let symbol = symbol {
            symbol.isTemplate = true
            imageView.image = symbol
            imageView.contentTintColor = tint
            imageView.isHidden = false
        } else {
            imageView.image = nil
            imageView.isHidden = true
        }
        label.stringValue = text
        label.isHidden = text.isEmpty
    }
}
