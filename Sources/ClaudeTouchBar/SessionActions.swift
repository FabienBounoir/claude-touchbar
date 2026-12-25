import AppKit

/// What a long press on a pill offers for that session.
final class SessionActions: NSStackView {
    let session: ClaudeSession
    private let close: () -> Void

    private static let editor = ["com.microsoft.VSCode", "com.todesktop.230313mzl4w4u92", "dev.zed.Zed"]
        .lazy.compactMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }.first

    init(session: ClaudeSession, close: @escaping () -> Void) {
        self.session = session
        self.close = close
        super.init(frame: .zero)
        spacing = 8
        let name = NSTextField(labelWithString: session.folder)
        name.font = .systemFont(ofSize: 14, weight: .semibold)
        name.textColor = .white
        name.lineBreakMode = .byTruncatingTail
        name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        addArrangedSubview(button("", "chevron.left", #selector(back)))
        addArrangedSubview(name)
        addArrangedSubview(button("Finder", "folder", #selector(openFinder)))
        if Self.editor != nil {
            addArrangedSubview(button("Éditeur", "chevron.left.forwardslash.chevron.right", #selector(openEditor)))
        }
        if WindowFocuser.canInterrupt(session) {
            let stop = button("Interrompre", "stop.fill", #selector(interrupt))
            stop.bezelColor = .systemRed
            addArrangedSubview(stop)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func button(_ title: String, _ symbol: String, _ action: Selector) -> NSButton {
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: title.isEmpty ? "Retour" : title)!
        let button = NSButton(title: title, image: image, target: self, action: action)
        button.imagePosition = title.isEmpty ? .imageOnly : .imageLeading
        return button
    }

    private var folder: URL { URL(fileURLWithPath: session.cwd) }

    @objc private func back() { close() }

    @objc private func openFinder() {
        NSWorkspace.shared.open(folder)
        close()
    }

    @objc private func openEditor() {
        if let editor = Self.editor {
            NSWorkspace.shared.open([folder], withApplicationAt: editor, configuration: NSWorkspace.OpenConfiguration())
        }
        close()
    }

    @objc private func interrupt() {
        WindowFocuser.interrupt(session: session)
        close()
    }
}
