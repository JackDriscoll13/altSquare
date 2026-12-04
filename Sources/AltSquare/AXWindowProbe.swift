import AppKit
import ApplicationServices

struct WindowSnapshot: Sendable {
    let appName: String
    let bundleIdentifier: String
    let pid: pid_t
    let title: String
    let frame: CGRect?
    let subrole: String?
    let isMinimized: Bool
    let axError: String?

    var formattedFrame: String {
        guard let frame else { return "unavailable" }
        return String(
            format: "x=%.0f, y=%.0f, w=%.0f, h=%.0f",
            frame.origin.x, frame.origin.y, frame.size.width, frame.size.height
        )
    }

    var consoleDescription: String {
        """
        [altSquare] Front Window Probe
          App:       \(appName) (\(bundleIdentifier), pid \(pid))
          Title:     \(title.isEmpty ? "<untitled>" : title)
          Subrole:   \(subrole ?? "<unknown>")
          Minimized: \(isMinimized)
          Frame AX:  \(formattedFrame)
          AX Status: \(axError ?? "ok")
        """
    }
}

enum AXWindowProbe {
    @MainActor
    static func inspectFrontmostWindow() -> WindowSnapshot? {
        guard let app = NSWorkspace.shared.frontmostApplication else {
            return nil
        }

        let appName = app.localizedName ?? "Unknown App"
        let bundleID = app.bundleIdentifier ?? "unknown.bundle"
        let pid = app.processIdentifier

        guard Permissions.isAccessibilityGranted else {
            return WindowSnapshot(
                appName: appName,
                bundleIdentifier: bundleID,
                pid: pid,
                title: "",
                frame: nil,
                subrole: nil,
                isMinimized: false,
                axError: "Accessibility permission not granted"
            )
        }

        let appElement = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appElement, 0.15)

        var focusedWindowRef: CFTypeRef?
        let focusedResult = AXUIElementCopyAttributeValue(
            appElement,
            kAXFocusedWindowAttribute as CFString,
            &focusedWindowRef
        )

        guard focusedResult == .success, let windowRef = focusedWindowRef else {
            return WindowSnapshot(
                appName: appName,
                bundleIdentifier: bundleID,
                pid: pid,
                title: "",
                frame: nil,
                subrole: nil,
                isMinimized: false,
                axError: "No focused window (AXError \(focusedResult.rawValue))"
            )
        }

        // CFTypeRef returned for kAXFocusedWindowAttribute is always an AXUIElement.
        let windowElement = windowRef as! AXUIElement

        let title = copyStringAttribute(windowElement, kAXTitleAttribute) ?? ""
        let subrole = copyStringAttribute(windowElement, kAXSubroleAttribute)
        let isMinimized = copyBoolAttribute(windowElement, kAXMinimizedAttribute) ?? false
        let position = copyPointAttribute(windowElement, kAXPositionAttribute)
        let size = copySizeAttribute(windowElement, kAXSizeAttribute)

        let frame: CGRect?
        if let position, let size {
            frame = CGRect(origin: position, size: size)
        } else {
            frame = nil
        }

        return WindowSnapshot(
            appName: appName,
            bundleIdentifier: bundleID,
            pid: pid,
            title: title,
            frame: frame,
            subrole: subrole,
            isMinimized: isMinimized,
            axError: nil
        )
    }

    private static func copyStringAttribute(_ element: AXUIElement, _ attribute: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else {
            return nil
        }
        return value as? String
    }

    private static func copyBoolAttribute(_ element: AXUIElement, _ attribute: String) -> Bool? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else {
            return nil
        }
        return (value as? NSNumber)?.boolValue
    }

    private static func copyPointAttribute(_ element: AXUIElement, _ attribute: String) -> CGPoint? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
              let axValue = value,
              CFGetTypeID(axValue) == AXValueGetTypeID()
        else {
            return nil
        }
        var point = CGPoint.zero
        guard AXValueGetValue(axValue as! AXValue, .cgPoint, &point) else {
            return nil
        }
        return point
    }

    private static func copySizeAttribute(_ element: AXUIElement, _ attribute: String) -> CGSize? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
              let axValue = value,
              CFGetTypeID(axValue) == AXValueGetTypeID()
        else {
            return nil
        }
        var size = CGSize.zero
        guard AXValueGetValue(axValue as! AXValue, .cgSize, &size) else {
            return nil
        }
        return size
    }
}
