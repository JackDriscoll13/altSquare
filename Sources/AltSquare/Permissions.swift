import AppKit
import ApplicationServices

enum Permissions {
    static var isAccessibilityGranted: Bool {
        AXIsProcessTrusted()
    }

    /// Prompts macOS to display the Accessibility permission dialog and returns current trust state.
    @discardableResult
    static func requestAccessibilityPrompt() -> Bool {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    @MainActor
    static func openAccessibilitySettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") else {
            return
        }
        NSWorkspace.shared.open(url)
    }
}
