import AltSquareCore
import AppKit

/// Clean, native tabbed Settings window with:
/// - `Screen Layouts` tab: every remembered setup, its screens drawn with numbered zones, and a layout picker per screen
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

    private var setupListStack: NSStackView?
    private var screenTilesStack: NSStackView?
    private var setupRows: [(key: String, row: SetupListRowView)] = []
    private var layoutListStack: NSStackView?
    private var layoutRows: [(id: String, row: LayoutListRowView)] = []
    private var renderedDetail: DetailContent?
    private var layoutDetailView: LayoutDetailView?
    private var selectedSetupKey: String?
    /// Set while a layout, not a setup, is picked in the sidebar.
    private var selectedLayoutID: String?
    private var screenObserver: NSObjectProtocol?

    private var recorderButtons: [SnapAction: NSButton] = [:]
    private var throwModifierPopup: NSPopUpButton?
    private var switcherLayoutPopup: NSPopUpButton?
    private var hintLabel: NSTextField?

    private var activeTab: Tab = .layouts
    private var recordingAction: SnapAction?
    private var keyMonitor: Any?

    private static let windowWidth: CGFloat = 800
    private static let layoutsHeight: CGFloat = 520
    private static let setupListWidth: CGFloat = 270
    private static let maxTileHeight: CGFloat = 140
    private static let layoutPictureSize = CGSize(width: 384, height: 240)
    private static let detailWidth: CGFloat = windowWidth - 40 - setupListWidth - 33
    private static let shortcutsHeight: CGFloat = 356

    /// What the right-hand side is showing; it is rebuilt only when this changes.
    private enum DetailContent: Equatable {
        case setup(ScreenSetup?, nicknames: [String: String], layouts: [ScreenLayout], hidden: Set<String>)
        /// Only the id: edits to the layout update the view in place instead of rebuilding it.
        case layout(id: String)
    }

    init(
        shortcutStore: ShortcutStore,
        onRecordingStateChanged: @escaping (Bool) -> Void
    ) {
        self.shortcutStore = shortcutStore
        self.onRecordingStateChanged = onRecordingStateChanged
        super.init()

        // Registered after the store's own observer, so the bindings already point at the new setup.
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.window?.isVisible == true else { return }
                self.selectedSetupKey = nil
                self.selectedLayoutID = nil
                self.refreshUI()
            }
        }
    }

    func showWindow(tab: Tab = .layouts) {
        if window == nil {
            buildWindow()
        }
        selectedSetupKey = nil
        selectedLayoutID = nil
        selectTab(tab, animated: false)
        refreshUI()
        window?.center()
        // A menu bar app is not the active app when its menu item is clicked. The cooperative
        // `activate()` often leaves the window behind whatever was in front, so bring it forward
        // explicitly and take focus.
        window?.orderFrontRegardless()
        NSApplication.shared.activate(ignoringOtherApps: true)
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
            contentRect: NSRect(x: 0, y: 0, width: Self.windowWidth, height: Self.layoutsHeight),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        win.title = "altSquare Settings"
        win.isReleasedWhenClosed = false
        win.delegate = self

        let container = NSView(frame: NSRect(x: 0, y: 0, width: Self.windowWidth, height: Self.layoutsHeight))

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
        // Left: every remembered setup.
        let setupsHeader = makeSectionHeader("SETUPS")
        let listStack = NSStackView()
        listStack.orientation = .vertical
        listStack.alignment = .leading
        listStack.spacing = 2
        setupListStack = listStack

        // Below the setups: every layout, built in and saved, with a + to add one.
        let layoutsHeader = makeSectionHeader("LAYOUTS")
        let addButton = NSButton(
            image: NSImage(systemSymbolName: "plus", accessibilityDescription: "New layout") ?? NSImage(),
            target: self,
            action: #selector(addLayout)
        )
        addButton.isBordered = false
        addButton.controlSize = .small
        addButton.contentTintColor = .secondaryLabelColor
        addButton.toolTip = "New layout"
        let headerSpacer = NSView()
        headerSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let layoutsHeaderRow = NSStackView(views: [layoutsHeader, headerSpacer, addButton])
        layoutsHeaderRow.orientation = .horizontal
        layoutsHeaderRow.edgeInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 6)

        let layoutStack = NSStackView()
        layoutStack.orientation = .vertical
        layoutStack.alignment = .leading
        layoutStack.spacing = 2
        layoutStack.translatesAutoresizingMaskIntoConstraints = false
        layoutListStack = layoutStack

        // The layouts list scrolls, so any number of saved layouts fits in the fixed-height window.
        let layoutsDocument = FlippedView()
        layoutsDocument.translatesAutoresizingMaskIntoConstraints = false
        layoutsDocument.addSubview(layoutStack)
        let layoutsScroll = NSScrollView()
        layoutsScroll.drawsBackground = false
        layoutsScroll.borderType = .noBorder
        layoutsScroll.hasVerticalScroller = true
        layoutsScroll.autohidesScrollers = true
        layoutsScroll.documentView = layoutsDocument
        // The scroll view, not the setups list, takes up whatever height is left over.
        layoutsScroll.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .vertical)
        layoutsScroll.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        listStack.setHuggingPriority(.defaultHigh, for: .vertical)
        NSLayoutConstraint.activate([
            layoutStack.leadingAnchor.constraint(equalTo: layoutsDocument.leadingAnchor),
            layoutStack.trailingAnchor.constraint(equalTo: layoutsDocument.trailingAnchor),
            layoutStack.topAnchor.constraint(equalTo: layoutsDocument.topAnchor),
            layoutStack.bottomAnchor.constraint(equalTo: layoutsDocument.bottomAnchor),

            layoutsDocument.leadingAnchor.constraint(equalTo: layoutsScroll.contentView.leadingAnchor),
            layoutsDocument.trailingAnchor.constraint(equalTo: layoutsScroll.contentView.trailingAnchor),
            layoutsDocument.topAnchor.constraint(equalTo: layoutsScroll.contentView.topAnchor),
            layoutsScroll.heightAnchor.constraint(greaterThanOrEqualToConstant: LayoutListRowView.rowHeight * 3),
        ])

        let sidebar = NSStackView(views: [setupsHeader, listStack, layoutsHeaderRow, layoutsScroll])
        sidebar.orientation = .vertical
        sidebar.alignment = .leading
        sidebar.spacing = 6
        sidebar.setCustomSpacing(16, after: listStack)
        sidebar.translatesAutoresizingMaskIntoConstraints = false
        listStack.widthAnchor.constraint(equalTo: sidebar.widthAnchor).isActive = true
        layoutsHeaderRow.widthAnchor.constraint(equalTo: sidebar.widthAnchor).isActive = true
        layoutsScroll.widthAnchor.constraint(equalTo: sidebar.widthAnchor).isActive = true

        // A plain view, not a separator NSBox: the box's 1pt intrinsic height would collapse the window.
        let divider = NSView()
        divider.wantsLayer = true
        divider.layer?.backgroundColor = NSColor.separatorColor.cgColor
        divider.translatesAutoresizingMaskIntoConstraints = false

        // Right: the selected setup's screens, each with its own layout menu.
        let tiles = NSStackView()
        tiles.orientation = .horizontal
        tiles.alignment = .bottom
        tiles.spacing = 22
        screenTilesStack = tiles

        let tilesRow = NSView()
        tilesRow.translatesAutoresizingMaskIntoConstraints = false
        tiles.translatesAutoresizingMaskIntoConstraints = false
        tilesRow.addSubview(tiles)
        NSLayoutConstraint.activate([
            tiles.centerXAnchor.constraint(equalTo: tilesRow.centerXAnchor),
            tiles.centerYAnchor.constraint(equalTo: tilesRow.centerYAnchor),
        ])

        let detail = NSStackView(views: [tilesRow])
        detail.orientation = .vertical
        detail.alignment = .centerX
        detail.spacing = 22
        detail.translatesAutoresizingMaskIntoConstraints = false
        tilesRow.widthAnchor.constraint(equalTo: detail.widthAnchor).isActive = true

        let wrapper = NSView()
        wrapper.translatesAutoresizingMaskIntoConstraints = false
        wrapper.addSubview(sidebar)
        wrapper.addSubview(divider)
        wrapper.addSubview(detail)
        NSLayoutConstraint.activate([
            sidebar.leadingAnchor.constraint(equalTo: wrapper.leadingAnchor),
            sidebar.topAnchor.constraint(equalTo: wrapper.topAnchor),
            sidebar.bottomAnchor.constraint(equalTo: wrapper.bottomAnchor),
            sidebar.widthAnchor.constraint(equalToConstant: Self.setupListWidth),

            divider.leadingAnchor.constraint(equalTo: sidebar.trailingAnchor, constant: 16),
            divider.topAnchor.constraint(equalTo: wrapper.topAnchor),
            divider.bottomAnchor.constraint(equalTo: wrapper.bottomAnchor),
            divider.widthAnchor.constraint(equalToConstant: 1),

            detail.leadingAnchor.constraint(equalTo: divider.trailingAnchor, constant: 16),
            detail.topAnchor.constraint(equalTo: wrapper.topAnchor),
            detail.bottomAnchor.constraint(equalTo: wrapper.bottomAnchor),
            detail.widthAnchor.constraint(equalToConstant: Self.detailWidth),
        ])
        return wrapper
    }

    private func makeSectionHeader(_ title: String) -> NSTextField {
        let label = NSTextField(labelWithString: title)
        label.font = NSFont.systemFont(ofSize: 10.5, weight: .semibold)
        label.textColor = .tertiaryLabelColor
        label.lineBreakMode = .byTruncatingTail
        return label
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
            let targetContentHeight = (tab == .layouts) ? Self.layoutsHeight : Self.shortcutsHeight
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

    // MARK: - Refresh & Shortcut Recording

    /// Redraws the setups list, the selected setup's screens, and the layout choices.
    private func refreshLayoutsTab(bindings: ShortcutBindings) {
        let setups = bindings.setups
        if selectedSetupKey == nil || !setups.contains(where: { $0.key == selectedSetupKey }) {
            selectedSetupKey = bindings.currentSetupKey ?? setups.first?.key
        }
        let setup = setups.first { $0.key == selectedSetupKey }
        let layouts = bindings.allLayouts
        let shownLayout = layouts.first { $0.id == selectedLayoutID }
        selectedLayoutID = shownLayout?.id

        // Rows are rebuilt only when the set of setups changes; a click just restyles them in place.
        if let list = setupListStack {
            if setupRows.map(\.key) != setups.map(\.key) {
                list.arrangedSubviews.forEach { $0.removeFromSuperview() }
                setupRows = setups.map { item in
                    let key = item.key
                    let row = SetupListRowView()
                    row.onClick = { [weak self] in
                        guard let self, self.selectedSetupKey != key || self.selectedLayoutID != nil else { return }
                        self.selectedSetupKey = key
                        self.selectedLayoutID = nil
                        self.refreshLayoutsTab(bindings: self.shortcutStore.bindings)
                    }
                    row.onRename = { [weak self] name in
                        guard let self else { return }
                        self.shortcutStore.setSetupName(name, forSetupWithKey: key)
                        self.refreshLayoutsTab(bindings: self.shortcutStore.bindings)
                    }
                    row.onForget = { [weak self] in
                        guard let self else { return }
                        self.shortcutStore.forgetSetup(withKey: key)
                        self.refreshLayoutsTab(bindings: self.shortcutStore.bindings)
                    }
                    list.addArrangedSubview(row)
                    row.widthAnchor.constraint(equalTo: list.widthAnchor).isActive = true
                    return (key: key, row: row)
                }
            }
            for (item, entry) in zip(setups, setupRows) {
                entry.row.configure(
                    title: bindings.displayName(for: item),
                    automaticName: bindings.automaticName(for: item),
                    isConnected: item.key == bindings.currentSetupKey,
                    isSelected: item.key == selectedSetupKey && shownLayout == nil
                )
            }
        }

        // Same for the layouts list: rebuilt when layouts are added or removed, restyled otherwise.
        if let list = layoutListStack {
            if layoutRows.map(\.id) != layouts.map(\.id) {
                list.arrangedSubviews.forEach { $0.removeFromSuperview() }
                layoutRows = layouts.map { item in
                    let id = item.id
                    let row = LayoutListRowView()
                    row.onClick = { [weak self] in
                        guard let self, self.selectedLayoutID != id else { return }
                        self.selectedLayoutID = id
                        self.refreshLayoutsTab(bindings: self.shortcutStore.bindings)
                    }
                    row.onToggleShown = { [weak self] isShown in
                        guard let self else { return }
                        self.shortcutStore.setLayoutHidden(!isShown, withID: id)
                        self.refreshLayoutsTab(bindings: self.shortcutStore.bindings)
                    }
                    row.onRename = { [weak self] name in
                        guard let self else { return }
                        self.shortcutStore.renameSavedLayout(withID: id, to: name)
                        self.refreshLayoutsTab(bindings: self.shortcutStore.bindings)
                    }
                    row.onDelete = { [weak self] in
                        self?.deleteLayout(withID: id)
                    }
                    list.addArrangedSubview(row)
                    row.widthAnchor.constraint(equalTo: list.widthAnchor).isActive = true
                    return (id: id, row: row)
                }
            }
            for (item, entry) in zip(layouts, layoutRows) {
                entry.row.configure(
                    name: item.displayName,
                    isShown: !bindings.hiddenLayoutIDs.contains(item.id),
                    isSelected: item.id == selectedLayoutID,
                    isBuiltIn: item.isBuiltIn
                )
            }
        }

        // Zones are numbered continuously across the setup's screens, left to right.
        // The right-hand side is rebuilt only when what it shows actually changed.
        let detail: DetailContent = shownLayout.map { .layout(id: $0.id) } ?? .setup(
            setup,
            nicknames: bindings.screenNicknames,
            layouts: bindings.savedLayouts,
            hidden: bindings.hiddenLayoutIDs
        )
        if let shownLayout, detail == renderedDetail {
            layoutDetailView?.update(layout: shownLayout)
        }
        if let tiles = screenTilesStack, detail != renderedDetail {
            renderedDetail = detail
            tiles.arrangedSubviews.forEach { $0.removeFromSuperview() }
            layoutDetailView = nil
            if let shownLayout {
                let layoutID = shownLayout.id
                let view = LayoutDetailView(
                    layout: shownLayout,
                    pictureSize: Self.layoutPictureSize,
                    onZonesChange: { [weak self] zones in
                        guard let self else { return }
                        self.shortcutStore.setSavedLayoutZones(zones, withID: layoutID)
                        self.refreshLayoutsTab(bindings: self.shortcutStore.bindings)
                    }
                )
                layoutDetailView = view
                tiles.addArrangedSubview(view)
                return
            }
            let screens = setup?.screens ?? []
            // One scale for every screen, so tiles keep their real relative sizes. Narrow screens still
            // need room for their name and menu, so width is budgeted per tile, not per outline.
            let sizes = screens.map(\.drawingSize)
            let tallest = sizes.map(\.height).max() ?? 1
            let minimumTileWidth: CGFloat = 130
            let availableWidth = Self.detailWidth - CGFloat(max(0, screens.count - 1)) * tiles.spacing
            var scale = Self.maxTileHeight / max(tallest, 1)
            func neededWidth(_ scale: CGFloat) -> CGFloat {
                sizes.reduce(0) { $0 + max($1.width * scale, minimumTileWidth) }
            }
            while neededWidth(scale) > availableWidth, scale > 0.005 {
                scale *= 0.95
            }

            var nextNumber = 1
            for screen in screens {
                let screenID = screen.id
                let setupKey = setup?.key
                let systemName = screen.name
                let layout = bindings.layout(for: screen)
                let tile = ScreenTileView(
                    screen: screen,
                    layout: layout,
                    layouts: bindings.menuLayouts(currentID: layout.id),
                    displayName: bindings.screenName(forID: screen.id, systemName: screen.name),
                    startingZoneNumber: nextNumber,
                    wireframeSize: CGSize(
                        width: (screen.drawingSize.width * scale).rounded(),
                        height: (screen.drawingSize.height * scale).rounded()
                    ),
                    onSelectLayout: { [weak self] layout in
                        guard let self, let setupKey else { return }
                        self.shortcutStore.setScreenLayout(layout, forDisplayID: screenID, inSetupWithKey: setupKey)
                        self.refreshUI()
                    },
                    onRename: { [weak self] newName in
                        guard let self else { return }
                        self.shortcutStore.setNickname(newName, forScreenID: screenID, systemName: systemName)
                        self.refreshUI()
                    }
                )
                tiles.addArrangedSubview(tile)
                nextNumber += layout.zones.count
            }
        }
    }

    /// Adds a layout that starts as a copy of the one picked in the list (Halves when a setup is
    /// picked), selects it, and puts its name into edit mode.
    @objc private func addLayout() {
        let bindings = shortcutStore.bindings
        let source = bindings.allLayouts.first { $0.id == selectedLayoutID } ?? ShortcutBindings.defaultScreenLayout
        let layout = shortcutStore.addSavedLayout(named: "", copying: source)
        selectedLayoutID = layout.id
        refreshLayoutsTab(bindings: shortcutStore.bindings)
        if let row = layoutRows.first(where: { $0.id == layout.id })?.row {
            window?.layoutIfNeeded()
            row.scrollToVisible(row.bounds)
            row.beginRenaming()
        }
    }

    /// Deletes a saved layout, asking first only when screens are using it.
    private func deleteLayout(withID id: String) {
        let bindings = shortcutStore.bindings
        let count = bindings.screenCount(usingLayoutWithID: id)
        if count > 0 {
            let alert = NSAlert()
            alert.messageText = "Delete “\(bindings.layout(withID: id).displayName)”?"
            alert.informativeText = count == 1
                ? "The screen using it goes back to Halves."
                : "The \(count) screens using it go back to Halves."
            alert.addButton(withTitle: "Delete").hasDestructiveAction = true
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        shortcutStore.deleteSavedLayout(withID: id)
        refreshLayoutsTab(bindings: shortcutStore.bindings)
    }

    private func refreshUI() {
        let bindings = shortcutStore.bindings
        refreshLayoutsTab(bindings: bindings)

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
