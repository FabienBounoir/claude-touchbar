import AppKit

// Entry point. `.accessory` makes this a background agent: no Dock icon, no
// menu bar app menu — just our status item and the Touch Bar.
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
