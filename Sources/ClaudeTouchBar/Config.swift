import AppKit

/// Visual appearance for one session state.
struct StateStyle {
    var icon: String      // emoji shown before the name (used if `symbol` is empty)
    var symbol: String    // optional SF Symbol name (takes precedence over icon)
    var color: NSColor    // bezel / tint colour
    var blink: Bool       // pulse this button to grab attention
}

/// User-tunable configuration, loaded from JSON with baked-in defaults.
enum SessionSort: String {
    case attention   // needs-you first, then done, then in-progress, then idle
    case recent      // most recently updated first
    case name        // alphabetical by directory
}

struct Config {
    var blinkEnabled: Bool
    var blinkInterval: TimeInterval
    var blinkDimAlpha: CGFloat
    var baseAlpha: CGFloat
    var compact: Bool            // show only the icon (no directory name)
    var sort: SessionSort
    var idleAfterSeconds: Double // 0 = never; otherwise stale non-attention sessions show as idle
    var styles: [SessionState: StateStyle]

    func style(for state: SessionState) -> StateStyle {
        styles[state] ?? Config.fallback
    }

    static let fallback = StateStyle(icon: "•", symbol: "", color: .systemGray, blink: false)

    static let `default` = Config(
        blinkEnabled: true,
        blinkInterval: 0.6,
        blinkDimAlpha: 0.12,
        baseAlpha: 0.35,
        compact: false,
        sort: .attention,
        idleAfterSeconds: 600,
        styles: [
            .starting:         StateStyle(icon: "🔄", symbol: "", color: NSColor(hex: "#8E8E93")!, blink: false),
            .thinking:         StateStyle(icon: "🤔", symbol: "", color: NSColor(hex: "#FF9F0A")!, blink: false),
            .tool_running:     StateStyle(icon: "⚙️", symbol: "", color: NSColor(hex: "#FF9F0A")!, blink: false),
            .waiting_input:    StateStyle(icon: "💬", symbol: "", color: NSColor(hex: "#0A84FF")!, blink: true),
            .waiting_approval: StateStyle(icon: "❓", symbol: "", color: NSColor(hex: "#FFD60A")!, blink: true),
            .done:             StateStyle(icon: "✅", symbol: "", color: NSColor(hex: "#34C759")!, blink: true),
            .error:            StateStyle(icon: "❌", symbol: "", color: NSColor(hex: "#FF453A")!, blink: true),
            .idle:             StateStyle(icon: "💤", symbol: "", color: NSColor(hex: "#8E8E93")!, blink: false),
        ])
}

/// Loads `~/.config/claude-touchbar/config.json`, writes a default if missing,
/// and live-reloads it when edited.
final class ConfigStore {
    private(set) var config: Config = .default
    var onChange: ((Config) -> Void)?

    private let dir = NSString(string: "~/.config/claude-touchbar").expandingTildeInPath
    private var path: String { "\(dir)/config.json" }
    private var stream: FSEventStreamRef?

    var fileURL: URL { URL(fileURLWithPath: path) }

    func start() {
        writeDefaultIfMissing()
        config = loadOrDefault()
        watch()
    }

    // MARK: - Mutations (used by the menu-bar settings submenu)

    /// Mutate, persist to disk, and notify immediately.
    func update(_ mutate: (inout Config) -> Void) {
        var c = config
        mutate(&c)
        config = c
        save(c)
        onChange?(c)
    }

    func reloadFromDisk() {
        config = loadOrDefault()
        onChange?(config)
    }

    func resetToDefault() {
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try? Self.defaultJSON.data(using: .utf8)?.write(to: fileURL)
        config = loadOrDefault()
        onChange?(config)
    }

    func openInEditor() { NSWorkspace.shared.open(fileURL) }
    func revealInFinder() { NSWorkspace.shared.activateFileViewerSelecting([fileURL]) }

    private func save(_ c: Config) {
        var states: [String: Any] = [:]
        for (state, s) in c.styles {
            states[state.rawValue] = [
                "icon": s.icon, "symbol": s.symbol,
                "color": s.color.hexString, "blink": s.blink,
            ]
        }
        let root: [String: Any] = [
            "blinkEnabled": c.blinkEnabled,
            "blinkIntervalSeconds": c.blinkInterval,
            "blinkDimAlpha": Double(c.blinkDimAlpha),
            "baseAlpha": Double(c.baseAlpha),
            "compact": c.compact,
            "sort": c.sort.rawValue,
            "idleAfterSeconds": c.idleAfterSeconds,
            "states": states,
        ]
        guard let data = try? JSONSerialization.data(
            withJSONObject: root, options: [.prettyPrinted, .sortedKeys]) else { return }
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try? data.write(to: fileURL)
    }

    // MARK: - Loading

    private func loadOrDefault() -> Config {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return .default }

