import AltSquareCore
import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private let menu = NSMenu()
    private var lastSnapshot: WindowSnapshot?

    private let windowController = AXWindowController()
    private var hotKeyManager: HotKeyManager!

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            button.image = NSImage(
                systemSymbolName: "square.split.2x1",
                accessibilityDescription: "altSquare"
            )
            button.image?.isTemplate = true
        }

        menu.delegate = self
        statusItem.menu = menu

        hotKeyManager = HotKeyManager { [weak self] action in
            self?.windowController.perform(action)
        }
        hotKeyManager.registerDefaultBindings()

        if !Permissions.isAccessibilityGranted {
            Permissions.requestAccessibilityPrompt()
        }

        print("[altSquare] Running in menu bar. Accessibility granted: \(Permissions.isAccessibilityGranted)")
    }

    func applicationWillTerminate(_ notification: Notification) {
        hotKeyManager?.unregisterAll()
    }

    func menuWillOpen(_ menu: NSMenu) {
        rebuildMenu()
    }

    private func rebuildMenu() {
        menu.removeAllItems()

        let granted = Permissions.isAccessibilityGranted
        addInfoItem(granted ? "Accessibility: Granted" : "Accessibility: Not Granted")

        if !granted {
            addActionItem("Request Accessibility Access…", action: #selector(requestAccessibility))
            addActionItem("Open Accessibility Settings", action: #selector(openAccessibilitySettings))
        }

        menu.addItem(.separator())

        // Snap actions grouped cleanly with shortcut hints
        addSnapSection([.leftHalf, .rightHalf, .topHalf, .bottomHalf, .maximize, .center])
        menu.addItem(.separator())
        addSnapSection([.firstThird, .centerThird, .lastThird, .firstTwoThirds, .lastTwoThirds])
        menu.addItem(.separator())
        addSnapSection([.topLeft, .topRight, .bottomLeft, .bottomRight])
        menu.addItem(.separator())
        addSnapSection([.nextDisplay, .previousDisplay, .restore])

        menu.addItem(.separator())

        // Front window probe (helpful for inspecting AX coordinates & debugging)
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

    private func addSnapSection(_ actions: [SnapAction]) {
        for snap in actions {
            let title = "\(snap.displayName)\t\(snap.shortcutHint)"
            let item = NSMenuItem(
                title: title,
                action: #selector(performSnapFromMenu(_:)),
                keyEquivalent: ""
            )
            item.representedObject = snap.rawValue
            item.target = self
            item.isEnabled = Permissions.isAccessibilityGranted
            menu.addItem(item)
        }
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

    @objc private func requestAccessibility() {
        Permissions.requestAccessibilityPrompt()
    }

    @objc private func openAccessibilitySettings() {
        Permissions.openAccessibilitySettings()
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
