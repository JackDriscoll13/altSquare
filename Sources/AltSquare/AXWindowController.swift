import AltSquareCore
import AppKit
import ApplicationServices

struct CapturedWindow {
    let window: AXUIElement
    let appElement: AXUIElement
    let pid: pid_t
    let appName: String
}

@MainActor
final class AXWindowController {
    private static let enhancedUIAttr = "AXEnhancedUserInterface"
    /// Strict timeout (seconds) on every AX IPC call so a hung app can never stall altSquare.
    private static let axTimeoutSeconds: Float = 0.15

    /// Performs a keyboard snap action strictly on the focused window's current monitor,
    /// using that monitor's assigned `ScreenLayoutPreset`.
    func perform(_ action: SnapAction, layoutForDisplay: (DisplayInfo) -> ScreenLayoutPreset) {
        guard Permissions.isAccessibilityGranted else {
            print("[altSquare] Ignoring \(action.displayName): Accessibility permission not granted.")
            fflush(stdout)
            return
        }

        guard let app = NSWorkspace.shared.frontmostApplication else { return }
        let appElement = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(appElement, Self.axTimeoutSeconds)

        guard let window = focusedWindow(of: appElement) else {
            print("[altSquare] No focused window for \(app.localizedName ?? "Unknown App").")
            fflush(stdout)
            return
        }

        let captured = CapturedWindow(
            window: window,
            appElement: appElement,
            pid: app.processIdentifier,
            appName: app.localizedName ?? "Unknown App"
        )

        guard let currentFrame = readFrame(of: window) else { return }
        let displays = DisplayProvider.currentDisplays()
        guard let display = SnapGeometry.display(containing: currentFrame, in: displays) else { return }

        let layout = layoutForDisplay(display)
        let target = LayoutNavigation.resolveTarget(
            for: action,
            currentFrame: currentFrame,
            in: display.visibleFrame,
            layout: layout
        )
        perform(target, on: captured, targetDisplay: display, raiseAfterSnap: false)
    }

    /// Finds the window underneath `axPoint` (in AX top-left coordinates), skipping altSquare itself and the Desktop/Dock.
    func window(at axPoint: CGPoint) -> CapturedWindow? {
        guard Permissions.isAccessibilityGranted else { return nil }

        let systemWide = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(systemWide, Self.axTimeoutSeconds)
        var hitRef: AXUIElement?
        let result = AXUIElementCopyElementAtPosition(systemWide, Float(axPoint.x), Float(axPoint.y), &hitRef)
        guard result == .success, let hitElement = hitRef else {
            return nil
        }

        AXUIElementSetMessagingTimeout(hitElement, Self.axTimeoutSeconds)
        guard let windowElement = resolveWindowElement(from: hitElement) else {
            return nil
        }
        AXUIElementSetMessagingTimeout(windowElement, Self.axTimeoutSeconds)

        var pid: pid_t = 0
        guard AXUIElementGetPid(windowElement, &pid) == .success, pid != 0 else {
            return nil
        }

        // Ignore altSquare itself and system chrome like Dock / Control Center.
        if pid == ProcessInfo.processInfo.processIdentifier {
            return nil
        }

        let runningApp = NSRunningApplication(processIdentifier: pid)
        let bundleID = runningApp?.bundleIdentifier ?? ""
        if bundleID == "com.apple.dock" || bundleID == "com.apple.controlcenter" || bundleID == "com.apple.notificationcenterui" {
            return nil
        }

        // Ignore Finder's desktop window or system dialogs.
        let subrole = copyStringAttribute(windowElement, kAXSubroleAttribute)
        if subrole == "AXDesktop" || subrole == "AXSystemDialog" {
            return nil
        }

        // Ignore native macOS fullscreen windows.
        if copyBoolAttribute(windowElement, "AXFullScreen") == true {
            return nil
        }

        let appElement = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appElement, Self.axTimeoutSeconds)

