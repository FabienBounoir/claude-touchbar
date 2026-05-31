import AppKit
import ApplicationServices

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var monitor: SessionMonitor!
    private var touchBar: TouchBarController!
    private var statusBar: StatusBarItem!
    private var configStore: ConfigStore!
    private var preferences: PreferencesWindowController!

    private var rawSessions: [ClaudeSession] = []
    private var refreshTimer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Prompt for Accessibility permission (needed to focus terminal windows).
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)

        configStore = ConfigStore()
        configStore.start()

        statusBar = StatusBarItem(configStore: configStore)
        touchBar = TouchBarController(config: configStore.config)
        preferences = PreferencesWindowController(store: configStore)
        monitor = SessionMonitor()

        statusBar.onOpenPreferences = { [weak self] in self?.preferences.show() }

        configStore.onChange = { [weak self] config in
            self?.touchBar.apply(config: config)
            self?.preferences.refresh(config)
            self?.refreshUI()
        }

        monitor.onSessionsChanged = { [weak self] sessions in
            DispatchQueue.main.async {
                self?.rawSessions = sessions
                self?.refreshUI()
            }
        }

        // Re-evaluate periodically so idle-timeout and re-sorting happen even
        // when no session file changes.
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            self?.refreshUI()
        }

        refreshUI()
        monitor.start()
    }

    /// Apply the idle timeout + sort, then push to the Touch Bar and menu bar.
    private func refreshUI() {
        let display = SessionPresenter.display(rawSessions, config: configStore.config, now: Date())
        touchBar.update(sessions: display)
        statusBar.update(sessions: display)
    }
}
