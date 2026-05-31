import AppKit
import ApplicationServices

// Private but long-stable API: maps an AXUIElement window to its CGWindowID.
@_silgen_name("_AXUIElementGetWindow")
func _AXUIElementGetWindow(_ element: AXUIElement,
                           _ identifier: UnsafeMutablePointer<CGWindowID>) -> AXError

enum WindowFocuser {

    /// Debug log — `tail -f /tmp/claude-touchbar.log` to see what each tap does.
    private static let logPath = "/tmp/claude-touchbar.log"
    private static func log(_ message: String) {
        let stamp = ISO8601DateFormatter().string(from: Date())
        guard let data = "[\(stamp)] \(message)\n".data(using: .utf8) else { return }
        if let fh = FileHandle(forWritingAtPath: logPath) {
            fh.seekToEndOfFile(); fh.write(data); fh.closeFile()
        } else {
            try? data.write(to: URL(fileURLWithPath: logPath))
        }
    }

    /// Focus the session. Preference order:
    ///   1. AppleScript selecting the exact *tab* by tty (Terminal / iTerm2)
    ///   2. raise the exact window by CGWindowID (Accessibility), un-minimizing
    ///   3. bring the terminal app to the front
    static func focus(session: ClaudeSession) {
        log("tap id=\(session.id.prefix(8)) tty=\(session.tty.isEmpty ? "<none>" : session.tty) " +
            "term=\(session.termProgram) win=\(session.windowID) pid=\(session.terminalPID) " +
            "axTrusted=\(AXIsProcessTrusted())")

        DispatchQueue.global(qos: .userInitiated).async {
            if !session.tty.isEmpty, let script = tabScript(for: session.termProgram) {
                let (ok, err) = runAppleScript(script, arg: session.tty)
                log("applescript ok=\(ok)\(err.isEmpty ? "" : " err=\(err)")")
                if ok { return }
            } else {
                log("applescript skipped (tty empty or unsupported terminal)")
            }
            DispatchQueue.main.async { focusWindowOrApp(session) }
        }
    }

    // MARK: - Tab selection via AppleScript

    private static func tabScript(for termProgram: String) -> String? {
        switch termProgram {
        case "Apple_Terminal": return terminalScript
        case "iTerm.app":      return itermScript
        default:               return nil
        }
    }

    private static let terminalScript = """
    on run argv
      set targetTTY to item 1 of argv
      tell application "Terminal"
        repeat with w in windows
          repeat with t in tabs of w
            if (tty of t) is targetTTY then
              -- Select first, then best-effort raise. Once selected we always
              -- report success so the caller never runs the fallback (which
              -- would re-show the previously-focused tab).
              set selected of t to true
              try
                if miniaturized of w then set miniaturized of w to false
              end try
              try
                set frontmost of w to true
              end try
              activate
              return "ok"
            end if
          end repeat
        end repeat
      end tell
      error "tab not found"
    end run
    """

    private static let itermScript = """
    on run argv
      set targetTTY to item 1 of argv
      tell application "iTerm2"
        repeat with w in windows
          repeat with t in tabs of w
            repeat with s in sessions of t
              if (tty of s) is targetTTY then
                try
                  if miniaturized of w then set miniaturized of w to false
                end try
                try
                  tell w to select
                end try
                try
                  tell t to select
                end try
                try
                  tell s to select
                end try
                activate
                return "ok"
              end if
            end repeat
          end repeat
        end repeat
      end tell
      error "session not found"
    end run
    """

    /// Returns (success, stderr). Failure -> caller falls back.
    private static func runAppleScript(_ source: String, arg: String) -> (Bool, String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-", arg]   // "-" reads the script from stdin
        let stdin = Pipe()
        let stderr = Pipe()
        process.standardInput = stdin
        process.standardOutput = FileHandle.nullDevice
        process.standardError = stderr
        do {
            try process.run()
            stdin.fileHandleForWriting.write(Data(source.utf8))
            stdin.fileHandleForWriting.closeFile()
            let errData = stderr.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            let err = String(data: errData, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return (process.terminationStatus == 0, err)
        } catch {
            return (false, "\(error)")
        }
    }

    // MARK: - Fallbacks (window then app)

    private static func focusWindowOrApp(_ session: ClaudeSession) {
        if session.windowID != 0, session.terminalPID != 0,
           focusByWindowID(session.windowID, appPID: pid_t(session.terminalPID)) {
            log("focused by windowID \(session.windowID)")
            return
        }
        if session.terminalPID != 0 {
            let ok = NSRunningApplication(processIdentifier: pid_t(session.terminalPID))?
                .activate(options: [.activateIgnoringOtherApps]) ?? false
            log("activated app pid=\(session.terminalPID) ok=\(ok) (window may stay minimized)")
        }
    }

    @discardableResult
    private static func focusByWindowID(_ windowID: UInt32, appPID: pid_t) -> Bool {
        let axApp = AXUIElementCreateApplication(appPID)

        var windowsRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(axApp, kAXWindowsAttribute as CFString, &windowsRef) == .success,
              let windows = windowsRef as? [AXUIElement]
        else {
            log("AX windows unavailable (Accessibility not granted?)")
            return false
        }

        for window in windows {
            var wid: CGWindowID = 0
            guard _AXUIElementGetWindow(window, &wid) == .success, wid == windowID else { continue }

            AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
            AXUIElementSetAttributeValue(window, kAXMainAttribute as CFString, kCFBooleanTrue)
            AXUIElementPerformAction(window, kAXRaiseAction as CFString)
            NSRunningApplication(processIdentifier: appPID)?
                .activate(options: [.activateIgnoringOtherApps])
            return true
        }
        return false
    }
}
