import AltSquareCore
import AppKit

/// Minimal native AppKit window for rebinding snap shortcuts and choosing the Window Throw modifier.
@MainActor
final class ShortcutsWindowController: NSObject, NSWindowDelegate {
    private let shortcutStore: ShortcutStore
    private let onRecordingStateChanged: (Bool) -> Void

    private var window: NSWindow?
    private var recorderButtons: [SnapAction: NSButton] = [:]
    private var throwModifierPopup: NSPopUpButton?
    private var switcherLayoutPopup: NSPopUpButton?
    private var hintLabel: NSTextField?

    private var recordingAction: SnapAction?
    private var keyMonitor: Any?

    init(
        shortcutStore: ShortcutStore,
        onRecordingStateChanged: @escaping (Bool) -> Void
    ) {
        self.shortcutStore = shortcutStore
        self.onRecordingStateChanged = onRecordingStateChanged
        super.init()
    }

    func showWindow() {
        if window == nil {
            buildWindow()
        }
        refreshUI()
        NSApplication.shared.activate()
        window?.center()
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        stopRecording()
    }

    func windowDidResignKey(_ notification: Notification) {
        stopRecording()
    }

    // MARK: - UI Construction

    private func buildWindow() {
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 390, height: 310),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        win.title = "altSquare Shortcuts"
        win.isReleasedWhenClosed = false
        win.delegate = self

        let root = NSStackView()
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 12
        root.edgeInsets = NSEdgeInsets(top: 18, left: 20, bottom: 18, right: 20)
        root.translatesAutoresizingMaskIntoConstraints = false

        let header = NSTextField(labelWithString: "Keyboard Shortcuts")
        header.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        root.addArrangedSubview(header)

