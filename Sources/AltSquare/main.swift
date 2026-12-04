import AppKit

@MainActor
func terminateExistingInstances() {
    guard let bundleID = Bundle.main.bundleIdentifier else { return }
    let selfPID = ProcessInfo.processInfo.processIdentifier
    let others = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
        .filter { $0.processIdentifier != selfPID }

    for other in others {
        other.terminate()
    }
    if !others.isEmpty {
        // Give previous instance a brief moment to tear down its CGEventTap cleanly.
        Thread.sleep(forTimeInterval: 0.15)
    }
}

@MainActor
func runApp() {
    terminateExistingInstances()

    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)

    let delegate = AppDelegate()
    app.delegate = delegate
    app.run()
}

runApp()