        var cfg = Config.default
        if let v = json["blinkEnabled"] as? Bool { cfg.blinkEnabled = v }
        if let v = json["blinkIntervalSeconds"] as? Double, v > 0 { cfg.blinkInterval = v }
        if let v = json["blinkDimAlpha"] as? Double { cfg.blinkDimAlpha = CGFloat(max(0, min(1, v))) }
        if let v = json["baseAlpha"] as? Double { cfg.baseAlpha = CGFloat(max(0, min(1, v))) }
        if let v = json["compact"] as? Bool { cfg.compact = v }
        if let v = json["sort"] as? String, let s = SessionSort(rawValue: v) { cfg.sort = s }
        if let v = json["idleAfterSeconds"] as? Double, v >= 0 { cfg.idleAfterSeconds = v }

        if let states = json["states"] as? [String: [String: Any]] {
            for (key, dict) in states {
                guard let state = SessionState(rawValue: key) else { continue }
                var style = cfg.styles[state] ?? Config.fallback
                if let s = dict["icon"] as? String { style.icon = s }
                if let s = dict["symbol"] as? String { style.symbol = s }
                if let s = dict["color"] as? String, let c = NSColor(hex: s) { style.color = c }
                if let b = dict["blink"] as? Bool { style.blink = b }
                cfg.styles[state] = style
            }
        }
        return cfg
    }

    // MARK: - Default file

    private func writeDefaultIfMissing() {
        guard !FileManager.default.fileExists(atPath: path) else { return }
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try? Self.defaultJSON.data(using: .utf8)?.write(to: URL(fileURLWithPath: path))
    }

    // MARK: - Watching

    private func watch() {
        var context = FSEventStreamContext(
            version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil, release: nil, copyDescription: nil)

        let callback: FSEventStreamCallback = { _, info, _, _, _, _ in
            guard let info = info else { return }
            let store = Unmanaged<ConfigStore>.fromOpaque(info).takeUnretainedValue()
            let new = store.loadOrDefault()
            store.config = new
            DispatchQueue.main.async { store.onChange?(new) }
        }

        stream = FSEventStreamCreate(
            kCFAllocatorDefault, callback, &context, [dir] as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.3,
            FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents))
        guard let stream = stream else { return }
        FSEventStreamScheduleWithRunLoop(stream, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        FSEventStreamStart(stream)
    }

    // Human-friendly starter file. Mirrors Config.default.
    static let defaultJSON = """
    {
      "blinkEnabled": true,
      "blinkIntervalSeconds": 0.6,
      "blinkDimAlpha": 0.12,
      "baseAlpha": 0.35,
      "compact": false,
      "sort": "attention",
      "idleAfterSeconds": 600,
      "_help": "icon = emoji. symbol = optional SF Symbol name (overrides icon). color = hex. blink = pulse. sort = attention|recent|name. compact = icon only. idleAfterSeconds = stale non-attention sessions show idle (0 = never).",
      "states": {
        "starting":         { "icon": "🔄", "symbol": "", "color": "#8E8E93", "blink": false },
        "thinking":         { "icon": "🤔", "symbol": "", "color": "#FF9F0A", "blink": false },
        "tool_running":     { "icon": "⚙️", "symbol": "", "color": "#FF9F0A", "blink": false },
        "waiting_input":    { "icon": "💬", "symbol": "", "color": "#0A84FF", "blink": true },
        "waiting_approval": { "icon": "❓", "symbol": "", "color": "#FFD60A", "blink": true },
        "done":             { "icon": "✅", "symbol": "", "color": "#34C759", "blink": true },
        "error":            { "icon": "❌", "symbol": "", "color": "#FF453A", "blink": true },
        "idle":             { "icon": "💤", "symbol": "", "color": "#8E8E93", "blink": false }
      }
    }
    """
}

extension NSColor {
    /// "#RRGGBB" or "#RRGGBBAA" (with or without leading #).
    convenience init?(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("#") { s.removeFirst() }
        guard let value = UInt64(s, radix: 16) else { return nil }
        let r, g, b, a: CGFloat
        switch s.count {
        case 6:
            r = CGFloat((value >> 16) & 0xFF) / 255
            g = CGFloat((value >> 8) & 0xFF) / 255
            b = CGFloat(value & 0xFF) / 255
            a = 1
        case 8:
            r = CGFloat((value >> 24) & 0xFF) / 255
            g = CGFloat((value >> 16) & 0xFF) / 255
            b = CGFloat((value >> 8) & 0xFF) / 255
            a = CGFloat(value & 0xFF) / 255
        default:
            return nil
        }
        self.init(srgbRed: r, green: g, blue: b, alpha: a)
    }

    /// "#RRGGBB" in sRGB.
    var hexString: String {
        let c = usingColorSpace(.sRGB) ?? self
        let r = Int(round(c.redComponent * 255))
        let g = Int(round(c.greenComponent * 255))
        let b = Int(round(c.blueComponent * 255))
        return String(format: "#%02X%02X%02X", r, g, b)
    }
}
