import AppKit

/// One session in the Touch Bar: animated icon, project name, live activity
/// line, and a hairline showing how full the context window is.
///
/// All motion is Core Animation, so it runs in the window server: the app
/// itself does nothing between two state changes.
final class SessionPill: NSButton {
    static let height: CGFloat = 30
    /// Setting this as a state's icon gives Claude Code's own spinner.
    static let spark = "✻"
    static let claudeOrange = NSColor(hex: "#D97757")!

    private static let titleFont = NSFont.systemFont(ofSize: 12, weight: .semibold)
    private static let activityFont = NSFont.systemFont(ofSize: 10, weight: .medium)
    private static let textX: CGFloat = 30

    private let fill = CALayer()
    private let icon = CALayer()
    private let titleLayer = CATextLayer()
    private let activityLayer = CATextLayer()
    private let gauge = CALayer()

    private(set) var session: ClaudeSession
    private var look = ""           // what the running animations were built for
    private var compact = false

    init(session: ClaudeSession) {
        self.session = session
        super.init(frame: NSRect(x: 0, y: 0, width: 42, height: Self.height))
        title = ""
        isBordered = false
        wantsLayer = true
        layer!.cornerRadius = 7
        layer!.cornerCurve = .continuous
        layer!.masksToBounds = true
        layer!.backgroundColor = NSColor(white: 0.16, alpha: 1).cgColor

        for (text, font) in [(titleLayer, Self.titleFont), (activityLayer, Self.activityFont)] {
            text.font = font
            text.fontSize = font.pointSize
            text.truncationMode = .end
            text.contentsScale = 2
            // Keeps white text readable when the fill pulses to full colour.
            text.shadowColor = .black
            text.shadowOpacity = 0.55
            text.shadowRadius = 1.5
            text.shadowOffset = .zero
        }
        icon.contentsScale = 2
        icon.contentsGravity = .center
        [fill, icon, titleLayer, activityLayer, gauge].forEach(layer!.addSublayer)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    // Everything is drawn by the layers above.
    override func draw(_ dirtyRect: NSRect) {}

    override var isHighlighted: Bool {
        didSet { layer?.opacity = isHighlighted ? 0.55 : 1 }
    }

    /// Animations are dropped when the bar leaves the screen.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        look = ""
    }

    // MARK: - Content

    /// Width this pill would like; the bar may give it less.
    static func idealWidth(_ session: ClaudeSession, title: String, config: Config, now: Date) -> CGFloat {
        if config.compact { return 42 }
        // Activity changes several times a second while Claude works: a fixed
        // width there keeps the whole bar from jittering.
        if session.state.isWorking { return 260 }
        func width(_ text: String, _ font: NSFont) -> CGFloat {
            (text as NSString).size(withAttributes: [.font: font]).width
        }
        return ceil(textX + 9 + max(width(title, titleFont),
                                     width(session.activity(now: now), activityFont)))
    }

    func update(_ session: ClaudeSession, title: String, config: Config, blink: Bool, now: Date) {
        let previous = self.session.state
        self.session = session
        let style = config.style(for: session.state)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if compact != config.compact { compact = config.compact; needsLayout = true }
        titleLayer.string = title
        titleLayer.foregroundColor = NSColor.white.cgColor
        activityLayer.string = session.activity(now: now)
        activityLayer.foregroundColor = NSColor(white: 1, alpha: 0.75).cgColor
        CATransaction.commit()
        setAccessibilityLabel("\(title), \(session.activity(now: now))")

        updateGauge(session.context)

        let newLook = "\(session.state)\(style)\(config.baseAlpha)\(config.blinkDimAlpha)\(config.blinkInterval)\(blink)"
        if newLook != look {
            let entering = !look.isEmpty && previous != session.state
            look = newLook
            animate(style: style, config: config, blink: blink, entering: entering)
        }
    }

    /// Refresh the elapsed time only.
    func tick(now: Date) {
        guard session.state == .thinking else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        activityLayer.string = session.activity(now: now)
        CATransaction.commit()
    }

