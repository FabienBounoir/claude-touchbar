import Foundation

/// Watches /tmp/claude-sessions/ with FSEvents and keeps an in-memory view of
/// every live Claude Code session.
final class SessionMonitor {
    private let sessionDir = "/tmp/claude-sessions"
    private var stream: FSEventStreamRef?
    private var sessions: [String: ClaudeSession] = [:]

    /// Called on the main thread whenever the set of sessions changes.
    var onSessionsChanged: (([ClaudeSession]) -> Void)?

    func start() {
        try? FileManager.default.createDirectory(
            atPath: sessionDir, withIntermediateDirectories: true)

        reload()

        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil, release: nil, copyDescription: nil)

        let callback: FSEventStreamCallback = { _, info, _, _, _, _ in
            guard let info = info else { return }
            let monitor = Unmanaged<SessionMonitor>.fromOpaque(info).takeUnretainedValue()
            monitor.reload()
        }

        stream = FSEventStreamCreate(
            kCFAllocatorDefault,
            callback,
            &context,
            [sessionDir] as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            0.2,
            FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents))

        guard let stream = stream else { return }
        FSEventStreamScheduleWithRunLoop(stream, CFRunLoopGetMain(),
                                         CFRunLoopMode.defaultMode.rawValue)
        FSEventStreamStart(stream)
    }

    /// Re-read every session file from disk.
    func reload() {
        guard let files = try? FileManager.default.contentsOfDirectory(atPath: sessionDir)
        else { return }

        var next: [String: ClaudeSession] = [:]

        for file in files where file.hasSuffix(".json") {
            let path = "\(sessionDir)/\(file)"
            guard
                let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
                let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                let sid = json["session_id"] as? String
            else { continue }

            let terminalPID = json["terminal_pid"] as? Int ?? 0

            // Drop stale sessions whose terminal process is gone (e.g. Claude
            // crashed without firing SessionEnd, or the terminal was killed).
            if terminalPID > 0, !processIsAlive(pid_t(terminalPID)) {
                try? FileManager.default.removeItem(atPath: path)
                continue
            }

            let session = ClaudeSession(
                id: sid,
                state: SessionState(rawValue: json["state"] as? String ?? "") ?? .idle,
                task: json["task"] as? String ?? "",
                terminalApp: json["terminal_app"] as? String ?? "",
                terminalPID: terminalPID,
                windowID: UInt32(json["window_id"] as? Int ?? 0),
                tty: json["tty"] as? String ?? "",
                termProgram: json["term_program"] as? String ?? "",
                cwd: json["cwd"] as? String ?? "",
                lastUpdate: Date(timeIntervalSince1970: json["last_update"] as? Double ?? 0))

            next[sid] = session
        }

        // Skip the notify if nothing actually changed (avoids Touch Bar churn).
        if sessionsEqual(sessions, next) { return }
        sessions = next

        let sorted = Array(next.values).sorted { $0.lastUpdate > $1.lastUpdate }
        onSessionsChanged?(sorted)
    }

    private func processIsAlive(_ pid: pid_t) -> Bool {
        // kill(pid, 0) returns 0 if the process exists (EPERM also means it
        // exists but isn't ours, which still counts as alive).
        return kill(pid, 0) == 0 || errno == EPERM
    }

    private func sessionsEqual(_ a: [String: ClaudeSession], _ b: [String: ClaudeSession]) -> Bool {
        guard a.count == b.count else { return false }
        for (key, lhs) in a {
            guard let rhs = b[key] else { return false }
            if lhs.state != rhs.state || lhs.task != rhs.task ||
               lhs.displayName != rhs.displayName { return false }
        }
        return true
    }
}
