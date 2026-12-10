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
            for preset in ScreenLayout.builtIns {
                let option = NSMenuItem(
                    title: preset.displayName,
                    action: #selector(selectDisplayScreenLayout(_:)),
                    keyEquivalent: ""
                )
                option.image = Self.thumbnail(for: preset)
                option.representedObject = "\(display.id)|\(preset.id)"
                option.target = self
                option.state = (preset.id == assigned.id) ? .on : .off
                submenu.addItem(option)
            }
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

    /// Small template picture of a layout's zones, tinted by the menu like any other menu icon.
    private static func thumbnail(for preset: ScreenLayout) -> NSImage {
        let size = NSSize(width: 22, height: 14)
        let zones = preset.zones
        let image = NSImage(size: size, flipped: true) { rect in
            let outline = rect.insetBy(dx: 0.5, dy: 0.5)
            NSColor.black.setStroke()
            let border = NSBezierPath(roundedRect: outline, xRadius: 2.5, yRadius: 2.5)
            border.lineWidth = 1
            border.stroke()

            let inner = rect.insetBy(dx: 2, dy: 2)
            NSColor.black.withAlphaComponent(0.45).setFill()
            for zone in zones {
                let frame = zone.frame(in: inner).insetBy(dx: 0.5, dy: 0.5)
                NSBezierPath(roundedRect: frame, xRadius: 1, yRadius: 1).fill()
            }
            return true
        }
        image.isTemplate = true
        return image
    }

    // MARK: - Actions

    @objc private func selectDisplayScreenLayout(_ sender: NSMenuItem) {
        guard let payload = sender.representedObject as? String else { return }
        let parts = payload.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2,
              let layout = shortcutStore.bindings.allLayouts.first(where: { $0.id == String(parts[1]) })
        else {
            return
        }
        shortcutStore.setScreenLayout(layout, forDisplayID: String(parts[0]))
    }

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
