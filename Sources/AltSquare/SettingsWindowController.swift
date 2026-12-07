import AltSquareCore
import AppKit

/// Clean, native tabbed Settings window with:
/// - `Screen Layouts` tab: numbered visual wireframes (`1`, `2`, `3`, `4`), click-to-set-active, and Menu Bar toggles
/// - `Shortcuts & Switcher` tab: keybind recorders, Window Throw modifier, and Switcher HUD style
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    enum Tab: Int {
        case layouts = 0
        case shortcuts = 1
    }

    private let shortcutStore: ShortcutStore
    private let onRecordingStateChanged: (Bool) -> Void

    private var window: NSWindow?
    private var segmentedControl: NSSegmentedControl?
    private var contentHost: NSView?
    private var layoutsView: NSView?
    private var shortcutsView: NSView?

    private var layoutRows: [ScreenLayoutPreset: LayoutPresetRowView] = [:]
    private var displayPickerContainer: NSView?
    private var displayPickerControl: NSSegmentedControl?
    private var presetColumnHeaderLabel: NSTextField?
    private var connectedDisplays: [DisplayInfo] = []
    private var selectedDisplayID: String?

    private var recorderButtons: [SnapAction: NSButton] = [:]
    private var throwModifierPopup: NSPopUpButton?
    private var switcherLayoutPopup: NSPopUpButton?
    private var hintLabel: NSTextField?

    private var activeTab: Tab = .layouts
    private var recordingAction: SnapAction?
    private var keyMonitor: Any?

    private static let windowWidth: CGFloat = 500
    private static let layoutsHeightSingleDisplay: CGFloat = 576
    private static let layoutsHeightMultiDisplay: CGFloat = 616
    private static let shortcutsHeight: CGFloat = 356

    init(
        shortcutStore: ShortcutStore,
        onRecordingStateChanged: @escaping (Bool) -> Void
    ) {
        self.shortcutStore = shortcutStore
        self.onRecordingStateChanged = onRecordingStateChanged
        super.init()
    }

    func showWindow(tab: Tab = .layouts) {
        if window == nil {
            buildWindow()
        }
        refreshDisplays()
        selectTab(tab, animated: false)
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

    // MARK: - Window Construction

    private func buildWindow() {
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: Self.windowWidth, height: Self.layoutsHeightSingleDisplay),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        win.title = "altSquare Settings"
        win.isReleasedWhenClosed = false
        win.delegate = self

        let container = NSView(frame: NSRect(x: 0, y: 0, width: Self.windowWidth, height: Self.layoutsHeightSingleDisplay))

        let seg = NSSegmentedControl(
            labels: ["Screen Layouts", "Shortcuts & Switcher"],
            trackingMode: .selectOne,
            target: self,
            action: #selector(tabChanged(_:))
        )
        seg.segmentStyle = .rounded
        seg.selectedSegment = 0
        seg.translatesAutoresizingMaskIntoConstraints = false
        segmentedControl = seg

        let host = NSView()
        host.translatesAutoresizingMaskIntoConstraints = false
        contentHost = host

        let footerDivider = NSBox()
        footerDivider.boxType = .separator
        footerDivider.translatesAutoresizingMaskIntoConstraints = false

        let resetButton = NSButton(title: "Reset Defaults", target: self, action: #selector(resetDefaults))
        resetButton.bezelStyle = .rounded
        resetButton.translatesAutoresizingMaskIntoConstraints = false

        let doneButton = NSButton(title: "Done", target: self, action: #selector(closeWindow))
        doneButton.bezelStyle = .rounded
        doneButton.keyEquivalent = "\r"
        doneButton.translatesAutoresizingMaskIntoConstraints = false

        container.addSubview(seg)
        container.addSubview(host)
        container.addSubview(footerDivider)
        container.addSubview(resetButton)
        container.addSubview(doneButton)

        NSLayoutConstraint.activate([
            seg.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            seg.topAnchor.constraint(equalTo: container.topAnchor, constant: 16),

            host.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 20),
            host.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -20),
            host.topAnchor.constraint(equalTo: seg.bottomAnchor, constant: 14),
            host.bottomAnchor.constraint(equalTo: footerDivider.topAnchor, constant: -14),

            footerDivider.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            footerDivider.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            footerDivider.bottomAnchor.constraint(equalTo: doneButton.topAnchor, constant: -12),

            resetButton.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 20),
            resetButton.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -14),

            doneButton.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -20),
            doneButton.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -14),
        ])

        layoutsView = buildLayoutsTab()
        shortcutsView = buildShortcutsTab()

        win.contentView = container
        window = win
    }

    private func buildLayoutsTab() -> NSView {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false

        let subtitle = NSTextField(wrappingLabelWithString: "Select a display, then click a layout to set its default. Use the toggles to choose which presets appear in the Menu Bar.")
        subtitle.font = NSFont.systemFont(ofSize: 12)
        subtitle.textColor = .secondaryLabelColor
        subtitle.preferredMaxLayoutWidth = Self.windowWidth - 40
        stack.addArrangedSubview(subtitle)
        subtitle.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true

        let pickerContainer = NSView()
        pickerContainer.translatesAutoresizingMaskIntoConstraints = false
        let picker = NSSegmentedControl(labels: ["Display 1"], trackingMode: .selectOne, target: self, action: #selector(displayPickerChanged(_:)))
        picker.segmentStyle = .rounded
        picker.segmentDistribution = .fillEqually
        picker.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        picker.translatesAutoresizingMaskIntoConstraints = false
        pickerContainer.addSubview(picker)
        NSLayoutConstraint.activate([
            picker.leadingAnchor.constraint(equalTo: pickerContainer.leadingAnchor),
            picker.trailingAnchor.constraint(equalTo: pickerContainer.trailingAnchor),
            picker.topAnchor.constraint(equalTo: pickerContainer.topAnchor, constant: 2),
            picker.bottomAnchor.constraint(equalTo: pickerContainer.bottomAnchor, constant: -2),
        ])
        displayPickerContainer = pickerContainer
        displayPickerControl = picker
        stack.addArrangedSubview(pickerContainer)
        pickerContainer.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true

        let columnHeaders = NSView()
        columnHeaders.translatesAutoresizingMaskIntoConstraints = false

        let presetHeader = NSTextField(labelWithString: "DEFAULT LAYOUT")
        presetHeader.font = NSFont.systemFont(ofSize: 10.5, weight: .semibold)
        presetHeader.textColor = .tertiaryLabelColor
        presetHeader.lineBreakMode = .byTruncatingTail
        presetHeader.translatesAutoresizingMaskIntoConstraints = false
        presetColumnHeaderLabel = presetHeader

        let menuBarHeader = NSTextField(labelWithString: "IN MENU BAR")
        menuBarHeader.font = NSFont.systemFont(ofSize: 10.5, weight: .semibold)
        menuBarHeader.textColor = .tertiaryLabelColor
        menuBarHeader.translatesAutoresizingMaskIntoConstraints = false
        menuBarHeader.setContentCompressionResistancePriority(.required, for: .horizontal)

        columnHeaders.addSubview(presetHeader)
        columnHeaders.addSubview(menuBarHeader)
        NSLayoutConstraint.activate([
            presetHeader.leadingAnchor.constraint(equalTo: columnHeaders.leadingAnchor, constant: 4),
            presetHeader.trailingAnchor.constraint(lessThanOrEqualTo: menuBarHeader.leadingAnchor, constant: -12),
            presetHeader.topAnchor.constraint(equalTo: columnHeaders.topAnchor, constant: 4),
            presetHeader.bottomAnchor.constraint(equalTo: columnHeaders.bottomAnchor),

            menuBarHeader.trailingAnchor.constraint(equalTo: columnHeaders.trailingAnchor, constant: -4),
            menuBarHeader.centerYAnchor.constraint(equalTo: presetHeader.centerYAnchor),
        ])
        stack.addArrangedSubview(columnHeaders)
        columnHeaders.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true

        for preset in ScreenLayoutPreset.allCases {
            let row = LayoutPresetRowView(
                preset: preset,
                onActivate: { [weak self] in
                    guard let self else { return }
                    if let displayID = self.selectedDisplayID {
                        self.shortcutStore.setScreenLayout(preset, forDisplayID: displayID)
                    } else {
                        self.shortcutStore.setActiveScreenLayout(preset)
                    }
                    self.refreshUI()
                },
                onToggleEnabled: { [weak self] enabled in
                    self?.shortcutStore.setScreenLayout(preset, enabled: enabled)
                    self?.refreshUI()
                }
            )
            row.translatesAutoresizingMaskIntoConstraints = false
            layoutRows[preset] = row
            stack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }

        let wrapper = NSView()
        wrapper.translatesAutoresizingMaskIntoConstraints = false
        wrapper.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: wrapper.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: wrapper.trailingAnchor),
            stack.topAnchor.constraint(equalTo: wrapper.topAnchor),
        ])
        return wrapper
    }

    private func buildShortcutsTab() -> NSView {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false

        let snapCard = makeGroupedCard(title: "Keyboard Shortcuts") { cardStack in
            for action in SnapAction.allCases {
                let row = makeShortcutRow(for: action)
                cardStack.addArrangedSubview(row)
                row.widthAnchor.constraint(equalTo: cardStack.widthAnchor).isActive = true
            }
        }
        stack.addArrangedSubview(snapCard)
        snapCard.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true

        let prefsCard = makeGroupedCard(title: "Mouse & Switcher") { cardStack in
            let throwRow = makeThrowModifierRow()
            cardStack.addArrangedSubview(throwRow)
            throwRow.widthAnchor.constraint(equalTo: cardStack.widthAnchor).isActive = true

            let layoutRow = makeSwitcherLayoutRow()
            cardStack.addArrangedSubview(layoutRow)
            layoutRow.widthAnchor.constraint(equalTo: cardStack.widthAnchor).isActive = true
        }
        stack.addArrangedSubview(prefsCard)
        prefsCard.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true

        let hint = NSTextField(wrappingLabelWithString: "Click any shortcut, then press a new modifier + key combo (Delete to clear, Esc to cancel).")
        hint.font = NSFont.systemFont(ofSize: 11.5)
        hint.textColor = .secondaryLabelColor
        hint.preferredMaxLayoutWidth = Self.windowWidth - 40
        hintLabel = hint
        stack.addArrangedSubview(hint)
        hint.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true

        let wrapper = NSView()
        wrapper.translatesAutoresizingMaskIntoConstraints = false
        wrapper.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: wrapper.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: wrapper.trailingAnchor),
            stack.topAnchor.constraint(equalTo: wrapper.topAnchor),
        ])
        return wrapper
    }

    private func makeGroupedCard(title: String, populate: (NSStackView) -> Void) -> NSView {
        let outer = NSStackView()
        outer.orientation = .vertical
        outer.alignment = .leading
        outer.spacing = 6
        outer.translatesAutoresizingMaskIntoConstraints = false

        let header = NSTextField(labelWithString: title.uppercased())
        header.font = NSFont.systemFont(ofSize: 10.5, weight: .semibold)
        header.textColor = .tertiaryLabelColor
        outer.addArrangedSubview(header)

        let card = NSView()
        card.wantsLayer = true
        card.layer?.cornerRadius = 10
        card.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.04).cgColor
        card.layer?.borderWidth = 1
        card.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.3).cgColor
        card.translatesAutoresizingMaskIntoConstraints = false

        let inner = NSStackView()
        inner.orientation = .vertical
        inner.alignment = .leading
        inner.spacing = 10
        inner.translatesAutoresizingMaskIntoConstraints = false
        populate(inner)

        card.addSubview(inner)
        NSLayoutConstraint.activate([
            inner.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 14),
            inner.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -14),
            inner.topAnchor.constraint(equalTo: card.topAnchor, constant: 12),
            inner.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -12),
        ])

        outer.addArrangedSubview(card)
        card.widthAnchor.constraint(equalTo: outer.widthAnchor).isActive = true
        return outer
    }

    private func makeShortcutRow(for action: SnapAction) -> NSView {
        let row = NSStackView()
        row.orientation = .horizontal
        row.alignment = .centerY
        row.distribution = .fill
        row.spacing = 12

        let labelText: String
        switch action {
        case .leftHalf: labelText = "Left / Previous Zone"
        case .rightHalf: labelText = "Right / Next Zone"
        case .fullscreen: labelText = "Fullscreen"
        }

        let label = NSTextField(labelWithString: labelText)
        label.font = NSFont.systemFont(ofSize: 13)
        label.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let button = NSButton(title: "", target: self, action: #selector(recorderButtonClicked(_:)))
        button.bezelStyle = .rounded
        button.identifier = NSUserInterfaceItemIdentifier(action.rawValue)
        button.widthAnchor.constraint(equalToConstant: 140).isActive = true

        recorderButtons[action] = button

        row.addArrangedSubview(label)
        row.addArrangedSubview(button)
        return row
    }

    private func makeThrowModifierRow() -> NSView {
        let row = NSStackView()
        row.orientation = .horizontal
        row.alignment = .centerY
        row.distribution = .fill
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
        popup.widthAnchor.constraint(equalToConstant: 170).isActive = true
        throwModifierPopup = popup

        row.addArrangedSubview(label)
        row.addArrangedSubview(popup)
        return row
    }

    private func makeSwitcherLayoutRow() -> NSView {
        let row = NSStackView()
        row.orientation = .horizontal
        row.alignment = .centerY
        row.distribution = .fill
        row.spacing = 12

        let label = NSTextField(labelWithString: "Switcher HUD Style")
        label.font = NSFont.systemFont(ofSize: 13)
        label.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let popup = NSPopUpButton(frame: .zero, pullsDown: false)
        for layout in SwitcherLayout.allCases {
            popup.addItem(withTitle: layout.displayName)
            popup.lastItem?.representedObject = layout.rawValue
        }
        popup.target = self
        popup.action = #selector(switcherLayoutChanged(_:))
        popup.widthAnchor.constraint(equalToConstant: 170).isActive = true
        switcherLayoutPopup = popup

        row.addArrangedSubview(label)
        row.addArrangedSubview(popup)
        return row
    }

    private func selectTab(_ tab: Tab, animated: Bool) {
        stopRecording()
        activeTab = tab
        segmentedControl?.selectedSegment = tab.rawValue

        guard let host = contentHost else { return }
        host.subviews.forEach { $0.removeFromSuperview() }

        let targetView = (tab == .layouts) ? layoutsView : shortcutsView
        guard let view = targetView else { return }
        host.addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            view.topAnchor.constraint(equalTo: host.topAnchor),
            view.bottomAnchor.constraint(equalTo: host.bottomAnchor),
        ])

        if let win = window {
            let layoutsHeight = connectedDisplays.count > 1
                ? Self.layoutsHeightMultiDisplay
                : Self.layoutsHeightSingleDisplay
            let targetContentHeight = (tab == .layouts) ? layoutsHeight : Self.shortcutsHeight
            let targetFrameSize = win.frameRect(
                forContentRect: NSRect(x: 0, y: 0, width: Self.windowWidth, height: targetContentHeight)
            ).size
            var frame = win.frame
            let delta = targetFrameSize.height - frame.size.height
            frame.origin.y -= delta
            frame.size = targetFrameSize
            win.setFrame(frame, display: true, animate: animated)
        }
    }

    private func refreshDisplays() {
        connectedDisplays = DisplayProvider.currentDisplays()
        if let current = selectedDisplayID, connectedDisplays.contains(where: { $0.id == current }) {
            return
        }
        selectedDisplayID = connectedDisplays.first?.id
    }

    // MARK: - Refresh & Shortcut Recording

    private func refreshUI() {
        let bindings = shortcutStore.bindings
        let enabledSet = Set(bindings.enabledScreenLayouts)
        let onlyOneEnabled = enabledSet.count <= 1
        let allWorkspaceZones = DisplayProvider.workspaceZones(for: bindings)

        // Update multi-monitor display picker with live continuous zone ranges (e.g. "Built-in (1)" | "DELL (2–3)").
        let hasMultipleDisplays = connectedDisplays.count > 1
        displayPickerContainer?.isHidden = !hasMultipleDisplays
        if hasMultipleDisplays, let picker = displayPickerControl {
            picker.segmentCount = connectedDisplays.count
            for (idx, display) in connectedDisplays.enumerated() {
                let range = WorkspaceZoneMap.numberRangeLabel(for: display.id, in: allWorkspaceZones)
                let shortName = display.name.isEmpty ? "Display \(idx + 1)" : display.name
                picker.setLabel("\(shortName) (\(range))", forSegment: idx)
            }
            if let selID = selectedDisplayID,
               let selIdx = connectedDisplays.firstIndex(where: { $0.id == selID }) {
                picker.selectedSegment = selIdx
            } else {
                picker.selectedSegment = 0
                selectedDisplayID = connectedDisplays.first?.id
            }
        }

        let currentDisplayLayout = bindings.screenLayout(forDisplayID: selectedDisplayID)
        if hasMultipleDisplays,
           let selID = selectedDisplayID,
           let display = connectedDisplays.first(where: { $0.id == selID }) {
            let name = display.name.isEmpty ? "SELECTED DISPLAY" : display.name.uppercased()
            presetColumnHeaderLabel?.stringValue = "DEFAULT FOR \(name)"
        } else {
            presetColumnHeaderLabel?.stringValue = "DEFAULT LAYOUT"
        }
        let startingZoneNumber: Int
        if let selID = selectedDisplayID,
           let firstZone = WorkspaceZoneMap.zones(on: selID, from: allWorkspaceZones).first {
            startingZoneNumber = firstZone.globalNumber
        } else {
            startingZoneNumber = 1
        }

        for preset in ScreenLayoutPreset.allCases {
            let isEnabled = enabledSet.contains(preset)
            let isActive = (currentDisplayLayout == preset)
            let canDisable = !(isEnabled && onlyOneEnabled)
            layoutRows[preset]?.configure(
                isActive: isActive,
                isEnabled: isEnabled,
                canDisable: canDisable,
                startingZoneNumber: startingZoneNumber
            )
        }

        for action in SnapAction.allCases {
            guard let button = recorderButtons[action] else { continue }
            if recordingAction == action {
                button.title = "Press shortcut…"
                button.contentTintColor = .controlAccentColor
            } else {
                button.title = bindings.shortcut(for: action)?.displayString ?? "Unassigned"
                button.contentTintColor = nil
            }
        }

        if let popup = throwModifierPopup,
           let index = ThrowModifierPreset.allCases.firstIndex(of: bindings.throwModifier) {
            popup.selectItem(at: index)
        }

        if let popup = switcherLayoutPopup,
           let index = SwitcherLayout.allCases.firstIndex(of: bindings.switcherLayout) {
            popup.selectItem(at: index)
        }
    }

    private func startRecording(for action: SnapAction) {
        stopRecording()
        recordingAction = action
        onRecordingStateChanged(true)
        hintLabel?.stringValue = "Press a modifier + key for \(action.displayName) (Delete to clear, Esc to cancel)."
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
        hintLabel?.stringValue = "Click any shortcut, then press a new modifier + key combo (Delete to clear, Esc to cancel)."
        refreshUI()
    }

    private func handleRecordedKeyEvent(_ event: NSEvent) -> NSEvent? {
        guard let action = recordingAction else { return event }

        let modifiers = ModifierFlags(nsEventFlags: event.modifierFlags)
        let keyCode = event.keyCode

        if keyCode == 53 && modifiers.isEmpty {
            stopRecording()
            return nil
        }

        if keyCode == 51 && modifiers.isEmpty {
            shortcutStore.setShortcut(nil, for: action)
            stopRecording()
            return nil
        }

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

    @objc private func tabChanged(_ sender: NSSegmentedControl) {
        let tab = Tab(rawValue: sender.selectedSegment) ?? .layouts
        selectTab(tab, animated: true)
    }

    @objc private func displayPickerChanged(_ sender: NSSegmentedControl) {
        let idx = sender.selectedSegment
        guard connectedDisplays.indices.contains(idx) else { return }
        selectedDisplayID = connectedDisplays[idx].id
        refreshUI()
    }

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

// MARK: - Clickable Layout Preset Card Row & Numbered Wireframe Thumbnail

@MainActor
private final class LayoutPresetRowView: NSView {
    private let onActivate: () -> Void
    private let onToggleEnabled: (Bool) -> Void

    private let radioIndicator = RadioIndicatorView()
    private let wireframeView: LayoutWireframeView
    private let activeBadge = NSView()
    private let activeBadgeLabel = NSTextField(labelWithString: "Default")
    private let toggleSwitch = NSSwitch()

    private var isActiveRow = false
    private var isHovered = false
    private var trackingArea: NSTrackingArea?

    init(
        preset: ScreenLayoutPreset,
        onActivate: @escaping () -> Void,
        onToggleEnabled: @escaping (Bool) -> Void
    ) {
        self.onActivate = onActivate
        self.onToggleEnabled = onToggleEnabled
        self.wireframeView = LayoutWireframeView(preset: preset)
        super.init(frame: .zero)

        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.borderWidth = 1

        radioIndicator.translatesAutoresizingMaskIntoConstraints = false
        wireframeView.translatesAutoresizingMaskIntoConstraints = false

        let nameLabel = NSTextField(labelWithString: preset.displayName)
        nameLabel.font = NSFont.systemFont(ofSize: 13, weight: .medium)
        nameLabel.lineBreakMode = .byTruncatingTail

        let ratioLabel = NSTextField(labelWithString: preset.ratioDescription)
        ratioLabel.font = NSFont.systemFont(ofSize: 11)
        ratioLabel.textColor = .secondaryLabelColor
        ratioLabel.lineBreakMode = .byTruncatingTail

        let textStack = NSStackView(views: [nameLabel, ratioLabel])
        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 2
        textStack.translatesAutoresizingMaskIntoConstraints = false

        activeBadge.wantsLayer = true
        activeBadge.layer?.cornerRadius = 9
        activeBadge.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.2).cgColor
        activeBadge.translatesAutoresizingMaskIntoConstraints = false

        activeBadgeLabel.font = NSFont.systemFont(ofSize: 10.5, weight: .semibold)
        activeBadgeLabel.textColor = .controlAccentColor
        activeBadgeLabel.translatesAutoresizingMaskIntoConstraints = false
        activeBadge.addSubview(activeBadgeLabel)
        NSLayoutConstraint.activate([
            activeBadgeLabel.leadingAnchor.constraint(equalTo: activeBadge.leadingAnchor, constant: 8),
            activeBadgeLabel.trailingAnchor.constraint(equalTo: activeBadge.trailingAnchor, constant: -8),
            activeBadgeLabel.topAnchor.constraint(equalTo: activeBadge.topAnchor, constant: 3),
            activeBadgeLabel.bottomAnchor.constraint(equalTo: activeBadge.bottomAnchor, constant: -3),
        ])

        toggleSwitch.controlSize = .small
        toggleSwitch.target = self
        toggleSwitch.action = #selector(switchToggled)
        toggleSwitch.translatesAutoresizingMaskIntoConstraints = false

        addSubview(radioIndicator)
        addSubview(wireframeView)
        addSubview(textStack)
        addSubview(activeBadge)
        addSubview(toggleSwitch)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 56),

            radioIndicator.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            radioIndicator.centerYAnchor.constraint(equalTo: centerYAnchor),
            radioIndicator.widthAnchor.constraint(equalToConstant: 16),
            radioIndicator.heightAnchor.constraint(equalToConstant: 16),

            wireframeView.leadingAnchor.constraint(equalTo: radioIndicator.trailingAnchor, constant: 10),
            wireframeView.centerYAnchor.constraint(equalTo: centerYAnchor),
            wireframeView.widthAnchor.constraint(equalToConstant: 60),
            wireframeView.heightAnchor.constraint(equalToConstant: 36),

            textStack.leadingAnchor.constraint(equalTo: wireframeView.trailingAnchor, constant: 12),
            textStack.centerYAnchor.constraint(equalTo: centerYAnchor),
            textStack.trailingAnchor.constraint(lessThanOrEqualTo: activeBadge.leadingAnchor, constant: -10),

            toggleSwitch.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            toggleSwitch.centerYAnchor.constraint(equalTo: centerYAnchor),

            activeBadge.trailingAnchor.constraint(equalTo: toggleSwitch.leadingAnchor, constant: -12),
            activeBadge.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        updateCardAppearance()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        updateCardAppearance()
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func mouseDown(with event: NSEvent) {
        let pointInSwitch = toggleSwitch.convert(event.locationInWindow, from: nil)
        if !toggleSwitch.bounds.contains(pointInSwitch) {
            onActivate()
        }
    }

    func configure(isActive: Bool, isEnabled: Bool, canDisable: Bool, startingZoneNumber: Int) {
        isActiveRow = isActive
        activeBadge.isHidden = !isActive
        radioIndicator.isSelected = isActive
        wireframeView.configure(isActive: isActive, startingZoneNumber: startingZoneNumber)
        toggleSwitch.state = isEnabled ? .on : .off
        toggleSwitch.isEnabled = canDisable
        updateCardAppearance()
    }

    private func updateCardAppearance() {
        if isActiveRow {
            layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.12).cgColor
            layer?.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.65).cgColor
        } else if isHovered {
            layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.075).cgColor
            layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.55).cgColor
        } else {
            layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.035).cgColor
            layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.28).cgColor
        }
    }

    @objc private func switchToggled() {
        onToggleEnabled(toggleSwitch.state == .on)
    }
}

