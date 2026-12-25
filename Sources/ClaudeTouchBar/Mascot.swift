import AppKit

/// A small pixel creature living in the free space right of the pills. It runs
/// while Claude works, jumps when you are needed and sleeps with everyone else.
final class Mascot: NSButton {
    static let minWidth: CGFloat = 34

    enum Mood { case asleep, strolling, working, alert }

    static func mood(for sessions: [ClaudeSession]) -> Mood {
        if sessions.contains(where: { $0.state.needsAttention }) { return .alert }
        if sessions.contains(where: { $0.state.isWorking }) { return .working }
        return sessions.allSatisfy { $0.state == .idle } ? .asleep : .strolling
    }

    private static let pixel: CGFloat = 2.5
    private static let size = CGSize(width: 12 * pixel, height: 7 * pixel)

    // # body, o eye, - closed eye. Eyes sit off-centre: it looks where it goes.
    private static let stepA = frame(["  ########  ", "  ###o##o#  ", "############", "############", "  ########  ", "  # #  # #  ", "  # #  # #  "])
    private static let stepB = frame(["  ########  ", "  ###o##o#  ", "############", "############", "  ########  ", "   # ## #   ", "  #  ##  #  "])
    private static let cheer = frame(["# ######## #", "# ##o##o## #", "############", "  ########  ", "  ########  ", "  # #  # #  ", "  # #  # #  "])
    private static let sleep = frame(["            ", "            ", "  ########  ", "  ########  ", " ##--##--## ", "############", " # #    # # "])

    private let body = CALayer()
    private let snore = CATextLayer.touchBar(.systemFont(ofSize: 9, weight: .bold))
    private var mood: Mood?
    private var laidOutWidth: CGFloat = 0

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: Self.minWidth, height: SessionPill.height))
        title = ""
        isBordered = false
        wantsLayer = true
        target = self
        action = #selector(celebrate)
        setAccessibilityLabel("Mascotte")
        body.bounds.size = Self.size
        body.magnificationFilter = .nearest
        body.contentsGravity = .resize
        snore.string = "z"
        snore.foregroundColor = NSColor(white: 1, alpha: 0.8).cgColor
        snore.bounds.size = CGSize(width: 8, height: 12)
        layer!.addSublayer(body)
        layer!.addSublayer(snore)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func draw(_ dirtyRect: NSRect) {}

    /// Animations are dropped when the bar leaves the screen.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        mood = nil
    }

    func update(_ mood: Mood) {
        guard mood != self.mood || bounds.width != laidOutWidth else { return }
        self.mood = mood
        laidOutWidth = bounds.width

        let left = Self.size.width / 2 + 2, right = max(left, bounds.width - left)
        let ground = bounds.height - Self.size.height / 2 - 1
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        body.removeAllAnimations()
        snore.removeAllAnimations()
        body.position = CGPoint(x: right, y: ground)
        body.contents = mood == .asleep ? Self.sleep : mood == .alert ? Self.cheer : Self.stepA
        snore.isHidden = mood != .asleep
        snore.position = CGPoint(x: right + 10, y: 8)
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }

        switch mood {
        case .asleep:
            loop("transform.scale.y", [1, 0.92, 1], duration: 3)
            snore.add(Self.loop("position.y", [14, 4], duration: 3), forKey: "rise")
            snore.add(Self.loop("opacity", [0, 1, 0], duration: 3), forKey: "fade")
        case .alert:
            loop("position.y", [ground, ground - 9, ground, ground - 5, ground, ground, ground], duration: 1.4)
        case .strolling, .working:
            let running = mood == .working
            loop("contents", [Self.stepA!, Self.stepB!], duration: running ? 0.24 : 0.6, mode: .discrete)
            let distance = right - left
            guard distance > 20 else { break }      // no room: jog on the spot
            let lap = Double(distance) * 2 / (running ? 45 : 14)
            loop("position.x", [right, left, right], duration: lap)
            loop("transform.scale.x", [-1, 1], duration: lap, mode: .discrete)
        }
    }

    /// Two hops, arms up: a turn just ended, or someone poked it.
    @objc func celebrate() {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let ground = body.position.y
        let hop = CAKeyframeAnimation(keyPath: "position.y")
        hop.values = [ground, ground - 10, ground, ground - 7, ground]
        let arms = CAKeyframeAnimation(keyPath: "contents")
        arms.values = [Self.cheer!, Self.cheer!]
        arms.calculationMode = .discrete
        for (key, animation) in ["hop": hop, "arms": arms] {
            animation.duration = 0.9
            body.add(animation, forKey: key)
        }
    }

    private func loop(_ keyPath: String, _ values: [Any], duration: Double,
                      mode: CAAnimationCalculationMode = .linear) {
        body.add(Self.loop(keyPath, values, duration: duration, mode: mode), forKey: "loop." + keyPath)
    }

    private static func loop(_ keyPath: String, _ values: [Any], duration: Double,
                             mode: CAAnimationCalculationMode = .linear) -> CAAnimation {
        let animation = CAKeyframeAnimation(keyPath: keyPath)
        animation.values = values
        animation.duration = duration
        animation.calculationMode = mode
        animation.repeatCount = .infinity
        animation.isRemovedOnCompletion = false
        return animation
    }

    /// One bitmap pixel per character, scaled up by the layer.
    private static func frame(_ rows: [String]) -> CGImage? {
        let colors: [Character: UInt32] = ["#": 0xFF57_77D9, "o": 0xFF00_0000, "-": 0xFF20_3060]   // ABGR
        let pixels = rows.flatMap { $0.map { colors[$0] ?? 0 } }
        let data = pixels.withUnsafeBytes { Data($0) } as CFData
        return CGImage(width: rows[0].count, height: rows.count, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: rows[0].count * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: CGDataProvider(data: data)!, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}
