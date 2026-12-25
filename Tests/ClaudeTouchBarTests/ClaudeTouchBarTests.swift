import XCTest
@testable import ClaudeTouchBar

final class ClaudeTouchBarTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        for sub in ["registry", "hooks"] {
            try FileManager.default.createDirectory(at: dir.appendingPathComponent(sub), withIntermediateDirectories: true)
        }
    }

    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    /// Runs the real hook script, whose parent (this test) plays claude.
    private func hook(_ event: String, _ payload: [String: Any]) throws {
        try run("claude-session-hook.sh", [event], payload.merging(["session_id": "s1", "cwd": "/x/proj"]) { a, _ in a })
    }

    private func run(_ name: String, _ arguments: [String], _ payload: [String: Any]) throws {
        let script = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../hooks/" + name)
        let process = Process(), stdin = Pipe()
        process.executableURL = script
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.environment = ProcessInfo.processInfo.environment
            .merging(["CLAUDE_TOUCHBAR_DIR": dir.appendingPathComponent("hooks").path]) { $1 }
        process.standardInput = stdin
        try process.run()
        stdin.fileHandleForWriting.write(try JSONSerialization.data(withJSONObject: payload))
        try stdin.fileHandleForWriting.close()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
    }

    private func load() -> [ClaudeSession] {
        SessionMonitor(registryDir: dir.appendingPathComponent("registry").path,
                       hookDir: dir.appendingPathComponent("hooks").path).load()
    }

    func testTurnFromHookToSession() throws {
        let transcript = dir.appendingPathComponent("t.jsonl")
        try #"""
        {"type":"assistant","message":{"usage":{"input_tokens":2,"cache_creation_input_tokens":8,"cache_read_input_tokens":40}}}
        {"type":"assistant","isSidechain":true,"message":{"usage":{"input_tokens":99}}}
        {"type":"user","message":{"content":"\"usage\": not this one"}}
        """#.write(to: transcript, atomically: true, encoding: .utf8)

        try hook("UserPromptSubmit", ["transcript_path": transcript.path])
        XCTAssertEqual(load().first?.state, .thinking)

        try hook("PreToolUse", ["tool_name": "Edit", "tool_input": ["file_path": "/a/b/Main.swift"],
                                "model": "claude-opus-5-6", "context_window": ["context_window_size": 100]])
        let s = try XCTUnwrap(load().first)
        XCTAssertEqual(s.state, .tool_running)
        XCTAssertEqual(s.activity(now: Date()), "Écrit Main.swift")
        XCTAssertEqual(s.context, 0.5)
        XCTAssertEqual(s.modelName, "Opus 5.6")
        XCTAssertEqual(s.pid, getpid())
        XCTAssertNotNil(s.turnStartedAt)

        try hook("PreToolUse", ["tool_name": "AskUserQuestion", "tool_input": ["questions": [["question": "Bleu ?"]]]])
        XCTAssertEqual(load().first?.state, .waiting_input)
        XCTAssertEqual(load().first?.detail, "Bleu ?")

        try hook("Stop", [:])
        try hook("Notification", ["notification_type": "idle_prompt"])
        XCTAssertEqual(load().first?.state, .done, "a finished session must not turn into an alert")

        try hook("SessionEnd", [:])
        XCTAssertTrue(load().isEmpty)
    }

    func testDeadProcessIsDropped() throws {
        let file = dir.appendingPathComponent("hooks/x.json")
        try #"{"session_id":"x","state":"thinking","pid":99999999}"#.write(to: file, atomically: true, encoding: .utf8)
        XCTAssertTrue(load().isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func testRegistryStatusCorrectsHook() {
        let old = Date(timeIntervalSince1970: 1), new = Date(timeIntervalSince1970: 2)
        func resolve(_ s: SessionState?, _ h: Date, _ status: String?, _ r: Date) -> SessionState {
            SessionMonitor.resolve(hook: s, at: h, status: status, at: r)
        }
        XCTAssertEqual(resolve(nil, old, "busy", new), .thinking)
        XCTAssertEqual(resolve(.tool_running, old, "idle", new), .done)
        XCTAssertEqual(resolve(.tool_running, new, "idle", old), .tool_running)
        XCTAssertEqual(resolve(.done, old, "busy", new), .thinking)
        XCTAssertEqual(resolve(.waiting_approval, old, "busy", new), .waiting_approval)
        XCTAssertEqual(resolve(.done, old, nil, .distantPast), .done)
    }

    func testIdleTimeoutSparesWorkingSessions() {
        func session(_ id: String, _ state: SessionState) -> ClaudeSession {
            var s = ClaudeSession(id: id, state: state, pid: 1)
            s.lastUpdate = Date(timeIntervalSince1970: 0)
            return s
        }
        let shown = SessionPresenter.display([session("a", .done), session("b", .tool_running), session("c", .waiting_input)],
                                             config: .default, now: Date())
        XCTAssertEqual(shown.map(\.state), [.waiting_input, .tool_running, .idle])
    }

    func testPillsFit() {
        let widths = TouchBarController.fit([260, 260, 80, 160], quiet: [false, false, true, true], into: 600, spacing: 6)
        XCTAssertLessThanOrEqual(widths.reduce(0, +) + 18, 600)
        XCTAssertEqual(widths[2...], [80, 100], "quiet pills shrink first, small ones are left alone")
        XCTAssertGreaterThan(widths[0], 200)
        XCTAssertEqual(TouchBarController.fit(Array(repeating: 200, count: 12), quiet: Array(repeating: false, count: 12),
                                              into: 600, spacing: 6).max(), 100, "too many: scroll")
    }

    func testUsageKeepsTheFreshestFigure() throws {
        let now = Date().timeIntervalSince1970.rounded()
        func report(_ used: Double, resets: Double) throws -> Usage {
            try run("claude-statusline.sh", [], ["rate_limits": ["five_hour": ["used_percentage": used, "resets_at": now + resets]]])
            let data = try Data(contentsOf: dir.appendingPathComponent("hooks/usage.json"))
            return Usage(json: try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any]))
        }
        XCTAssertEqual(try report(42, resets: 900).fiveHour?.used, 0.42)
        XCTAssertEqual(try report(30, resets: 900).fiveHour?.used, 0.42, "old figure from a quiet session")
        XCTAssertEqual(try report(2, resets: 18000).fiveHour?.used, 0.02, "new window")
        XCTAssertEqual(try report(42, resets: 900).fiveHour?.used, 0.02, "previous window")
        XCTAssertTrue(Usage(json: ["five_hour": ["used_percentage": 50.0, "resets_at": now - 1]]).isEmpty, "expired")
        XCTAssertTrue(load().isEmpty, "usage.json is not a session")
    }

    func testMascotMood() {
        func mood(_ states: SessionState...) -> Mascot.Mood {
            Mascot.mood(for: states.map { ClaudeSession(id: "a", state: $0, pid: 1) })
        }
        XCTAssertEqual(mood(.idle, .idle), .asleep)
        XCTAssertEqual(mood(.idle, .done), .strolling)
        XCTAssertEqual(mood(.done, .thinking), .working)
        XCTAssertEqual(mood(.thinking, .waiting_input), .alert)
    }

    func testProcessLookup() {
        XCTAssertNil(WindowFocuser.terminalApp(of: 1))
    }
}
