import AppKit

/// A native Preferences window to configure every state's icon, SF Symbol,
/// colour and blink, plus the global blink settings. Edits apply live (written
/// to the config file, which the app hot-reloads).
final class PreferencesWindowController: NSWindowController, NSWindowDelegate, NSTextFieldDelegate {

    private let store: ConfigStore

    private enum Field { case icon, symbol, color, blink }
    private var controlInfo: [ObjectIdentifier: (state: SessionState, field: Field)] = [:]
    private var emojiPickerState: [ObjectIdentifier: SessionState] = [:]
    private var applyingFromUI = false   // guards against refresh feedback while editing

    // Global controls
    private var blinkSwitch: NSButton!
    private var intervalSlider: NSSlider!
    private var intervalLabel: NSTextField!
    private var dimSlider: NSSlider!
    private var baseSlider: NSSlider!
    private var compactSwitch: NSButton!
    private var fullWidthSwitch: NSButton!
    private var mascotSwitch: NSButton!
    private var sortPopup: NSPopUpButton!
    private var idleSlider: NSSlider!
    private var idleLabel: NSTextField!

    private let sortModes: [SessionSort] = [.attention, .recent, .name]

    // Per-state controls (for refresh)
    private var iconFields: [SessionState: NSTextField] = [:]
    private var symbolFields: [SessionState: NSTextField] = [:]
    private var colorWells: [SessionState: NSColorWell] = [:]
    private var blinkChecks: [SessionState: NSButton] = [:]

