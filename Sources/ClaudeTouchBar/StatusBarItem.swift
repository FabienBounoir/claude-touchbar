import AppKit

/// Menu-bar presence: a status icon that reflects the aggregate state, plus a
/// menu listing every session (click to focus — handy on Macs without a Touch
/// Bar) and access to Preferences.
final class StatusBarItem: NSObject, NSMenuDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let store: ConfigStore
    private var sessions: [ClaudeSession] = []

    /// Called when the user picks "Préférences…".
    var onOpenPreferences: (() -> Void)?

    init(configStore: ConfigStore) {
        self.store = configStore
        super.init()
        item.button?.title = "🤖"
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
    }

    /// Update the icon for the current sessions (already display-sorted).
    func update(sessions: [ClaudeSession]) {
        self.sessions = sessions
        let attention = sessions.filter { $0.state.needsAttention }.count
        if attention > 0 {
            item.button?.title = "🔴 \(attention)"
        } else if !sessions.isEmpty {
            item.button?.title = "🤖 \(sessions.count)"
        } else {
            item.button?.title = "🤖"
        }
    }

    // MARK: - Menu (rebuilt on open so it's always current)

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === item.menu else { return }
        menu.removeAllItems()

        let header = NSMenuItem(title: "Claude Touch Bar", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        menu.addItem(.separator())

        if sessions.isEmpty {
            let none = NSMenuItem(title: "Aucune session", action: nil, keyEquivalent: "")
            none.isEnabled = false
            menu.addItem(none)
        } else {
            for session in sessions {
                let style = store.config.style(for: session.state)
                let icon = style.symbol.isEmpty ? style.icon : "•"
                let it = NSMenuItem(title: "\(icon)  \(session.displayName) — \(session.state.displayName)",
                                    action: #selector(focusSession(_:)), keyEquivalent: "")
                it.target = self
                it.representedObject = session
                menu.addItem(it)
            }
        }

        menu.addItem(.separator())
        let prefs = NSMenuItem(title: "Préférences…", action: #selector(openPreferences), keyEquivalent: ",")
        prefs.target = self
        menu.addItem(prefs)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quitter",
                                action: #selector(NSApplication.terminate(_:)),
                                keyEquivalent: "q"))
    }

    @objc private func focusSession(_ sender: NSMenuItem) {
        guard let session = sender.representedObject as? ClaudeSession else { return }
        WindowFocuser.focus(session: session)
    }

    @objc private func openPreferences() { onOpenPreferences?() }
}