/// Crisp circular radio button indicator signaling which layout is the active default for the selected display.
@MainActor
private final class RadioIndicatorView: NSView {
    var isSelected: Bool = false {
        didSet {
            if oldValue != isSelected {
                needsDisplay = true
            }
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let circleRect = bounds.insetBy(dx: 1, dy: 1)
        let outer = NSBezierPath(ovalIn: circleRect)
        if isSelected {
            NSColor.controlAccentColor.setFill()
            outer.fill()
            let dotRect = bounds.insetBy(dx: 5, dy: 5)
            NSColor.white.setFill()
            NSBezierPath(ovalIn: dotRect).fill()
        } else {
            NSColor.tertiaryLabelColor.withAlphaComponent(0.75).setStroke()
            outer.lineWidth = 1.4
            outer.stroke()
        }
    }
}

/// Draws a crisp miniature wireframe with numbered zones (`1`, `2`, `3`, `4`).
@MainActor
private final class LayoutWireframeView: NSView {
    private let preset: ScreenLayoutPreset
    private var isActive = false
    private var startingZoneNumber = 1

    init(preset: ScreenLayoutPreset) {
        self.preset = preset
        super.init(frame: .zero)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    func configure(isActive active: Bool, startingZoneNumber start: Int) {
        guard isActive != active || startingZoneNumber != start else { return }
        isActive = active
        startingZoneNumber = start
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        let outerRect = bounds.insetBy(dx: 0.5, dy: 0.5)
        let outerPath = NSBezierPath(roundedRect: outerRect, xRadius: 5, yRadius: 5)
        NSColor.labelColor.withAlphaComponent(0.06).setFill()
        outerPath.fill()

        let inner = outerRect.insetBy(dx: 2.5, dy: 2.5)
        let fillColor = isActive
            ? NSColor.controlAccentColor.withAlphaComponent(0.28)
            : NSColor.labelColor.withAlphaComponent(0.10)
        let strokeColor = isActive
            ? NSColor.controlAccentColor.withAlphaComponent(0.85)
            : NSColor.secondaryLabelColor.withAlphaComponent(0.45)
        let numColor = isActive
            ? NSColor.controlAccentColor
            : NSColor.secondaryLabelColor

        let font = NSFont.systemFont(ofSize: preset.zones.count >= 4 ? 8.5 : 9.5, weight: .semibold)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: numColor,
        ]

        for zone in preset.zones {
            let x = inner.minX + zone.x * inner.width
            let y = inner.minY + (1.0 - zone.y - zone.height) * inner.height
            let w = zone.width * inner.width
            let h = zone.height * inner.height
            let rect = NSRect(x: x, y: y, width: w, height: h).insetBy(dx: 1.25, dy: 1.25)

            let path = NSBezierPath(roundedRect: rect, xRadius: 2.5, yRadius: 2.5)
            fillColor.setFill()
            path.fill()
            strokeColor.setStroke()
            path.lineWidth = 1
            path.stroke()

            let text = NSString(string: "\(startingZoneNumber + zone.index)")
            let size = text.size(withAttributes: attrs)
            let drawPoint = NSPoint(
                x: rect.midX - size.width / 2,
                y: rect.midY - size.height / 2
            )
            text.draw(at: drawPoint, withAttributes: attrs)
        }
    }
}
