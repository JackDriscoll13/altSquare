import AltSquareCore
import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private let menu = NSMenu()
    private var lastSnapshot: WindowSnapshot?

    private let shortcutStore = ShortcutStore()
    private let windowController = AXWindowController()
    private let windowRegistry = WindowRegistry()
    private var switcherController: WindowSwitcherController!
    private var inputMonitor: GlobalInputMonitor!
    private var settingsWindowController: SettingsWindowController!
    private var permissionPollTimer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            button.image = NSImage(
                systemSymbolName: "square.split.2x1",
                accessibilityDescription: "altSquare"
            )
            button.image?.isTemplate = true
        }

        menu.autoenablesItems = false
        menu.delegate = self
        statusItem.menu = menu

        switcherController = WindowSwitcherController(
            registry: windowRegistry,
            windowController: windowController,
            shortcutStore: shortcutStore
        )
        inputMonitor = GlobalInputMonitor(
            windowController: windowController,
            shortcutStore: shortcutStore,
            switcherController: switcherController
        )
        settingsWindowController = SettingsWindowController(
            shortcutStore: shortcutStore,
            onRecordingStateChanged: { [weak self] isRecording in
                self?.inputMonitor.isRecordingShortcut = isRecording
            }
        )

        if !inputMonitor.startIfNeeded() {
            startPermissionPoll()
        }

        if !Permissions.isAccessibilityGranted {
            Permissions.requestAccessibilityPrompt()
        }

        print("[altSquare] Running in menu bar. Accessibility granted: \(Permissions.isAccessibilityGranted)")
        fflush(stdout)
    }

    func applicationWillTerminate(_ notification: Notification) {
        permissionPollTimer?.invalidate()
        inputMonitor?.stop()
        windowRegistry.stopObserving()
    }

    func menuWillOpen(_ menu: NSMenu) {
        _ = inputMonitor.startIfNeeded()
        rebuildMenu()
    }

    private func startPermissionPoll() {
        permissionPollTimer?.invalidate()
        permissionPollTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if self.inputMonitor.startIfNeeded() {
                    self.permissionPollTimer?.invalidate()
                    self.permissionPollTimer = nil
                }
            }
        }
    }

    private func rebuildMenu() {
        menu.removeAllItems()

        let granted = Permissions.isAccessibilityGranted
        addInfoItem(granted ? "Accessibility: Granted" : "Accessibility: Not Granted")

        if !granted {
            addActionItem("Request Accessibility Access…", action: #selector(requestAccessibility))
            addActionItem("Open Accessibility Settings", action: #selector(openAccessibilitySettings))
        }

        let screenGranted = Permissions.isScreenRecordingGranted
        addInfoItem(screenGranted ? "Screen Recording: Granted" : "Screen Recording: Not Granted (Previews Off)")

        if !screenGranted {
            addActionItem("Request Screen Recording Access…", action: #selector(requestScreenRecording))
            addActionItem("Open Screen Recording Settings", action: #selector(openScreenRecordingSettings))
        }

        let bindings = shortcutStore.bindings
        let throwMod = bindings.throwModifier.shortLabel
        if inputMonitor.isRunning {
            addInfoItem("Window Switcher: ⌥⇥ (\(bindings.switcherLayout.displayName))")
            addInfoItem("Slot Stack Switcher: ⌥` (same slot stack)")
            addInfoItem("Titlebar Drag Snap: Drag top bar + hold ⌥")
            addInfoItem("Window Throw: \(throwMod) + Drag (Left / Right / Up)")
        } else {
            addInfoItem("Input Monitor: Waiting for Accessibility")
        }

        menu.addItem(.separator())

        // Quick-switch submenu for enabled Screen Layouts (per-display when 2+ monitors are connected)
        let connectedDisplays = DisplayProvider.currentDisplays()
        let workspaceZones = WorkspaceZoneMap.build(displays: connectedDisplays) { display in
            bindings.screenLayout(forDisplayID: display.id)
        }

        if connectedDisplays.count > 1 {
            let screenLayoutParent = NSMenuItem(
                title: "Screen Layouts (\(workspaceZones.count) Zones)",
                action: nil,
                keyEquivalent: ""
            )
            let parentMenu = NSMenu()

            for (idx, display) in connectedDisplays.enumerated() {
                let assigned = bindings.screenLayout(forDisplayID: display.id)
                let range = WorkspaceZoneMap.numberRangeLabel(for: display.id, in: workspaceZones)
                let dispName = display.name.isEmpty ? "Display \(idx + 1)" : display.name
                let dispItem = NSMenuItem(
                    title: "\(dispName): \(assigned.displayName) (\(range))",
                    action: nil,
                    keyEquivalent: ""
                )
                let dispMenu = NSMenu()
                for preset in bindings.menuBarScreenLayouts(forDisplayID: display.id) {
                    let option = NSMenuItem(
                        title: "\(preset.displayName)  (\(preset.ratioDescription))",
                        action: #selector(selectDisplayScreenLayout(_:)),
                        keyEquivalent: ""
                    )
                    option.representedObject = "\(display.id)|\(preset.rawValue)"
                    option.target = self
                    option.state = (preset == assigned) ? .on : .off
                    dispMenu.addItem(option)
                }
                dispItem.submenu = dispMenu
                parentMenu.addItem(dispItem)
            }

            parentMenu.addItem(.separator())
            let configureLayoutsItem = NSMenuItem(
                title: "Configure Layouts…",
                action: #selector(openLayoutSettings),
                keyEquivalent: ""
            )
            configureLayoutsItem.target = self
            parentMenu.addItem(configureLayoutsItem)

            screenLayoutParent.submenu = parentMenu
            menu.addItem(screenLayoutParent)
        } else {
            let singleDisplayID = connectedDisplays.first?.id
            let assigned = bindings.screenLayout(forDisplayID: singleDisplayID)
            let screenLayoutParent = NSMenuItem(
                title: "Screen Layout: \(assigned.displayName)",
                action: nil,
                keyEquivalent: ""
            )
            let screenLayoutMenu = NSMenu()
            for preset in bindings.menuBarScreenLayouts(forDisplayID: singleDisplayID) {
                let item = NSMenuItem(
                    title: "\(preset.displayName)  (\(preset.ratioDescription))",
                    action: #selector(selectDisplayScreenLayout(_:)),
                    keyEquivalent: ""
                )
                item.representedObject = "\(singleDisplayID ?? "")|\(preset.rawValue)"
                item.target = self
                item.state = (preset == assigned) ? .on : .off
                screenLayoutMenu.addItem(item)
            }
            screenLayoutMenu.addItem(.separator())
            let configureLayoutsItem = NSMenuItem(
                title: "Configure Layouts…",
                action: #selector(openLayoutSettings),
                keyEquivalent: ""
            )
            configureLayoutsItem.target = self
            screenLayoutMenu.addItem(configureLayoutsItem)
            screenLayoutParent.submenu = screenLayoutMenu
            menu.addItem(screenLayoutParent)
        }

        // Quick-switch submenu for Switcher HUD Layout
        let layoutParent = NSMenuItem(title: "Switcher Layout", action: nil, keyEquivalent: "")
        let layoutMenu = NSMenu()
        for layout in SwitcherLayout.allCases {
            let item = NSMenuItem(
                title: layout.displayName,
                action: #selector(selectSwitcherLayout(_:)),
                keyEquivalent: ""
            )
            item.representedObject = layout.rawValue
            item.target = self
            item.state = (layout == bindings.switcherLayout) ? .on : .off
            layoutMenu.addItem(item)
        }
        layoutParent.submenu = layoutMenu
        menu.addItem(layoutParent)

        menu.addItem(.separator())

        let uniqueDisplayLayouts = Set(connectedDisplays.map { bindings.screenLayout(forDisplayID: $0.id) })
        let sharedTwoZoneLayout: ScreenLayoutPreset? =
            uniqueDisplayLayouts.count == 1 && uniqueDisplayLayouts.first?.zones.count == 2
            ? uniqueDisplayLayouts.first
            : nil
        for snap in SnapAction.allCases {
            let hint = bindings.shortcut(for: snap)?.displayString ?? "Unassigned"
            let label: String
            switch snap {
            case .leftHalf:
                label = sharedTwoZoneLayout?.zones[0].displayName ?? "Previous Zone"
            case .rightHalf:
                label = sharedTwoZoneLayout?.zones[1].displayName ?? "Next Zone"
            case .fullscreen:
                label = "Fullscreen"
            }
            let item = NSMenuItem(
                title: "\(label)  \(hint)",
                action: #selector(performSnapFromMenu(_:)),
                keyEquivalent: ""
            )
            item.representedObject = snap.rawValue
            item.target = self
            item.isEnabled = granted
            menu.addItem(item)
        }

        menu.addItem(.separator())

        let settingsItem = NSMenuItem(
            title: "Settings…",
            action: #selector(openShortcutSettings),
            keyEquivalent: ","
        )
        settingsItem.target = self
        menu.addItem(settingsItem)

        menu.addItem(.separator())

        let snapshot = AXWindowProbe.inspectFrontmostWindow()
        lastSnapshot = snapshot

        if let snapshot {
            addInfoItem("Front App: \(snapshot.appName)")
            if let axError = snapshot.axError {
                addInfoItem("Status: \(axError)")
            } else {
                let displayTitle = snapshot.title.isEmpty ? "<untitled>" : truncate(snapshot.title, maxLength: 44)
                addInfoItem("Window: \(displayTitle)")
                addInfoItem("Frame (AX): \(snapshot.formattedFrame)")
            }
        } else {
            addInfoItem("Front App: none")
        }

        addActionItem("Log Front Window to Console", action: #selector(logFrontWindow))

        menu.addItem(.separator())

        let quitItem = NSMenuItem(
            title: "Quit altSquare",
            action: #selector(quitApp),
            keyEquivalent: "q"
        )
        quitItem.target = self
        menu.addItem(quitItem)
    }

    private func addInfoItem(_ title: String) {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        menu.addItem(item)
    }

    private func addActionItem(_ title: String, action: Selector) {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        menu.addItem(item)
    }

    private func truncate(_ text: String, maxLength: Int) -> String {
        guard text.count > maxLength else { return text }
        return String(text.prefix(maxLength - 1)) + "…"
    }

    @objc private func performSnapFromMenu(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let action = SnapAction(rawValue: raw)
        else {
            return
        }
        let bindings = shortcutStore.bindings
        windowController.perform(action) { display in
            bindings.screenLayout(forDisplayID: display.id)
        }
    }

    @objc private func selectDisplayScreenLayout(_ sender: NSMenuItem) {
        guard let payload = sender.representedObject as? String else { return }
        let parts = payload.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2, let preset = ScreenLayoutPreset(rawValue: String(parts[1])) else {
            return
        }
        let displayID = String(parts[0])
        if displayID.isEmpty {
            shortcutStore.setActiveScreenLayout(preset)
        } else {
            shortcutStore.setScreenLayout(preset, forDisplayID: displayID)
        }
    }

    @objc private func selectSwitcherLayout(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let layout = SwitcherLayout(rawValue: raw)
        else {
            return
        }
        shortcutStore.setSwitcherLayout(layout)
    }

    @objc private func openLayoutSettings() {
        settingsWindowController.showWindow(tab: .layouts)
    }

    @objc private func openShortcutSettings() {
        settingsWindowController.showWindow(tab: .shortcuts)
    }

    @objc private func requestAccessibility() {
        Permissions.requestAccessibilityPrompt()
    }

    @objc private func openAccessibilitySettings() {
        Permissions.openAccessibilitySettings()
    }

    @objc private func requestScreenRecording() {
        Permissions.requestScreenRecordingPrompt()
    }

    @objc private func openScreenRecordingSettings() {
        Permissions.openScreenRecordingSettings()
    }

    @objc private func logFrontWindow() {
        if let snapshot = lastSnapshot ?? AXWindowProbe.inspectFrontmostWindow() {
            print(snapshot.consoleDescription)
            fflush(stdout)
        }
    }

    @objc private func quitApp() {
        NSApplication.shared.terminate(nil)
    }
}
