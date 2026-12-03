import AltSquareCore
import AppKit
import ApplicationServices

@MainActor
final class AXWindowController {
    /// Performs a snap action on the currently focused window of the frontmost app.
    func perform(_ action: SnapAction) {
        guard Permissions.isAccessibilityGranted else {
            print("[altSquare] Ignoring \(action.displayName): Accessibility permission not granted.")
            fflush(stdout)
            return
        }

        guard let app = NSWorkspace.shared.frontmostApplication else { return }
        let appElement = AXUIElementCreateApplication(app.processIdentifier)

        guard let window = focusedWindow(of: appElement) else {
            print("[altSquare] No focused window for \(app.localizedName ?? "Unknown App").")
            fflush(stdout)
            return
        }

        // Skip native macOS fullscreen windows — moving/resizing them via AX is undefined.
        if copyBoolAttribute(window, "AXFullScreen") == true {
            return
        }

        guard let currentFrame = readFrame(of: window) else {
            print("[altSquare] Could not read AX frame for \(app.localizedName ?? "Unknown App").")
            fflush(stdout)
            return
        }

        let displays = DisplayProvider.currentDisplays()
        guard let display = SnapGeometry.display(containing: currentFrame, in: displays) else {
            return
        }

        let targetFrame = SnapGeometry.targetFrame(for: action, in: display.visibleFrame)
        applyFrame(targetFrame, to: window, in: appElement, clampBounds: display.visibleFrame)
    }

    // MARK: - AX Quirk-Aware Frame Application

    /// Applies `targetFrame` while working around common macOS Accessibility quirks:
    /// 1. Temporarily disables `AXEnhancedUserInterface` (Electron/Chromium/Safari animation/clamping bugs).
    /// 2. Uses a `size → position → size` write sequence for reliable resizing.
    /// 3. Nudges origin back inside `clampBounds` if the app enforces a larger minimum width/height.
    private func applyFrame(
        _ targetFrame: CGRect,
        to window: AXUIElement,
        in appElement: AXUIElement,
        clampBounds: CGRect
    ) {
        let enhancedUIAttr = "AXEnhancedUserInterface"
        let hadEnhancedUI = copyBoolAttribute(appElement, enhancedUIAttr) == true

        if hadEnhancedUI {
            AXUIElementSetAttributeValue(appElement, enhancedUIAttr as CFString, kCFBooleanFalse)
        }
        defer {
            if hadEnhancedUI {
                AXUIElementSetAttributeValue(appElement, enhancedUIAttr as CFString, kCFBooleanTrue)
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
