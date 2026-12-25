import AppKit
import ServiceManagement

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let configStore = ConfigStore()
    private let monitor = SessionMonitor()
    private var touchBar: TouchBarController!
    private var statusBar: StatusBarItem!
    private lazy var preferences = PreferencesWindowController(store: configStore)

    private var sessions: [ClaudeSession] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        configStore.start()
        touchBar = TouchBarController(config: configStore.config)
        statusBar = StatusBarItem(configStore: configStore)

        statusBar.onOpenPreferences = { [weak self] in self?.preferences.show() }
        statusBar.onShowTouchBar = { [weak self] in self?.touchBar.show() }
        configStore.onChange = { [weak self] config in
            self?.touchBar.apply(config: config)
            self?.preferences.refresh(config)
            self?.refreshUI()
        }
        monitor.onSessionsChanged = { [weak self] sessions in
            self?.sessions = sessions
            self?.refreshUI()
        }
        monitor.start()

        // Catches what no file change announces: crashed sessions, idle timeout.
        Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            self?.monitor.reload()
            self?.refreshUI()
        }

        // Open at login from the first run on; the menu can turn it off.
        if !UserDefaults.standard.bool(forKey: "loginItemOffered") {
            UserDefaults.standard.set(true, forKey: "loginItemOffered")
            do { try SMAppService.mainApp.register() } catch { NSLog("login item: %@", "\(error)") }
        }
    }

    private func refreshUI() {
        let display = SessionPresenter.display(sessions, config: configStore.config, now: Date())
        touchBar.update(sessions: display, usage: monitor.usage)
        statusBar.update(sessions: display)
    }
}
