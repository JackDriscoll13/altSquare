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
    private var shortcutsWindowController: ShortcutsWindowController!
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
        shortcutsWindowController = ShortcutsWindowController(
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

        let throwMod = shortcutStore.bindings.throwModifier.shortLabel
        if inputMonitor.isRunning {
            addInfoItem("Window Switcher: ⌥⇥ (\(shortcutStore.bindings.switcherLayout.displayName))")
            addInfoItem("Slot Stack Switcher: ⌥` (same half/full stack)")
            addInfoItem("Titlebar Drag Snap: Drag top bar + hold ⌥")
            addInfoItem("Window Throw: \(throwMod) + Drag (Left / Right / Up)")
        } else {
            addInfoItem("Input Monitor: Waiting for Accessibility")
        }

        menu.addItem(.separator())

        // Quick-switch submenu for Switcher HUD Layout
        let layoutParent = NSMenuItem(title: "Switcher Layout", action: nil, keyEquivalent: "")
        let layoutMenu = NSMenu()
        let activeLayout = shortcutStore.bindings.switcherLayout
        for layout in SwitcherLayout.allCases {
            let item = NSMenuItem(
                title: layout.displayName,
                action: #selector(selectSwitcherLayout(_:)),
                keyEquivalent: ""
            )
            item.representedObject = layout.rawValue
            item.target = self
            item.state = (layout == activeLayout) ? .on : .off
            layoutMenu.addItem(item)
        }
        layoutParent.submenu = layoutMenu
        menu.addItem(layoutParent)

        menu.addItem(.separator())

        for snap in SnapAction.allCases {
            let hint = shortcutStore.bindings.shortcut(for: snap)?.displayString ?? "Unassigned"
            let item = NSMenuItem(
                title: "\(snap.displayName)  \(hint)",
                action: #selector(performSnapFromMenu(_:)),
                keyEquivalent: ""
            )
            item.representedObject = snap.rawValue
            item.target = self
            item.isEnabled = granted
            menu.addItem(item)
        }

        menu.addItem(.separator())

        let shortcutsItem = NSMenuItem(
            title: "Shortcuts…",
            action: #selector(openShortcuts),
            keyEquivalent: ","
        )
        shortcutsItem.target = self
        menu.addItem(shortcutsItem)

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
        windowController.perform(action)
    }

    @objc private func selectSwitcherLayout(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let layout = SwitcherLayout(rawValue: raw)
        else {
            return
        }
        shortcutStore.setSwitcherLayout(layout)
    }

    @objc private func openShortcuts() {
        shortcutsWindowController.showWindow()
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