    init(store: ConfigStore) {
        self.store = store
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 750),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered, defer: false)
        window.title = "Préférences — Claude Touch Bar"
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self
        window.contentView = buildContent()
        refresh(store.config)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func show() {
        NSApp.activate(ignoringOtherApps: true)
        if !(window?.isVisible ?? false) { window?.center() }
        window?.makeKeyAndOrderFront(nil)
    }

    /// Reflect external/programmatic config changes in the controls.
    func refresh(_ cfg: Config) {
        if applyingFromUI { return }   // don't fight the control the user is editing
        blinkSwitch?.state = cfg.blinkEnabled ? .on : .off
        intervalSlider?.doubleValue = cfg.blinkInterval
        intervalLabel?.stringValue = String(format: "%.2f s", cfg.blinkInterval)
        dimSlider?.doubleValue = Double(cfg.blinkDimAlpha)
        baseSlider?.doubleValue = Double(cfg.baseAlpha)
        compactSwitch?.state = cfg.compact ? .on : .off
        fullWidthSwitch?.state = cfg.fullWidth ? .on : .off
        mascotSwitch?.state = cfg.mascot ? .on : .off
        sortPopup?.selectItem(at: sortModes.firstIndex(of: cfg.sort) ?? 0)
        idleSlider?.doubleValue = cfg.idleAfterSeconds
        idleLabel?.stringValue = idleText(cfg.idleAfterSeconds)
        for state in SessionState.allCases {
            let s = cfg.style(for: state)
            iconFields[state]?.stringValue = s.icon
            symbolFields[state]?.stringValue = s.symbol
            colorWells[state]?.color = s.color
            blinkChecks[state]?.state = s.blink ? .on : .off
        }
    }

    // MARK: - Build UI

    private func buildContent() -> NSView {
        let root = NSStackView()
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 14
        root.edgeInsets = NSEdgeInsets(top: 18, left: 20, bottom: 18, right: 20)
        root.translatesAutoresizingMaskIntoConstraints = false

        root.addArrangedSubview(sectionTitle("Général"))
        root.addArrangedSubview(globalControls())
        root.addArrangedSubview(separator())
        root.addArrangedSubview(sectionTitle("États"))
        root.addArrangedSubview(statesGrid())
        root.addArrangedSubview(separator())
        root.addArrangedSubview(footer())

        let container = NSView()
        container.addSubview(root)
        NSLayoutConstraint.activate([
            root.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            root.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            root.topAnchor.constraint(equalTo: container.topAnchor),
            root.bottomAnchor.constraint(lessThanOrEqualTo: container.bottomAnchor),
        ])
        return container
    }

    private func globalControls() -> NSView {
        blinkSwitch = NSButton(checkboxWithTitle: "Faire clignoter les alertes",
                               target: self, action: #selector(blinkToggled))

        intervalSlider = NSSlider(value: 0.6, minValue: 0.2, maxValue: 2.0,
                                  target: self, action: #selector(intervalChanged))
        intervalSlider.widthAnchor.constraint(equalToConstant: 200).isActive = true
        intervalLabel = NSTextField(labelWithString: "0.60 s")
        intervalLabel.widthAnchor.constraint(equalToConstant: 50).isActive = true

        dimSlider = NSSlider(value: 0.12, minValue: 0, maxValue: 1,
                             target: self, action: #selector(dimChanged))
        dimSlider.widthAnchor.constraint(equalToConstant: 200).isActive = true

        baseSlider = NSSlider(value: 0.35, minValue: 0, maxValue: 1,
                              target: self, action: #selector(baseChanged))
        baseSlider.widthAnchor.constraint(equalToConstant: 200).isActive = true

        compactSwitch = NSButton(checkboxWithTitle: "Mode compact (icône seule)",
                                 target: self, action: #selector(compactToggled))
        fullWidthSwitch = NSButton(checkboxWithTitle: "Pleine largeur (masque luminosité et volume)",
                                   target: self, action: #selector(fullWidthToggled))
        mascotSwitch = NSButton(checkboxWithTitle: "Mascotte", target: self, action: #selector(mascotToggled))

        sortPopup = NSPopUpButton(frame: .zero, pullsDown: false)
        sortPopup.addItems(withTitles: ["Attention d'abord", "Plus récent", "Nom"])
        sortPopup.target = self
        sortPopup.action = #selector(sortChanged)

        idleSlider = NSSlider(value: 600, minValue: 0, maxValue: 1800,
                              target: self, action: #selector(idleChanged))
        idleSlider.widthAnchor.constraint(equalToConstant: 200).isActive = true
        idleLabel = NSTextField(labelWithString: "")
        idleLabel.widthAnchor.constraint(equalToConstant: 70).isActive = true

        let grid = NSGridView(numberOfColumns: 2, rows: 0)
        grid.rowSpacing = 8
        grid.columnSpacing = 12
        grid.addRow(with: [NSGridCell.emptyContentView, blinkSwitch])
        grid.addRow(with: [rightLabel("Vitesse"), hstack([intervalSlider, intervalLabel])])
        grid.addRow(with: [rightLabel("Intensité (creux)"), dimSlider])
        grid.addRow(with: [rightLabel("Intensité (normale)"), baseSlider])
        grid.addRow(with: [NSGridCell.emptyContentView, compactSwitch])
        grid.addRow(with: [NSGridCell.emptyContentView, fullWidthSwitch])
        grid.addRow(with: [NSGridCell.emptyContentView, mascotSwitch])
        grid.addRow(with: [rightLabel("Tri"), sortPopup])
        grid.addRow(with: [rightLabel("Inactif après"), hstack([idleSlider, idleLabel])])
        grid.column(at: 0).xPlacement = .trailing
        return grid
    }

    private func statesGrid() -> NSView {
        let grid = NSGridView(numberOfColumns: 5, rows: 0)
        grid.rowSpacing = 8
        grid.columnSpacing = 12

        let headers = ["État", "Emoji", "Symbole SF", "Couleur", "Clignote"].map {
            columnHeader($0)
        }
        grid.addRow(with: headers)

        for state in SessionState.allCases {
            let name = NSTextField(labelWithString: state.displayName)

            let icon = NSTextField(string: "")
            icon.widthAnchor.constraint(equalToConstant: 44).isActive = true
            icon.alignment = .center
            icon.delegate = self                       // live save while typing/picking
            register(icon, state: state, field: .icon)

            let picker = NSButton(title: "😀", target: self, action: #selector(pickEmoji))
            picker.bezelStyle = .rounded
            picker.setButtonType(.momentaryPushIn)
            picker.toolTip = "Choisir un emoji… (« \(SessionPill.spark) » = l'étoile animée de Claude)"
            picker.widthAnchor.constraint(equalToConstant: 34).isActive = true
            emojiPickerState[ObjectIdentifier(picker)] = state

            let symbol = NSTextField(string: "")
            symbol.placeholderString = "ex. bell.fill"
            symbol.widthAnchor.constraint(equalToConstant: 140).isActive = true
            symbol.delegate = self
            register(symbol, state: state, field: .symbol)

            let well = NSColorWell()
            well.widthAnchor.constraint(equalToConstant: 50).isActive = true
            well.heightAnchor.constraint(equalToConstant: 24).isActive = true
            register(well, state: state, field: .color)

            let blink = NSButton(checkboxWithTitle: "", target: self, action: #selector(controlChanged))
            register(blink, state: state, field: .blink)

            iconFields[state] = icon
            symbolFields[state] = symbol
            colorWells[state] = well
            blinkChecks[state] = blink

            grid.addRow(with: [name, hstack([icon, picker]), symbol, well, blink])
        }
        grid.column(at: 0).xPlacement = .leading
        grid.column(at: 4).xPlacement = .center
        return grid
    }

    private func footer() -> NSView {
        let openButton = NSButton(title: "Ouvrir le fichier…", target: self, action: #selector(openFile))
        let resetButton = NSButton(title: "Réinitialiser", target: self, action: #selector(resetAll))
        return hstack([openButton, resetButton])
    }

    // MARK: - Small builders

    private func register(_ control: NSControl, state: SessionState, field: Field) {
        control.target = self
        control.action = #selector(controlChanged)
        controlInfo[ObjectIdentifier(control)] = (state, field)
    }

    private func sectionTitle(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = .boldSystemFont(ofSize: 13)
        return label
    }

    private func columnHeader(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 11, weight: .semibold)
        label.textColor = .secondaryLabelColor
        return label
    }

    private func rightLabel(_ text: String) -> NSTextField { NSTextField(labelWithString: text) }

    private func hstack(_ views: [NSView]) -> NSStackView {
        let s = NSStackView(views: views)
        s.orientation = .horizontal
        s.spacing = 8
        s.alignment = .centerY
        return s
    }

    private func separator() -> NSView {
        let box = NSBox()
        box.boxType = .separator
        box.translatesAutoresizingMaskIntoConstraints = false
        box.widthAnchor.constraint(equalToConstant: 540).isActive = true
        return box
    }

    // MARK: - Actions

    private func mutate(_ block: (inout Config) -> Void) {
        applyingFromUI = true
        store.update(block)
        applyingFromUI = false
    }

    /// Live-save as the user types or picks an emoji (NSTextFieldDelegate).
    func controlTextDidChange(_ obj: Notification) {
        if let field = obj.object as? NSControl { controlChanged(field) }
    }

    /// Open the native emoji & symbols palette, inserting into this row's field.
    /// Clears the field first so the palette opens cleanly and the new emoji
    /// simply replaces the old one.
    @objc private func pickEmoji(_ sender: NSButton) {
        guard let state = emojiPickerState[ObjectIdentifier(sender)],
              let field = iconFields[state] else { return }
        field.stringValue = ""
        controlChanged(field)                    // persist the cleared icon
        window?.makeFirstResponder(field)
        NSApp.orderFrontCharacterPalette(nil)
    }

    @objc private func controlChanged(_ sender: NSControl) {
        guard let info = controlInfo[ObjectIdentifier(sender)] else { return }
        mutate { cfg in
            var s = cfg.styles[info.state] ?? Config.fallback
            switch info.field {
            case .icon:   s.icon = (sender as? NSTextField)?.stringValue ?? s.icon
            case .symbol: s.symbol = (sender as? NSTextField)?.stringValue ?? s.symbol
            case .color:  s.color = (sender as? NSColorWell)?.color ?? s.color
            case .blink:  s.blink = (sender as? NSButton)?.state == .on
            }
            cfg.styles[info.state] = s
        }
    }

    @objc private func blinkToggled(_ sender: NSButton) {
        mutate { $0.blinkEnabled = sender.state == .on }
    }

    @objc private func intervalChanged(_ sender: NSSlider) {
        intervalLabel.stringValue = String(format: "%.2f s", sender.doubleValue)
        mutate { $0.blinkInterval = sender.doubleValue }
    }

    @objc private func dimChanged(_ sender: NSSlider) {
        mutate { $0.blinkDimAlpha = CGFloat(sender.doubleValue) }
    }

    @objc private func baseChanged(_ sender: NSSlider) {
        mutate { $0.baseAlpha = CGFloat(sender.doubleValue) }
    }

    @objc private func compactToggled(_ sender: NSButton) {
        mutate { $0.compact = sender.state == .on }
    }

    @objc private func fullWidthToggled(_ sender: NSButton) {
        mutate { $0.fullWidth = sender.state == .on }
    }

    @objc private func mascotToggled(_ sender: NSButton) {
        mutate { $0.mascot = sender.state == .on }
    }

    @objc private func sortChanged(_ sender: NSPopUpButton) {
        let mode = sortModes[max(0, sender.indexOfSelectedItem)]
        mutate { $0.sort = mode }
    }

    @objc private func idleChanged(_ sender: NSSlider) {
        let value = (sender.doubleValue / 30).rounded() * 30   // snap to 30 s
        idleLabel.stringValue = idleText(value)
        mutate { $0.idleAfterSeconds = value }
    }

    private func idleText(_ seconds: Double) -> String {
        if seconds <= 0 { return "Jamais" }
        if seconds < 60 { return "\(Int(seconds)) s" }
        return String(format: "%.1f min", seconds / 60)
    }

    @objc private func openFile() { store.openInEditor() }

    @objc private func resetAll() {
        let alert = NSAlert()
        alert.messageText = "Réinitialiser les réglages ?"
        alert.informativeText = "Tous les réglages reviendront à leurs valeurs par défaut."
        alert.addButton(withTitle: "Réinitialiser")
        alert.addButton(withTitle: "Annuler")
        if alert.runModal() == .alertFirstButtonReturn {
            store.resetToDefault()
            refresh(store.config)
        }
    }
}
