import AppKit

/// Share of the claude.ai limits already used, as reported by the status line.
struct Usage: Equatable {
    struct Window: Equatable {
        let used: Double        // 0...1
        let resetsAt: Date
    }
    var fiveHour: Window?
    var sevenDay: Window?

    init(json: [String: Any], now: Date = Date()) {
        func window(_ key: String) -> Window? {
            guard let w = json[key] as? [String: Any], let used = w["used_percentage"] as? Double,
                  let resets = w["resets_at"] as? Double, resets > now.timeIntervalSince1970 else { return nil }
            return Window(used: min(1, max(0, used / 100)), resetsAt: Date(timeIntervalSince1970: resets))
        }
        fiveHour = window("five_hour")
        sevenDay = window("seven_day")
    }

    var isEmpty: Bool { fiveHour == nil && sevenDay == nil }
}

/// Two small gauges, 5 hours and week. A tap shows when they reset.
final class UsageView: NSButton {
    static let width: CGFloat = 92

    private struct Row {
        let name = CATextLayer.touchBar(.systemFont(ofSize: 10, weight: .medium))
        let value = CATextLayer.touchBar(.monospacedDigitSystemFont(ofSize: 10, weight: .semibold))
        let track = CALayer()
        let bar = CALayer()
    }
    private let rows = [Row(), Row()]
    private var usage: Usage?
    private var showsReset = false

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: Self.width, height: SessionPill.height))
        title = ""
        isBordered = false
        wantsLayer = true
        target = self
        action = #selector(flip)
        for (row, name) in zip(rows, ["5 h", "7 j"]) {
            row.name.string = name
            row.name.foregroundColor = NSColor(white: 1, alpha: 0.6).cgColor
            row.value.alignmentMode = .right
            row.track.backgroundColor = NSColor(white: 1, alpha: 0.18).cgColor
            [row.track, row.bar].forEach { $0.cornerRadius = 2 }
            [row.name, row.track, row.bar, row.value].forEach(layer!.addSublayer)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func draw(_ dirtyRect: NSRect) {}

    func update(_ usage: Usage) {
        guard usage != self.usage else { return }
        self.usage = usage
        refresh()
    }

    @objc private func flip() {
        showsReset.toggle()
        refresh()
        guard showsReset else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
            self?.showsReset = false
            self?.refresh()
        }
    }

    private func refresh() {
        for (i, window) in [usage?.fiveHour, usage?.sevenDay].enumerated() {
            let row = rows[i], y = CGFloat(i) * 14 + 1.5
            [row.name, row.track, row.bar, row.value].forEach { $0.isHidden = window == nil }
            guard let window else { continue }
            row.name.frame = CGRect(x: 0, y: y, width: 22, height: 13)
            row.track.frame = CGRect(x: 23, y: y + 5, width: 34, height: 4)
            row.bar.frame = CGRect(x: 23, y: y + 5, width: 34 * window.used, height: 4)
            row.bar.backgroundColor = NSColor.gauge(window.used).cgColor
            [row.track, row.bar].forEach { $0.isHidden = showsReset }
            row.value.string = showsReset ? "↻ " + Self.reset(window.resetsAt) : "\(Int(window.used * 100)) %"
            row.value.foregroundColor = NSColor.white.cgColor
            row.value.frame = showsReset ? CGRect(x: 22, y: y, width: Self.width - 22, height: 13)
                                         : CGRect(x: 58, y: y, width: Self.width - 58, height: 13)
        }
        setAccessibilityLabel("Limites : " + zip(["5 heures", "semaine"], [usage?.fiveHour, usage?.sevenDay])
            .compactMap { name, w in w.map { "\(name) \(Int($0.used * 100)) %" } }.joined(separator: ", "))
    }

    /// "18:30" today, "lun. 09:00" otherwise.
    static func reset(_ date: Date) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "fr_FR")
        format.dateFormat = Calendar.current.isDateInToday(date) ? "HH:mm" : "EEE HH:mm"
        return format.string(from: date)
    }
}

extension NSColor {
    /// White while there is room, then orange, then red.
    static func gauge(_ used: Double) -> NSColor {
        used > 0.85 ? .systemRed : used > 0.6 ? .systemOrange : NSColor(white: 1, alpha: 0.7)
    }
}

extension CATextLayer {
    static func touchBar(_ font: NSFont) -> CATextLayer {
        let text = CATextLayer()
        text.font = font
        text.fontSize = font.pointSize
        text.truncationMode = .end
        text.contentsScale = 2      // always, whatever the main display is
        return text
    }
}
