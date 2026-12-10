import AltSquareCore
import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private let menu = NSMenu()

    private let shortcutStore = ShortcutStore()
    private let windowController = AXWindowController()
    private let windowRegistry = WindowRegistry()
    private var switcherController: WindowSwitcherController!
    private var inputMonitor: GlobalInputMonitor!
    private var settingsWindowController: SettingsWindowController!
    private var permissionPollTimer: Timer?
    /// Owners of the layout items in each screen's submenu; rebuilt with the menu.
    private var layoutMenuItems: [LayoutMenuItems] = []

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

    // MARK: - Menu

    /// The menu shows only the current setup: one row per connected screen with its layout,
    /// plus permission rows when something is missing.
    private func rebuildMenu() {
        menu.removeAllItems()
        layoutMenuItems.removeAll()

        // Permission rows appear only while a permission is missing.
        var needsPermission = false
        if !Permissions.isAccessibilityGranted {
            addActionItem("Allow Accessibility access…", action: #selector(grantAccessibility))
            needsPermission = true
        }
        if !Permissions.isScreenRecordingGranted {
            addActionItem("Allow Screen Recording for previews…", action: #selector(grantScreenRecording))
            needsPermission = true
        }
        if needsPermission {
            menu.addItem(.separator())
        }

        let bindings = shortcutStore.bindings
        let displays = DisplayProvider.currentDisplays()
        let names = displays.map { bindings.screenName(forID: $0.id, systemName: $0.name) }

        if !displays.isEmpty {
            let header = bindings.currentSetup.map { bindings.displayName(for: $0) }
                ?? names.joined(separator: " + ")
            menu.addItem(.sectionHeader(title: header))
        }

        for (display, name) in zip(displays, names) {
            let assigned = bindings.screenLayout(forDisplayID: display.id)

            let item = NSMenuItem(title: name, action: nil, keyEquivalent: "")
            let title = NSMutableAttributedString(
                string: name,
                attributes: [.font: NSFont.menuFont(ofSize: 0)]
            )
            title.append(NSAttributedString(
                string: "   \(assigned.displayName)",
                attributes: [
                    .font: NSFont.menuFont(ofSize: 0),
                    .foregroundColor: NSColor.secondaryLabelColor,
                ]
            ))
            item.attributedTitle = title

            let submenu = NSMenu()
            let displayID = display.id
            let items = LayoutMenuItems { [weak self] layout in
                self?.shortcutStore.setScreenLayout(layout, forDisplayID: displayID)
            }
            items.fill(
                submenu,
                layouts: bindings.menuLayouts(currentID: assigned.id),
                current: assigned,
                showsThumbnails: true,
                checksCurrent: true
            )
            layoutMenuItems.append(items)
            item.submenu = submenu
            menu.addItem(item)
        }

        menu.addItem(.separator())

        let settingsItem = NSMenuItem(
            title: "Settings…",
            action: #selector(openSettings),
            keyEquivalent: ","
        )
        settingsItem.target = self
        menu.addItem(settingsItem)

        let quitItem = NSMenuItem(
            title: "Quit altSquare",
            action: #selector(quitApp),
            keyEquivalent: "q"
        )
        quitItem.target = self
        menu.addItem(quitItem)
    }

    private func addActionItem(_ title: String, action: Selector) {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        menu.addItem(item)
    }

    // MARK: - Actions

    @objc private func openSettings() {
        settingsWindowController.showWindow(tab: .layouts)
    }

    @objc private func grantAccessibility() {
        Permissions.requestAccessibilityPrompt()
        Permissions.openAccessibilitySettings()
    }

    @objc private func grantScreenRecording() {
        Permissions.requestScreenRecordingPrompt()
        Permissions.openScreenRecordingSettings()
    }

    @objc private func quitApp() {
        NSApplication.shared.terminate(nil)
    }
}
