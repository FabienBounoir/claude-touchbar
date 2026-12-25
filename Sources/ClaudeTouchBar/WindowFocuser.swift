import AppKit

/// Brings back the terminal tab a session lives in.
enum WindowFocuser {

    /// Everything is derived from the claude process at tap time, so it stays
    /// right whatever window was in front when the session started.
    /// `then` runs only once the exact tab is known to be in front.
    static func focus(session: ClaudeSession, then: ((NSRunningApplication) -> Void)? = nil) {
        guard let terminal = terminalApp(of: session.pid) else {
            NSLog("focus: no app owns pid %d", session.pid)
            NSSound.beep()
            return
        }
        DispatchQueue.global(qos: .userInitiated).async {
            if let script = tabScripts[terminal.bundleIdentifier ?? ""], let tty = tty(of: session.pid),
               runAppleScript(script, arg: tty) {
                if let then { DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { then(terminal) } }
                return
            }
            // Other terminals and editors: bring the app forward.
            guard let url = terminal.bundleURL else { return }
            let options = NSWorkspace.OpenConfiguration()
            options.activates = true
            NSWorkspace.shared.openApplication(at: url, configuration: options)
        }
    }

    /// Whether `interrupt` can work: it needs to select the exact tab.
    static func canInterrupt(_ session: ClaudeSession) -> Bool {
        session.state.isWorking && tabScripts[terminalApp(of: session.pid)?.bundleIdentifier ?? ""] != nil
    }

    /// Press Esc in the session's tab, as the user would. Signals are no use
    /// here: SIGINT makes Claude Code quit altogether.
    static func interrupt(session: ClaudeSession) {
        // First time: macOS asks for the Accessibility permission.
        guard CGPreflightPostEventAccess() || CGRequestPostEventAccess() else { return }
        focus(session: session) { terminal in
            guard terminal.isActive else { return }
            for down in [true, false] {
                CGEvent(keyboardEventSource: nil, virtualKey: 53, keyDown: down)?
                    .postToPid(terminal.processIdentifier)
            }
        }
    }

    // MARK: - Process tree

    private static func kinfo(_ pid: pid_t) -> kinfo_proc? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        return sysctl(&mib, 4, &info, &size, nil, 0) == 0 && size > 0 ? info : nil
    }

    static func tty(of pid: pid_t) -> String? {
        guard let device = kinfo(pid)?.kp_eproc.e_tdev, device != -1,
              let name = devname(device, S_IFCHR) else { return nil }
        return "/dev/" + String(cString: name)
    }

    /// First ancestor that is a regular app: claude → shell → login → Terminal.
    static func terminalApp(of pid: pid_t) -> NSRunningApplication? {
        var current = pid
        while current > 1 {
            if let app = NSRunningApplication(processIdentifier: current),
               app.activationPolicy == .regular { return app }
            guard let parent = kinfo(current)?.kp_eproc.e_ppid else { return nil }
            current = parent
        }
        return nil
    }

    // MARK: - Tab selection via AppleScript

    private static let tabScripts = [
        "com.apple.Terminal": """
        on run argv
          tell application "Terminal"
            repeat with w in windows
              repeat with t in tabs of w
                if (tty of t) is (item 1 of argv) then
                  set selected of t to true
                  try
                    if miniaturized of w then set miniaturized of w to false
                  end try
                  try
                    set frontmost of w to true
                  end try
                  activate
                  return
                end if
              end repeat
            end repeat
          end tell
          error "tab not found"
        end run
        """,
        "com.googlecode.iterm2": """
        on run argv
          tell application "iTerm2"
            repeat with w in windows
              repeat with t in tabs of w
                repeat with s in sessions of t
                  if (tty of s) is (item 1 of argv) then
                    try
                      if miniaturized of w then set miniaturized of w to false
                    end try
                    tell w to select
                    tell t to select
                    tell s to select
                    activate
                    return
                  end if
                end repeat
              end repeat
            end repeat
          end tell
          error "session not found"
        end run
        """,
    ]

    private static func runAppleScript(_ source: String, arg: String) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", source, arg]
        let stderr = Pipe()
        process.standardOutput = FileHandle.nullDevice
        process.standardError = stderr
        do { try process.run() } catch { return false }
        let message = String(decoding: stderr.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        if process.terminationStatus != 0 { NSLog("focus: %@", message) }
        return process.terminationStatus == 0
    }
}