        for action in SnapAction.allCases {
            let row = makeShortcutRow(for: action)
            root.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: root.widthAnchor, constant: -40).isActive = true
        }

        let divider = NSBox()
        divider.boxType = .separator
        root.addArrangedSubview(divider)
        divider.widthAnchor.constraint(equalTo: root.widthAnchor, constant: -40).isActive = true

        let throwRow = makeThrowModifierRow()
        root.addArrangedSubview(throwRow)
        throwRow.widthAnchor.constraint(equalTo: root.widthAnchor, constant: -40).isActive = true

        let layoutRow = makeSwitcherLayoutRow()
        root.addArrangedSubview(layoutRow)
        layoutRow.widthAnchor.constraint(equalTo: root.widthAnchor, constant: -40).isActive = true

        let hint = NSTextField(labelWithString: "Click a shortcut, then press a new key combo (Esc to cancel).")
        hint.font = NSFont.systemFont(ofSize: 11)
        hint.textColor = .secondaryLabelColor
        hintLabel = hint
        root.addArrangedSubview(hint)

        let footer = NSStackView()
        footer.orientation = .horizontal
        footer.alignment = .centerY
        footer.spacing = 8

        let resetButton = NSButton(title: "Reset Defaults", target: self, action: #selector(resetDefaults))
        resetButton.bezelStyle = .rounded

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let doneButton = NSButton(title: "Done", target: self, action: #selector(closeWindow))
        doneButton.bezelStyle = .rounded
        doneButton.keyEquivalent = "\r"

        footer.addArrangedSubview(resetButton)
        footer.addArrangedSubview(spacer)
        footer.addArrangedSubview(doneButton)
        root.addArrangedSubview(footer)
        footer.widthAnchor.constraint(equalTo: root.widthAnchor, constant: -40).isActive = true

        let container = NSView(frame: win.contentRect(forFrameRect: win.frame))
        container.addSubview(root)
        NSLayoutConstraint.activate([
            root.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            root.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            root.topAnchor.constraint(equalTo: container.topAnchor),
            root.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])

        win.contentView = container
        window = win
    }

    private func makeShortcutRow(for action: SnapAction) -> NSView {
        let row = NSStackView()
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 12

        let label = NSTextField(labelWithString: action.displayName)
        label.font = NSFont.systemFont(ofSize: 13)
        label.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let button = NSButton(title: "", target: self, action: #selector(recorderButtonClicked(_:)))
        button.bezelStyle = .rounded
        button.identifier = NSUserInterfaceItemIdentifier(action.rawValue)
        button.widthAnchor.constraint(greaterThanOrEqualToConstant: 132).isActive = true

        recorderButtons[action] = button

        row.addArrangedSubview(label)
        row.addArrangedSubview(button)
        return row
    }

    private func makeThrowModifierRow() -> NSView {
        let row = NSStackView()
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 12

        let label = NSTextField(labelWithString: "Window Throw (+ Drag)")
        label.font = NSFont.systemFont(ofSize: 13)
        label.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let popup = NSPopUpButton(frame: .zero, pullsDown: false)
        for preset in ThrowModifierPreset.allCases {
            popup.addItem(withTitle: preset.displayName)
            popup.lastItem?.representedObject = preset.rawValue
        }
        popup.target = self
        popup.action = #selector(throwModifierChanged(_:))
        popup.widthAnchor.constraint(greaterThanOrEqualToConstant: 160).isActive = true
        throwModifierPopup = popup

        row.addArrangedSubview(label)
        row.addArrangedSubview(popup)
        return row
    }

    private func makeSwitcherLayoutRow() -> NSView {
        let row = NSStackView()
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 12

        let label = NSTextField(labelWithString: "Switcher HUD Layout")
        label.font = NSFont.systemFont(ofSize: 13)
        label.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let popup = NSPopUpButton(frame: .zero, pullsDown: false)
        for layout in SwitcherLayout.allCases {
            popup.addItem(withTitle: layout.displayName)
            popup.lastItem?.representedObject = layout.rawValue
        }
        popup.target = self
        popup.action = #selector(switcherLayoutChanged(_:))
        popup.widthAnchor.constraint(greaterThanOrEqualToConstant: 160).isActive = true
        switcherLayoutPopup = popup

        row.addArrangedSubview(label)
        row.addArrangedSubview(popup)
        return row
    }

    // MARK: - Recording Logic

    private func refreshUI() {
        for action in SnapAction.allCases {
            guard let button = recorderButtons[action] else { continue }
            if recordingAction == action {
                button.title = "Press shortcut…"
                button.contentTintColor = .controlAccentColor
            } else {
                let text = shortcutStore.bindings.shortcut(for: action)?.displayString ?? "Unassigned"
                button.title = text
                button.contentTintColor = nil
            }
        }

        if let popup = throwModifierPopup {
            let currentRaw = shortcutStore.bindings.throwModifier.rawValue
            if let index = ThrowModifierPreset.allCases.firstIndex(where: { $0.rawValue == currentRaw }) {
                popup.selectItem(at: index)
            }
        }

        if let popup = switcherLayoutPopup {
            let currentRaw = shortcutStore.bindings.switcherLayout.rawValue
            if let index = SwitcherLayout.allCases.firstIndex(where: { $0.rawValue == currentRaw }) {
                popup.selectItem(at: index)
            }
        }
    }

    private func startRecording(for action: SnapAction) {
        stopRecording()
        recordingAction = action
        onRecordingStateChanged(true)
        hintLabel?.stringValue = "Press a modifier + key for \(action.displayName) (Esc to cancel, Delete to clear)."
        refreshUI()

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            return self.handleRecordedKeyEvent(event)
        }
    }

    private func stopRecording() {
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
        let wasRecording = recordingAction != nil
        recordingAction = nil
        if wasRecording {
            onRecordingStateChanged(false)
        }
        hintLabel?.stringValue = "Click a shortcut, then press a new key combo (Esc to cancel)."
        refreshUI()
    }

    private func handleRecordedKeyEvent(_ event: NSEvent) -> NSEvent? {
        guard let action = recordingAction else { return event }

        let modifiers = ModifierFlags(nsEventFlags: event.modifierFlags)
        let keyCode = event.keyCode

        // Esc with no modifiers cancels recording.
        if keyCode == 53 && modifiers.isEmpty {
            stopRecording()
            return nil
        }

        // Delete / Backspace with no modifiers clears the binding.
        if keyCode == 51 && modifiers.isEmpty {
            shortcutStore.setShortcut(nil, for: action)
            stopRecording()
            return nil
        }

        // Require at least one modifier key so normal typing is never hijacked.
        guard !modifiers.isEmpty else {
            hintLabel?.stringValue = "Include at least one modifier key (⌘, ⌥, ⌃, or ⇧)."
            NSSound.beep()
            return nil
        }

        let shortcut = KeyShortcut(keyCode: keyCode, modifiers: modifiers)
        shortcutStore.setShortcut(shortcut, for: action)
        stopRecording()
        return nil
    }

    // MARK: - Actions

    @objc private func recorderButtonClicked(_ sender: NSButton) {
        guard let raw = sender.identifier?.rawValue,
              let action = SnapAction(rawValue: raw)
        else {
            return
        }

        if recordingAction == action {
            stopRecording()
        } else {
            startRecording(for: action)
        }
    }

    @objc private func throwModifierChanged(_ sender: NSPopUpButton) {
        guard let raw = sender.selectedItem?.representedObject as? String,
              let preset = ThrowModifierPreset(rawValue: raw)
        else {
            return
        }
        shortcutStore.setThrowModifier(preset)
        refreshUI()
    }

    @objc private func switcherLayoutChanged(_ sender: NSPopUpButton) {
        guard let raw = sender.selectedItem?.representedObject as? String,
              let layout = SwitcherLayout(rawValue: raw)
        else {
            return
        }
        shortcutStore.setSwitcherLayout(layout)
        refreshUI()
    }

    @objc private func resetDefaults() {
        stopRecording()
        shortcutStore.resetToDefaults()
        refreshUI()
    }

    @objc private func closeWindow() {
        stopRecording()
        window?.close()
    }
}
