// get-frontmost-window-info
//
// Prints JSON describing the frontmost on-screen window:
//   {"app":"iTerm2","pid":45228,"windowID":8472}
//
// Uses NSWorkspace (frontmost app) + CGWindowList (its frontmost normal
// window). Neither requires Accessibility or Screen Recording permission,
// because we only read window *numbers*, owner pids and layers — not titles
// or pixels. Only the Touch Bar app itself needs Accessibility (to focus).

import AppKit
import CoreGraphics

func emit(_ dict: [String: Any]) -> Never {
    if let data = try? JSONSerialization.data(withJSONObject: dict),
       let str = String(data: data, encoding: .utf8) {
        print(str)
    } else {
        print("{}")
    }
    exit(0)
}

guard let front = NSWorkspace.shared.frontmostApplication else { emit([:]) }

let pid = front.processIdentifier
let appName = front.localizedName ?? "Terminal"

// On-screen windows come back ordered front-to-back, so the first normal-layer
// window owned by the frontmost app is its frontmost window.
var windowID: CGWindowID = 0
let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
if let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] {
    for win in list {
        guard let owner = win[kCGWindowOwnerPID as String] as? pid_t, owner == pid else { continue }
        let layer = win[kCGWindowLayer as String] as? Int ?? -1
        guard layer == 0 else { continue }   // 0 == normal window layer
        if let number = win[kCGWindowNumber as String] as? CGWindowID {
            windowID = number
            break
        }
    }
}

emit(["app": appName, "pid": Int(pid), "windowID": Int(windowID)])
