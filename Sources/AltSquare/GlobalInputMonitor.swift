import AltSquareCore
import AppKit
import Carbon.HIToolbox
import CoreGraphics

/// Single `CGEventTap` handling customizable snap shortcuts, live-drag Window Throw, and Opt+Tab switching.
///
/// Safety invariant: the `CGEventTap` callback MUST return in microseconds without making any
/// synchronous `AXUIElement` IPC or heavy AppKit calls, so WindowServer can never deadlock waiting
/// on a busy/hung target app. All AX and UI work is dispatched asynchronously onto `DispatchQueue.main`
/// in FIFO order.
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
    private let switcherController: WindowSwitcherController
    private let previewOverlay = SnapPreviewOverlay()

    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?

    // Fast in-memory flags read synchronously inside the CGEventTap callback.
    private var isSwitcherActive = false
    private var isThrowArmed = false

    // Async throw state mutated only on dispatched main-queue blocks.
    private var activeThrow: ActiveThrow?
    private var pendingDragLocation: CGPoint?
    private var isDragUpdateScheduled = false

    // Circuit-breaker: if macOS repeatedly disables our tap for timeout, stop re-enabling it.
    private var recentTimeoutDates: [Date] = []

    /// Set to `true` while the Shortcuts window is recording a new key combo so events pass through.
    var isRecordingShortcut = false

    var isRunning: Bool {
        eventTap != nil
    }

    init(
        windowController: AXWindowController,
        shortcutStore: ShortcutStore,
        switcherController: WindowSwitcherController
    ) {
        self.windowController = windowController
        self.shortcutStore = shortcutStore
        self.switcherController = switcherController

        self.switcherController.onVisibilityChanged = { [weak self] visible in
            self?.isSwitcherActive = visible
        }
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
            | (1 << CGEventType.flagsChanged.rawValue)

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
        recentTimeoutDates.removeAll()

        print("[altSquare] Global input monitor active (non-blocking CGEventTap).")
        fflush(stdout)
        return true
    }

    func stop() {
        isThrowArmed = false
        isSwitcherActive = false
        cancelActiveThrow()
        switcherController.cancel()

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

    // MARK: - Synchronous CGEventTap Handler (Microsecond-Fast, Zero IPC)

    /// Returns `true` to swallow the event, `false` to pass it through unchanged.
    private func handleEvent(
        type: CGEventType,
        flags: CGEventFlags,
        location: CGPoint,
        keyCode: Int64,
        isAutorepeat: Bool
    ) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            handleTapDisabled(type: type)
            return false
        }

        let modifiers = ModifierFlags(cgEventFlags: flags)

        switch type {
        case .flagsChanged:
            if isSwitcherActive && !modifiers.contains(.option) {
                isSwitcherActive = false
                DispatchQueue.main.async { [weak self] in
                    self?.switcherController.commitCurrent()
                }
            }
            return false

        case .keyDown:
            guard !isRecordingShortcut else { return false }
            guard keyCode >= 0, keyCode <= Int64(UInt16.max) else { return false }
            let code = UInt16(keyCode)

            // Escape always cancels any active throw or switcher state as an emergency escape hatch.
            if code == UInt16(kVK_Escape) {
                if isSwitcherActive {
                    isSwitcherActive = false
                    DispatchQueue.main.async { [weak self] in
                        self?.switcherController.cancel()
                    }
                    return true
                }
                if isThrowArmed {
                    isThrowArmed = false
                    DispatchQueue.main.async { [weak self] in
                        self?.cancelActiveThrow()
                    }
                    return true
                }
            }

            // 1. Active switcher HUD navigation.
            if isSwitcherActive {
                return handleSwitcherKeyDown(keyCode: code, modifiers: modifiers)
            }

            // 2. Open switcher on Opt+Tab / Opt+Shift+Tab.
            if code == UInt16(kVK_Tab) && (modifiers == [.option] || modifiers == [.option, .shift]) {
                if !isAutorepeat {
                    isSwitcherActive = true
                    let backwards = modifiers.contains(.shift)
                    DispatchQueue.main.async { [weak self] in
                        self?.switcherController.handleTab(backwards: backwards)
                    }
                }
                return true
            }

            // 3. Snap shortcuts.
            if let action = shortcutStore.bindings.action(matching: code, modifiers: modifiers) {
                if !isAutorepeat {
                    DispatchQueue.main.async { [weak self] in
                        self?.windowController.perform(action)
                    }
                }
                return true
            }
            return false

        case .leftMouseDown:
            // Safety recovery: if a previous throw somehow missed mouseUp, reset immediately so clicks never lock.
            if isThrowArmed {
                isThrowArmed = false
                DispatchQueue.main.async { [weak self] in
                    self?.cancelActiveThrow()
                }
            }

            // Clicking outside the visible switcher HUD dismisses it and passes the click straight through.
            if isSwitcherActive {
                if !switcherController.contains(axPoint: location) {
                    isSwitcherActive = false
                    DispatchQueue.main.async { [weak self] in
                        self?.switcherController.cancel()
                    }
                }
                return false
            }

            guard !isRecordingShortcut else { return false }
            guard modifiers == shortcutStore.bindings.throwModifier.modifiers else {
                return false
            }

            // Never intercept menu-bar or Dock clicks on any display.
            if let display = DisplayProvider.display(containing: location),
               !display.visibleFrame.contains(location) {
                return false
            }

            isThrowArmed = true
            DispatchQueue.main.async { [weak self] in
                self?.beginThrowAsync(at: location)
            }
            return true

        case .leftMouseDragged:
            guard isThrowArmed else { return false }
            pendingDragLocation = location
            if !isDragUpdateScheduled {
                isDragUpdateScheduled = true
                DispatchQueue.main.async { [weak self] in
                    self?.processCoalescedDrag()
                }
            }
            return true

        case .leftMouseUp:
            guard isThrowArmed else { return false }
            isThrowArmed = false
            pendingDragLocation = nil
            DispatchQueue.main.async { [weak self] in
                self?.endThrowAsync(at: location)
            }
            return true

        default:
            return false
        }
    }

    private func handleSwitcherKeyDown(keyCode: UInt16, modifiers: ModifierFlags) -> Bool {
        switch Int(keyCode) {
        case kVK_Tab:
            let backwards = modifiers.contains(.shift)
            DispatchQueue.main.async { [weak self] in
                self?.switcherController.handleTab(backwards: backwards)
            }
            return true
        case kVK_DownArrow:
            DispatchQueue.main.async { [weak self] in
                self?.switcherController.stepForward()
            }
            return true
        case kVK_UpArrow:
            DispatchQueue.main.async { [weak self] in
                self?.switcherController.stepBackward()
            }
            return true
        case kVK_LeftArrow:
            isSwitcherActive = false
            DispatchQueue.main.async { [weak self] in
                self?.switcherController.commitCurrent(snappingTo: .leftHalf)
            }
            return true
        case kVK_RightArrow:
            isSwitcherActive = false
            DispatchQueue.main.async { [weak self] in
                self?.switcherController.commitCurrent(snappingTo: .rightHalf)
            }
            return true
        case kVK_ANSI_F:
            isSwitcherActive = false
            DispatchQueue.main.async { [weak self] in
                self?.switcherController.commitCurrent(snappingTo: .fullscreen)
            }
            return true
        case kVK_Return, kVK_ANSI_KeypadEnter:
            isSwitcherActive = false
            DispatchQueue.main.async { [weak self] in
                self?.switcherController.commitCurrent()
            }
            return true
        default:
            return false
        }
    }

    // MARK: - Tap Timeout Circuit-Breaker

    private func handleTapDisabled(type: CGEventType) {
        isThrowArmed = false
        isSwitcherActive = false
        DispatchQueue.main.async { [weak self] in
            self?.cancelActiveThrow()
            self?.switcherController.cancel()
        }

        if type == .tapDisabledByTimeout {
            let now = Date()
            recentTimeoutDates = recentTimeoutDates.filter { now.timeIntervalSince($0) < 5.0 }
            recentTimeoutDates.append(now)

            if recentTimeoutDates.count >= 3 {
                print("[altSquare] CGEventTap timed out repeatedly — disabling tap to keep macOS responsive.")
                fflush(stdout)
                stop()
                return
            }
        }

        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: true)
        }
    }

    // MARK: - Async Window Throw Execution (Off the CGEventTap Path)

    private func beginThrowAsync(at location: CGPoint) {
        // If mouse was already released before this async block ran, do nothing.
        guard isThrowArmed else { return }

        guard let captured = windowController.window(at: location),
              let initialFrame = windowController.frame(of: captured),
              let display = DisplayProvider.display(containing: location)
        else {
            isThrowArmed = false
            return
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
    }

    private func processCoalescedDrag() {
        isDragUpdateScheduled = false
        guard isThrowArmed,
              var throwState = activeThrow,
              let location = pendingDragLocation
        else {
            return
        }

        // Extra safety: if the left mouse button is no longer physically down, end the throw cleanly.
        if (NSEvent.pressedMouseButtons & 1) == 0 {
            isThrowArmed = false
            endThrowAsync(at: location)
            return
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
    }

    private func endThrowAsync(at location: CGPoint) {
        guard let throwState = activeThrow else {
            previewOverlay.hide()
            return
        }

        activeThrow = nil
        previewOverlay.hide()

        let finalDisplay = DisplayProvider.display(containing: location) ?? throwState.targetDisplay
        let finalAction = ThrowGesture.action(from: throwState.cursorOrigin, to: location)

        if let finalAction {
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
    }

    private func cancelActiveThrow() {
        pendingDragLocation = nil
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
