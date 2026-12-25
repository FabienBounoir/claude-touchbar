import Foundation

/// Keeps an up-to-date list of live Claude Code sessions, from two sources:
///
///  - `~/.claude/sessions/<pid>.json`, written by Claude Code itself: which
///    sessions exist, their process, name, and busy/idle status.
///  - `/tmp/claude-sessions/<id>.json`, written by our hook: the detail (tool,
///    question, error…) as it happens.
///
/// The first one is undocumented, so if it ever goes away the hook files alone
/// are enough: they carry the pid too.
final class SessionMonitor {
    private let registryDir: String
    private let hookDir: String
    private var stream: FSEventStreamRef?
    private var sessions: [ClaudeSession] = []
    private(set) var usage = Usage(json: [:])
    private var transcripts: [String: (modified: Date, tokens: Int)] = [:]

    /// Called on the main thread whenever something changed.
    var onSessionsChanged: (([ClaudeSession]) -> Void)?

    init(registryDir: String? = nil, hookDir: String? = nil) {
        let env = ProcessInfo.processInfo.environment
        let claudeDir = env["CLAUDE_CONFIG_DIR"] ?? NSHomeDirectory() + "/.claude"
        self.registryDir = registryDir ?? claudeDir + "/sessions"
        self.hookDir = hookDir ?? env["CLAUDE_TOUCHBAR_DIR"] ?? "/private/tmp/claude-sessions"
    }

    func start() {
        try? FileManager.default.createDirectory(
            atPath: hookDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        reload()

        var context = FSEventStreamContext(
            version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil, release: nil, copyDescription: nil)
        stream = FSEventStreamCreate(
            kCFAllocatorDefault,
            { _, info, _, _, _, _ in
                Unmanaged<SessionMonitor>.fromOpaque(info!).takeUnretainedValue().reload()
            },
            &context, [hookDir, registryDir] as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.1,
            FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents))
        guard let stream else { return }
        FSEventStreamSetDispatchQueue(stream, .main)
        FSEventStreamStart(stream)
    }

    /// Also called periodically: a crashed session writes no file.
    func reload() {
        let next = load()
        let nextUsage = Usage(json: Self.read(hookDir + "/usage.json") ?? [:])
        guard next != sessions || nextUsage != usage else { return }
        sessions = next
        usage = nextUsage
        onSessionsChanged?(next)
    }

    func load() -> [ClaudeSession] {
        let registry = Self.readAll(registryDir).map(\.json).filter {
            ($0["kind"] as? String ?? "interactive") == "interactive" && Self.isAlive($0["pid"])
        }
        var hooks: [String: [String: Any]] = [:]
        for (path, json) in Self.readAll(hookDir) {
            guard let id = json["session_id"] as? String else { continue }
            if Self.isAlive(json["pid"]) || registry.contains(where: { $0["sessionId"] as? String == id }) {
                hooks[id] = json
            } else {
                try? FileManager.default.removeItem(atPath: path)   // crashed session
            }
        }
        if registry.isEmpty {
            return hooks.map { session(id: $0.key, registry: [:], hook: $0.value) }.sorted { $0.id < $1.id }
        }
        return registry.compactMap { entry in
            (entry["sessionId"] as? String).map { session(id: $0, registry: entry, hook: hooks[$0] ?? [:]) }
        }.sorted { $0.id < $1.id }
    }

    private func session(id: String, registry: [String: Any], hook: [String: Any]) -> ClaudeSession {
        func date(_ json: [String: Any], _ key: String, scale: Double = 1) -> Date? {
            (json[key] as? Double).flatMap { $0 > 0 ? Date(timeIntervalSince1970: $0 / scale) : nil }
        }
        let hookDate = date(hook, "last_update")
        let statusDate = date(registry, "statusUpdatedAt", scale: 1000)
        let state = Self.resolve(
            hook: (hook["state"] as? String).flatMap(SessionState.init), at: hookDate ?? .distantPast,
            status: registry["status"] as? String, at: statusDate ?? .distantPast)

        var s = ClaudeSession(id: id, state: state, pid: pid_t(registry["pid"] as? Int ?? hook["pid"] as? Int ?? 0))
        s.title = registry["name"] as? String ?? ""
        s.tool = hook["tool"] as? String ?? ""
        s.detail = hook["detail"] as? String ?? ""
        // The registry's cwd is where the session was opened; the hook's one
        // follows every `cd` Claude makes.
        s.cwd = registry["cwd"] as? String ?? hook["cwd"] as? String ?? ""
        s.model = hook["model"] as? String ?? ""
        s.turnStartedAt = date(hook, "turn_started_at")
        s.lastUpdate = hookDate ?? statusDate ?? .distantPast
        if let path = hook["transcript_path"] as? String, let size = hook["context_size"] as? Int, size > 0,
           let tokens = contextTokens(path) {
            s.context = min(1, Double(tokens) / Double(size))
        }
        return s
    }

    /// The hook gives the detail, Claude Code's own status corrects it when it
    /// is newer: a turn can end or resume without any hook firing.
    static func resolve(hook: SessionState?, at hookDate: Date,
                        status: String?, at statusDate: Date) -> SessionState {
        guard let hook else { return status == "busy" ? .thinking : .idle }
        guard statusDate > hookDate else { return hook }
        if status == "idle", hook.isWorking { return .done }
        if status == "busy", hook == .done || hook == .idle || hook == .starting { return .thinking }
        return hook
    }

    // MARK: - Context usage

    /// Tokens in context, from the last API response in the transcript.
    private func contextTokens(_ path: String) -> Int? {
        let known = transcripts[path]
        guard let modified = (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date,
              modified != known?.modified,
              let file = FileHandle(forReadingAtPath: path) else { return known?.tokens }
        defer { try? file.close() }
        // ponytail: last 512 KB only. If one tool result is bigger than that,
        // we keep the previous figure until the next response.
        let end = (try? file.seekToEnd()) ?? 0
        try? file.seek(toOffset: end > 524_288 ? end - 524_288 : 0)
        guard let tail = try? file.readToEnd(),
              let tokens = Self.lastContextTokens(in: tail) ?? known?.tokens else { return known?.tokens }
        transcripts[path] = (modified, tokens)
        return tokens
    }

    static func lastContextTokens(in jsonl: Data) -> Int? {
        let marker = Data("\"usage\":".utf8)
        for line in jsonl.split(separator: UInt8(ascii: "\n")).reversed() where line.range(of: marker) != nil {
            guard let json = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                  json["type"] as? String == "assistant", json["isSidechain"] as? Bool != true,
                  let usage = (json["message"] as? [String: Any])?["usage"] as? [String: Any]
            else { continue }
            let total = ["input_tokens", "cache_creation_input_tokens", "cache_read_input_tokens"]
                .reduce(0) { $0 + (usage[$1] as? Int ?? 0) }
            if total > 0 { return total }
        }
        return nil
    }

    // MARK: - Files

    private static func readAll(_ dir: String) -> [(path: String, json: [String: Any])] {
        ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? [])
            .filter { $0.hasSuffix(".json") && !$0.hasPrefix(".") }
            .compactMap { file in
                let path = "\(dir)/\(file)"
                return read(path).map { (path, $0) }
            }
    }

    private static func read(_ path: String) -> [String: Any]? {
        FileManager.default.contents(atPath: path)
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    }

    // ponytail: a recycled pid would keep a crashed session on screen; compare
    // process start times if that ever happens for real.
    private static func isAlive(_ pid: Any?) -> Bool {
        guard let pid = pid as? Int, pid > 1 else { return false }
        return kill(pid_t(pid), 0) == 0 || errno == EPERM
    }
}
