import AltSquareCore
import AppKit
import CoreGraphics

/// Listens for `Ctrl + Opt + Left-Click & Drag` to throw the window under the cursor
/// into Left Half (drag left), Right Half (drag right), or Fullscreen (drag up).
@MainActor
final class WindowThrowMonitor {
    private struct ActiveThrow {
        let capturedWindow: CapturedWindow
        let origin: CGPoint
        let display: DisplayInfo
        var selectedAction: SnapAction?
    }

    private let windowController: AXWindowController
    private let previewOverlay = SnapPreviewOverlay()

    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var activeThrow: ActiveThrow?

    var isRunning: Bool {
        eventTap != nil
    }

    init(windowController: AXWindowController) {
        self.windowController = windowController
    }

    /// Starts the `CGEventTap` if Accessibility is granted and the tap isn't already active.
    @discardableResult
    func startIfNeeded() -> Bool {
        guard eventTap == nil else { return true }
        guard Permissions.isAccessibilityGranted else { return false }

        let eventMask: CGEventMask =
            (1 << CGEventType.leftMouseDown.rawValue)
            | (1 << CGEventType.leftMouseDragged.rawValue)
            | (1 << CGEventType.leftMouseUp.rawValue)

        let userInfo = Unmanaged.passUnretained(self).toOpaque()
        let callback: CGEventTapCallBack = { _, type, event, userInfo in
            guard let userInfo else { return Unmanaged.passUnretained(event) }
            let monitor = Unmanaged<WindowThrowMonitor>.fromOpaque(userInfo).takeUnretainedValue()
            let flags = event.flags
            let location = event.location
            let shouldSwallow = MainActor.assumeIsolated {
                monitor.handleEvent(type: type, flags: flags, location: location)
            }
            return shouldSwallow ? nil : Unmanaged.passUnretained(event)
        }

        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: eventMask,
            callback: callback,
            userInfo: userInfo
        ) else {
            print("[altSquare] Failed to create CGEventTap for Window Throw.")
            fflush(stdout)
            return false
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)

        eventTap = tap
        runLoopSource = source

        print("[altSquare] Window Throw active (Ctrl + Opt + Click & Drag: Left / Right / Up).")
        fflush(stdout)
        return true
    }

    func stop() {
        cancelActiveThrow()

        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
            eventTap = nil
        }
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            runLoopSource = nil
        }
    }

    // MARK: - Event Handling

    /// Returns `true` to swallow the event, `false` to pass it through unchanged.
    private func handleEvent(type: CGEventType, flags: CGEventFlags, location: CGPoint) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap = eventTap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            cancelActiveThrow()
            return false
        }

        switch type {
        case .leftMouseDown:
            guard isThrowModifierHeld(flags) else {
                return false
            }

            guard let captured = windowController.window(at: location),
                  let display = DisplayProvider.display(containing: location)
            else {
                return false
            }

            activeThrow = ActiveThrow(
                capturedWindow: captured,
                origin: location,
                display: display,
                selectedAction: nil
            )
            // Swallow the click so the underlying app doesn't select text or click a button.
            return true

        case .leftMouseDragged:
            guard var throwState = activeThrow else {
                return false
            }

            let action = ThrowGesture.action(from: throwState.origin, to: location)
            throwState.selectedAction = action
            activeThrow = throwState

            if let action {
                let targetFrame = SnapGeometry.targetFrame(for: action, in: throwState.display.visibleFrame)
                previewOverlay.show(axFrame: targetFrame, action: action)
            } else {
                previewOverlay.hide()
            }
            return true

        case .leftMouseUp:
            guard let throwState = activeThrow else {
                return false
            }

            activeThrow = nil
            previewOverlay.hide()

            let finalAction = ThrowGesture.action(from: throwState.origin, to: location)

            if let finalAction {
                print("[altSquare] Window Throw: \(throwState.capturedWindow.appName) -> \(finalAction.displayName)")
                fflush(stdout)
                windowController.perform(
                    finalAction,
                    on: throwState.capturedWindow,
                    targetDisplay: throwState.display,
                    raiseAfterSnap: true
                )
            }
            return true

        default:
            return false
        }
    }

    private func isThrowModifierHeld(_ flags: CGEventFlags) -> Bool {
        let relevant: CGEventFlags = [.maskControl, .maskAlternate, .maskCommand, .maskShift]
        let expected: CGEventFlags = [.maskControl, .maskAlternate]
        return flags.intersection(relevant) == expected
    }

    private func cancelActiveThrow() {
        activeThrow = nil
        previewOverlay.hide()
    }
}
