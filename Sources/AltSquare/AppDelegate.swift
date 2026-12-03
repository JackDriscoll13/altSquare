import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private let menu = NSMenu()
    private var lastSnapshot: WindowSnapshot?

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

        if !Permissions.isAccessibilityGranted {
            Permissions.requestAccessibilityPrompt()
        }

        print("[altSquare] Running in menu bar. Accessibility granted: \(Permissions.isAccessibilityGranted)")
    }

    func menuWillOpen(_ menu: NSMenu) {
        rebuildMenu()
    }

    private func rebuildMenu() {
        menu.removeAllItems()

        let granted = Permissions.isAccessibilityGranted
        let statusTitle = granted ? "Accessibility: Granted" : "Accessibility: Not Granted"
        let statusEntry = NSMenuItem(title: statusTitle, action: nil, keyEquivalent: "")
        statusEntry.isEnabled = false
        menu.addItem(statusEntry)

        if !granted {
            let grantItem = NSMenuItem(
                title: "Request Accessibility Access…",
                action: #selector(requestAccessibility),
                keyEquivalent: ""
            )
            grantItem.target = self
            menu.addItem(grantItem)

            let settingsItem = NSMenuItem(
                title: "Open Accessibility Settings",
                action: #selector(openAccessibilitySettings),
                keyEquivalent: ""
            )
            settingsItem.target = self
            menu.addItem(settingsItem)
        }

        menu.addItem(.separator())

        let snapshot = AXWindowProbe.inspectFrontmostWindow()
        lastSnapshot = snapshot

        if let snapshot {
            addInfoItem("Front App: \(snapshot.appName)")
            if let axError = snapshot.axError {
                addInfoItem("Status: \(axError)")
            } else {
                let displayTitle = snapshot.title.isEmpty ? "<untitled>" : truncate(snapshot.title, maxLength: 48)
                addInfoItem("Window: \(displayTitle)")
                addInfoItem("Frame (AX): \(snapshot.formattedFrame)")
            }
        } else {
            addInfoItem("Front App: none")
        }

        let logItem = NSMenuItem(
            title: "Log Front Window to Console",
            action: #selector(logFrontWindow),
            keyEquivalent: "i"
        )
        logItem.target = self
        menu.addItem(logItem)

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

    private func truncate(_ text: String, maxLength: Int) -> String {
        guard text.count > maxLength else { return text }
        return String(text.prefix(maxLength - 1)) + "…"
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