    private func updateGauge(_ context: Double?) {
        let used = context ?? 0
        gauge.isHidden = context == nil
        gauge.backgroundColor = (used > 0.85 ? NSColor.systemRed : used > 0.6 ? .systemOrange
                                    : NSColor(white: 1, alpha: 0.55)).cgColor
        gauge.frame = CGRect(x: 0, y: bounds.height - 2, width: bounds.width * used, height: 2)
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fill.frame = bounds
        icon.bounds = CGRect(x: 0, y: 0, width: 22, height: 22)
        icon.position = CGPoint(x: compact ? bounds.midX : 16, y: bounds.midY)
        let width = max(0, bounds.width - Self.textX - 5)
        titleLayer.frame = CGRect(x: Self.textX, y: 1, width: width, height: 15)
        activityLayer.frame = CGRect(x: Self.textX, y: 14.5, width: width, height: 13)
        titleLayer.isHidden = compact
        activityLayer.isHidden = compact
        updateGauge(session.context)
        CATransaction.commit()
    }

    // MARK: - Animation

    private func animate(style: StateStyle, config: Config, blink: Bool, entering: Bool) {
        [fill, icon, activityLayer].forEach { $0.removeAllAnimations() }
        activityLayer.mask = nil

        icon.contents = Self.image(style)
        icon.opacity = session.state == .idle ? 0.6 : 1
        fill.backgroundColor = style.color.cgColor
        fill.opacity = Float(config.baseAlpha)

        // Pulsing is the user's own setting; the rest is decoration and goes
        // away with "Reduce motion".
        if blink {
            let pulse = CABasicAnimation(keyPath: "opacity")
            pulse.fromValue = config.baseAlpha
            pulse.toValue = config.blinkDimAlpha
            pulse.duration = config.blinkInterval
            pulse.autoreverses = true
            loop(pulse, on: fill)
        }
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }

        if style.icon == Self.spark, style.symbol.isEmpty, session.state.isWorking {
            let frames = CAKeyframeAnimation(keyPath: "contents")
            let glyphs = ["·", "✢", "✳", "✶", "✻", "✽"]
            frames.values = (glyphs + glyphs.reversed()).compactMap { glyph -> CGImage? in
                var frame = style
                frame.icon = glyph
                return Self.image(frame)
            }
            frames.calculationMode = .discrete
            frames.duration = 1.4
            loop(frames, on: icon)
        }

        switch session.state {
        case .thinking:
            if ["🔄", "🔁", "♻️", "⚙️", "🌀"].contains(style.icon) || style.symbol.contains("arrow") {
                spin()
            } else {
                keyframes("transform.scale", [1, 1.15, 1], duration: 1.6)
            }
            shimmer()
        case .tool_running:
            if style.icon == "⚙️" || style.symbol.contains("gear") { spin() }
            else { keyframes("transform.rotation.z", [0, -0.45, 0.25, 0], duration: 0.8) }
            shimmer()
        case .waiting_input, .waiting_approval:
            // A short shake, then a rest: noticeable without being frantic.
            keyframes("transform.rotation.z", [0, 0.3, -0.3, 0.2, -0.2, 0, 0, 0, 0, 0, 0], duration: 1.8)
        case .starting:
            keyframes("opacity", [1, 0.45, 1], duration: 1.6)
        case .done, .error, .idle:
            break
        }

