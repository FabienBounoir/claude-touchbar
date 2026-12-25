import AppKit
import ServiceManagement

/// Menu-bar presence: a status icon that reflects the aggregate state, plus a
/// menu listing every session (click to focus — handy on Macs without a Touch
/// Bar) and access to Preferences.
final class StatusBarItem: NSObject, NSMenuDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let store: ConfigStore
    private var sessions: [ClaudeSession] = []

    /// Called when the user picks "Préférences…".
    var onOpenPreferences: (() -> Void)?
    /// Called when the user picks "Afficher dans la Touch Bar".
    var onShowTouchBar: (() -> Void)?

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
                let it = NSMenuItem(title: Self.summary(session, icon: icon),
                                    action: #selector(focusSession(_:)), keyEquivalent: "")
                it.target = self
                it.representedObject = session
                menu.addItem(it)
            }
        }

        menu.addItem(.separator())
        let show = NSMenuItem(title: "Afficher dans la Touch Bar", action: #selector(showTouchBar), keyEquivalent: "")
        show.target = self
        menu.addItem(show)
        let login = NSMenuItem(title: "Ouvrir au démarrage", action: #selector(toggleLogin), keyEquivalent: "")
        login.target = self
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(login)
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

    /// "💬  my-project — Question (à toi) · contexte 42 % · Opus 5.6"
    private static func summary(_ session: ClaudeSession, icon: String) -> String {
        let extras = [session.context.map { "contexte \(Int($0 * 100)) %" }, session.modelName]
            .compactMap { $0 }.filter { !$0.isEmpty }
        return (["\(icon)  \(session.folder) — \(session.state.displayName)"] + extras).joined(separator: " · ")
    }

    @objc private func showTouchBar() { onShowTouchBar?() }

    @objc private func toggleLogin() {
        let service = SMAppService.mainApp
        do { try service.status == .enabled ? service.unregister() : service.register() }
        catch { NSAlert(error: error).runModal() }
    }

    @objc private func openPreferences() { onOpenPreferences?() }
}
