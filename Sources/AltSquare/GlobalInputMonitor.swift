import AltSquareCore
import AppKit
import CoreGraphics

/// Single `CGEventTap` handling both customizable keyboard snap shortcuts and live-drag Window Throw.
@MainActor
final class GlobalInputMonitor {
    private struct ActiveThrow {
        let capturedWindow: CapturedWindow
        let cursorOrigin: CGPoint
        let initialWindowOrigin: CGPoint
        let restoreEnhancedUI: Bool
        var targetDisplay: DisplayInfo
    }

    private let windowController: AXWindowController
    private let shortcutStore: ShortcutStore
    private let previewOverlay = SnapPreviewOverlay()

    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var activeThrow: ActiveThrow?

    /// Set to `true` while the Shortcuts window is recording a new key combo so events pass through.
    var isRecordingShortcut = false

    var isRunning: Bool {
        eventTap != nil
    }

    init(windowController: AXWindowController, shortcutStore: ShortcutStore) {
        self.windowController = windowController
        self.shortcutStore = shortcutStore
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
            | (1 << CGEventType.keyDown.rawValue)

        let userInfo = Unmanaged.passUnretained(self).toOpaque()
        let callback: CGEventTapCallBack = { _, type, event, userInfo in
            guard let userInfo else { return Unmanaged.passUnretained(event) }
            let monitor = Unmanaged<GlobalInputMonitor>.fromOpaque(userInfo).takeUnretainedValue()
            let flags = event.flags
            let location = event.location
            let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
            let isAutorepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
            let shouldSwallow = MainActor.assumeIsolated {
                monitor.handleEvent(
                    type: type,
                    flags: flags,
                    location: location,
                    keyCode: keyCode,
                    isAutorepeat: isAutorepeat
                )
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
            print("[altSquare] Failed to create CGEventTap.")
            fflush(stdout)
            return false
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)

        eventTap = tap
        runLoopSource = source

        print("[altSquare] Global input monitor active (shortcuts + Window Throw).")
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
    private func handleEvent(
        type: CGEventType,
        flags: CGEventFlags,
        location: CGPoint,
        keyCode: Int64,
        isAutorepeat: Bool
    ) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap = eventTap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            cancelActiveThrow()
            return false
        }

        let modifiers = ModifierFlags(cgEventFlags: flags)

        switch type {
        case .keyDown:
            guard !isRecordingShortcut else { return false }
            guard keyCode >= 0, keyCode <= Int64(UInt16.max) else { return false }

            if let action = shortcutStore.bindings.action(matching: UInt16(keyCode), modifiers: modifiers) {
                if !isAutorepeat {
                    print("[altSquare] Hotkey fired: \(action.displayName)")
                    fflush(stdout)
                    windowController.perform(action)
                }
                return true
            }
            return false

        case .leftMouseDown:
            guard !isRecordingShortcut else { return false }
            guard modifiers == shortcutStore.bindings.throwModifier.modifiers else {
                return false
            }

            guard let captured = windowController.window(at: location),
                  let initialFrame = windowController.frame(of: captured),
                  let display = DisplayProvider.display(containing: location)
            else {
                return false
            }

            windowController.raise(captured)
            let restoreEnhancedUI = windowController.beginDirectManipulation(for: captured)

            activeThrow = ActiveThrow(
                capturedWindow: captured,
                cursorOrigin: location,
                initialWindowOrigin: initialFrame.origin,
                restoreEnhancedUI: restoreEnhancedUI,
                targetDisplay: display
            )
            return true

        case .leftMouseDragged:
            guard var throwState = activeThrow else {
                return false
            }

            let dx = location.x - throwState.cursorOrigin.x
            let dy = location.y - throwState.cursorOrigin.y
            let liveOrigin = CGPoint(
                x: throwState.initialWindowOrigin.x + dx,
                y: throwState.initialWindowOrigin.y + dy
            )
            windowController.move(throwState.capturedWindow, to: liveOrigin)

            if let hoveredDisplay = DisplayProvider.display(containing: location) {
                throwState.targetDisplay = hoveredDisplay
                activeThrow = throwState
            }

            if let action = ThrowGesture.action(from: throwState.cursorOrigin, to: location) {
                let targetFrame = SnapGeometry.targetFrame(for: action, in: throwState.targetDisplay.visibleFrame)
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

            let finalDisplay = DisplayProvider.display(containing: location) ?? throwState.targetDisplay
            let finalAction = ThrowGesture.action(from: throwState.cursorOrigin, to: location)

            if let finalAction {
                print("[altSquare] Window Throw: \(throwState.capturedWindow.appName) -> \(finalAction.displayName)")
                fflush(stdout)
                windowController.perform(
                    finalAction,
                    on: throwState.capturedWindow,
                    targetDisplay: finalDisplay,
                    raiseAfterSnap: true
                )
            }

            windowController.endDirectManipulation(
                for: throwState.capturedWindow,
                restoreEnhancedUI: throwState.restoreEnhancedUI
            )
            return true

        default:
            return false
        }
    }

    private func cancelActiveThrow() {
        if let throwState = activeThrow {
            windowController.endDirectManipulation(
                for: throwState.capturedWindow,
                restoreEnhancedUI: throwState.restoreEnhancedUI
            )
        }
        activeThrow = nil
        previewOverlay.hide()
    }
}