        guard entering else { return }
        if session.state != .idle {
            let pop = CASpringAnimation(keyPath: "transform.scale")
            pop.fromValue = 0.3
            pop.toValue = 1
            pop.damping = 9
            pop.stiffness = 220
            pop.duration = pop.settlingDuration
            icon.add(pop, forKey: "pop")
        }
        if session.state == .done || session.state == .error { sweep(style.color) }
    }

    private func loop(_ animation: CAAnimation, on layer: CALayer) {
        animation.repeatCount = .infinity
        animation.isRemovedOnCompletion = false
        // Always keyed: Core Animation loses unkeyed animations when they are
        // added in the same transaction as a removeAllAnimations().
        layer.add(animation, forKey: "loop." + ((animation as? CAPropertyAnimation)?.keyPath ?? ""))
    }

    private func keyframes(_ keyPath: String, _ values: [Double], duration: Double) {
        let animation = CAKeyframeAnimation(keyPath: keyPath)
        animation.values = values
        animation.duration = duration
        animation.calculationMode = .cubic
        loop(animation, on: icon)
    }

    private func spin() {
        let animation = CABasicAnimation(keyPath: "transform.rotation.z")
        animation.fromValue = 0
        animation.toValue = 2 * Double.pi
        animation.duration = 2
        loop(animation, on: icon)
    }

    /// Light running along the activity line while Claude works.
    private func shimmer() {
        let mask = CAGradientLayer()
        // Oversized so it still covers the text whatever the pill's width.
        mask.frame = CGRect(x: 0, y: -2, width: 320, height: 20)
        mask.startPoint = CGPoint(x: 0, y: 0.5)
        mask.endPoint = CGPoint(x: 1, y: 0.5)
        mask.colors = [0.6, 1, 0.6].map { NSColor(white: 1, alpha: $0).cgColor }
        mask.locations = [-0.4, -0.2, 0]
        activityLayer.mask = mask
        let move = CABasicAnimation(keyPath: "locations")
        move.fromValue = [-0.4, -0.2, 0]
        move.toValue = [1, 1.2, 1.4]
        move.duration = 1.8
        loop(move, on: mask)
    }

    /// One bright band crossing the pill when a turn ends.
    private func sweep(_ color: NSColor) {
        let band = CAGradientLayer()
        band.frame = CGRect(x: -80, y: 0, width: 80, height: bounds.height)
        band.startPoint = CGPoint(x: 0, y: 0.5)
        band.endPoint = CGPoint(x: 1, y: 0.5)
        band.colors = [color.withAlphaComponent(0).cgColor,
                       color.blended(withFraction: 0.5, of: .white)!.cgColor,
                       color.withAlphaComponent(0).cgColor]
        layer?.insertSublayer(band, above: fill)
        CATransaction.begin()
        CATransaction.setCompletionBlock { band.removeFromSuperlayer() }
        let move = CABasicAnimation(keyPath: "position.x")
        move.fromValue = -40
        move.toValue = bounds.width + 40
        move.duration = 0.7
        move.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        band.add(move, forKey: "sweep")
        CATransaction.commit()
    }

    // MARK: - Icon

    /// Emoji and SF Symbols both end up as a bitmap, so they animate alike.
    static func image(_ style: StateStyle, size: CGFloat = 16) -> CGImage? {
        let canvas = NSSize(width: size + 6, height: size + 6)
        let image = NSImage(size: canvas, flipped: false) { rect in
            let drawable: NSImage
            if !style.symbol.isEmpty,
               let symbol = NSImage(systemSymbolName: style.symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: size - 1, weight: .semibold)
                    .applying(.init(paletteColors: [.white]))) {
                drawable = symbol
            } else {
                let isEmoji = style.icon.unicodeScalars.contains { $0.properties.isEmojiPresentation || $0.value == 0xFE0F }
                let text = NSAttributedString(string: style.icon, attributes: [
                    .font: NSFont.systemFont(ofSize: isEmoji ? size - 1 : size + 2, weight: .bold),
                    .foregroundColor: NSColor.white,
                ])
                let bounds = text.size()
                text.draw(at: NSPoint(x: rect.midX - bounds.width / 2, y: rect.midY - bounds.height / 2))
                return true
            }
            drawable.draw(in: NSRect(x: rect.midX - drawable.size.width / 2, y: rect.midY - drawable.size.height / 2,
                                     width: drawable.size.width, height: drawable.size.height))
            return true
        }
        // The Touch Bar is always 2x, whatever the main display is.
        return image.cgImage(forProposedRect: nil, context: nil,
                             hints: [.ctm: NSAffineTransform(transform: AffineTransform(scale: 2))])
    }
}