        return CapturedWindow(
            window: windowElement,
            appElement: appElement,
            pid: pid,
            appName: runningApp?.localizedName ?? "Unknown App"
        )
    }

    /// Reads the current AX frame (top-left origin) of a captured window.
    func frame(of captured: CapturedWindow) -> CGRect? {
        readFrame(of: captured.window)
    }

    /// Moves a captured window's top-left AX origin directly (used for live dragging).
    func move(_ captured: CapturedWindow, to origin: CGPoint) {
        setPosition(origin, on: captured.window)
    }

    /// Raises and activates a captured window.
    func raise(_ captured: CapturedWindow) {
        AXUIElementPerformAction(captured.window, kAXRaiseAction as CFString)
        NSRunningApplication(processIdentifier: captured.pid)?.activate()
    }

    /// Temporarily disables `AXEnhancedUserInterface` if enabled on the app, returning `true` if it should be restored later.
    func beginDirectManipulation(for captured: CapturedWindow) -> Bool {
        let hadEnhancedUI = copyBoolAttribute(captured.appElement, Self.enhancedUIAttr) == true
        if hadEnhancedUI {
            AXUIElementSetAttributeValue(captured.appElement, Self.enhancedUIAttr as CFString, kCFBooleanFalse)
        }
        return hadEnhancedUI
    }

    /// Restores `AXEnhancedUserInterface` after direct manipulation finishes.
    func endDirectManipulation(for captured: CapturedWindow, restoreEnhancedUI: Bool) {
        if restoreEnhancedUI {
            AXUIElementSetAttributeValue(captured.appElement, Self.enhancedUIAttr as CFString, kCFBooleanTrue)
        }
    }

    /// Performs a concrete `SnapTarget` (layout zone or Fullscreen) on a specific `CapturedWindow`.
    func perform(
        _ target: SnapTarget,
        on captured: CapturedWindow,
        targetDisplay: DisplayInfo?,
        raiseAfterSnap: Bool
    ) {
        guard Permissions.isAccessibilityGranted else { return }

        if copyBoolAttribute(captured.window, "AXFullScreen") == true {
            return
        }

        guard let currentFrame = readFrame(of: captured.window) else {
            print("[altSquare] Could not read AX frame for \(captured.appName).")
            fflush(stdout)
            return
        }

        let display: DisplayInfo
        if let targetDisplay {
            display = targetDisplay
        } else {
            let displays = DisplayProvider.currentDisplays()
            guard let detected = SnapGeometry.display(containing: currentFrame, in: displays) else {
                return
            }
            display = detected
        }

        let targetFrame = target.frame(in: display.visibleFrame)
        applyFrame(targetFrame, to: captured.window, in: captured.appElement, clampBounds: display.visibleFrame)

        if raiseAfterSnap {
            raise(captured)
        }
    }

    /// Performs a legacy `SnapAction` (Left/Right/Fullscreen) on a specific `CapturedWindow` using `layout`.
    func perform(
        _ action: SnapAction,
        on captured: CapturedWindow,
        targetDisplay: DisplayInfo?,
        raiseAfterSnap: Bool,
        layout: ScreenLayoutPreset = .halves
    ) {
        guard let currentFrame = readFrame(of: captured.window) else { return }
        let display: DisplayInfo
        if let targetDisplay {
            display = targetDisplay
        } else {
            let displays = DisplayProvider.currentDisplays()
            guard let detected = SnapGeometry.display(containing: currentFrame, in: displays) else {
                return
            }
            display = detected
        }

        let target: SnapTarget
        switch action {
        case .fullscreen:
            target = .fullscreen
        case .leftHalf:
            target = layout.zones.first.map(SnapTarget.zone) ?? .fullscreen
        case .rightHalf:
            target = layout.zones.last.map(SnapTarget.zone) ?? .fullscreen
        }
        perform(target, on: captured, targetDisplay: display, raiseAfterSnap: raiseAfterSnap)
    }

    // MARK: - AX Quirk-Aware Frame Application

    private func applyFrame(
        _ targetFrame: CGRect,
        to window: AXUIElement,
        in appElement: AXUIElement,
        clampBounds: CGRect
    ) {
        let hadEnhancedUI = copyBoolAttribute(appElement, Self.enhancedUIAttr) == true

        if hadEnhancedUI {
            AXUIElementSetAttributeValue(appElement, Self.enhancedUIAttr as CFString, kCFBooleanFalse)
        }
        defer {
            if hadEnhancedUI {
                AXUIElementSetAttributeValue(appElement, Self.enhancedUIAttr as CFString, kCFBooleanTrue)
            }
        }

        let currentSize = readSize(of: window)
        let isShrinking = currentSize.map {
            targetFrame.width < $0.width || targetFrame.height < $0.height
        } ?? true

        if isShrinking {
            setSize(targetFrame.size, on: window)
        }
        setPosition(targetFrame.origin, on: window)
        setSize(targetFrame.size, on: window)

        guard let resultingFrame = readFrame(of: window) else { return }

        let clamped = SnapGeometry.clampFrame(resultingFrame, inside: clampBounds)
        if !framesApproximatelyEqual(clamped, resultingFrame) {
            setPosition(clamped.origin, on: window)
        }
    }

    // MARK: - AX Helpers

    private func resolveWindowElement(from element: AXUIElement) -> AXUIElement? {
        if copyStringAttribute(element, kAXRoleAttribute) == kAXWindowRole {
            return element
        }

        if let directWindow = copyElementAttribute(element, kAXWindowAttribute) {
            return directWindow
        }

        var current = element
        for _ in 0..<32 {
            guard let parent = copyElementAttribute(current, kAXParentAttribute) else {
                return nil
            }
            if copyStringAttribute(parent, kAXRoleAttribute) == kAXWindowRole {
                return parent
            }
            current = parent
        }
        return nil
    }

    private func focusedWindow(of appElement: AXUIElement) -> AXUIElement? {
        if let focused = copyElementAttribute(appElement, kAXFocusedWindowAttribute) {
            return focused
        }
        return copyElementAttribute(appElement, kAXMainWindowAttribute)
    }

    private func readFrame(of window: AXUIElement) -> CGRect? {
        guard let origin = readPosition(of: window),
              let size = readSize(of: window)
        else {
            return nil
        }
        return CGRect(origin: origin, size: size)
    }

    private func readPosition(of window: AXUIElement) -> CGPoint? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXPositionAttribute as CFString, &value) == .success,
              let axValue = value,
              CFGetTypeID(axValue) == AXValueGetTypeID()
        else {
            return nil
        }
        var point = CGPoint.zero
        guard AXValueGetValue(axValue as! AXValue, .cgPoint, &point) else { return nil }
        return point
    }

    private func readSize(of window: AXUIElement) -> CGSize? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXSizeAttribute as CFString, &value) == .success,
              let axValue = value,
              CFGetTypeID(axValue) == AXValueGetTypeID()
        else {
            return nil
        }
        var size = CGSize.zero
        guard AXValueGetValue(axValue as! AXValue, .cgSize, &size) else { return nil }
        return size
    }

    private func setPosition(_ point: CGPoint, on window: AXUIElement) {
        var mutablePoint = point
        guard let axValue = AXValueCreate(.cgPoint, &mutablePoint) else { return }
        AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, axValue)
    }

    private func setSize(_ size: CGSize, on window: AXUIElement) {
        var mutableSize = size
        guard let axValue = AXValueCreate(.cgSize, &mutableSize) else { return }
        AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, axValue)
    }

    private func copyElementAttribute(_ element: AXUIElement, _ attribute: String) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
              let ref = value,
              CFGetTypeID(ref) == AXUIElementGetTypeID()
        else {
            return nil
        }
        return (ref as! AXUIElement)
    }

    private func copyStringAttribute(_ element: AXUIElement, _ attribute: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else {
            return nil
        }
        return value as? String
    }

    private func copyBoolAttribute(_ element: AXUIElement, _ attribute: String) -> Bool? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else {
            return nil
        }
        return (value as? NSNumber)?.boolValue
    }

    private func framesApproximatelyEqual(_ a: CGRect, _ b: CGRect, tolerance: CGFloat = 4) -> Bool {
        abs(a.origin.x - b.origin.x) <= tolerance
            && abs(a.origin.y - b.origin.y) <= tolerance
            && abs(a.size.width - b.size.width) <= tolerance
            && abs(a.size.height - b.size.height) <= tolerance
    }
}
