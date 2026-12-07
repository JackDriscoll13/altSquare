import AltSquareCore
import AppKit
import Carbon.HIToolbox
import CoreGraphics
import os

private enum TapDispatchEvent: Sendable {
    case switcherOpenOrStep(backwards: Bool)
    case switcherOpenSlotStack(backwards: Bool)
    case switcherToggleSlotFilter
    case switcherStepForward
    case switcherStepBackward
    case switcherCommit(SnapAction?)
    case switcherCommitZone(Int)
    case switcherCancel
    case snapAction(SnapAction)
    case throwBegin(CGPoint)
    case throwDrag(CGPoint)
    case throwEnd(CGPoint)
    case throwCancel
    case passiveMouseDown(CGPoint, ModifierFlags)
    case passiveMouseDrag(CGPoint, ModifierFlags)
    case passiveMouseUp(CGPoint, ModifierFlags)
    case passiveFlagsChanged(ModifierFlags, CGPoint)
    case passiveCancel
    case tapCircuitBreakerTripped
}

private struct TapSharedState: Sendable {
    var isRecordingShortcut = false
    var isSwitcherActive = false
    var isThrowArmed = false
    var isPassiveMouseDown = false
    var bindings: ShortcutBindings
    var hudAXFrame: CGRect?
    var displayVisibleFrames: [CGRect]
    var totalWorkspaceZoneCount: Int
    var recentTimeouts: [CFAbsoluteTime] = []
}

/// Runs `CGEventTap` on its own dedicated high-priority background thread with a private `CFRunLoop`.
///
/// Because this thread NEVER touches AppKit, `@MainActor`, `AXUIElement`, or `ScreenCaptureKit`,
/// it is structurally impossible for main-thread work or a hung third-party app to freeze macOS input.
private final class EventTapWorker: @unchecked Sendable {
    private struct Handles: @unchecked Sendable {
        var tap: CFMachPort?
        var runLoop: CFRunLoop?
        var runLoopSource: CFRunLoopSource?
    }

    private let stateLock: OSAllocatedUnfairLock<TapSharedState>
    private let handlesLock = OSAllocatedUnfairLock<Handles>(initialState: Handles())
    private let onEvent: @Sendable (TapDispatchEvent) -> Void
    private var thread: Thread?

    init(initialState: TapSharedState, onEvent: @escaping @Sendable (TapDispatchEvent) -> Void) {
        self.stateLock = OSAllocatedUnfairLock(initialState: initialState)
        self.onEvent = onEvent
    }

    var isRunning: Bool {
        handlesLock.withLock { $0.tap != nil }
    }

    func updateState(_ mutate: @Sendable (inout TapSharedState) -> Void) {
        stateLock.withLock(mutate)
    }

    func start() -> Bool {
        if isRunning { return true }

        let ready = DispatchSemaphore(value: 0)
        let startedBox = OSAllocatedUnfairLock(initialState: false)

        let workerThread = Thread { [weak self] in
            guard let self else {
                ready.signal()
                return
            }

            let eventMask: CGEventMask =
                (1 << CGEventType.leftMouseDown.rawValue)
                | (1 << CGEventType.leftMouseDragged.rawValue)
                | (1 << CGEventType.leftMouseUp.rawValue)
                | (1 << CGEventType.keyDown.rawValue)
                | (1 << CGEventType.flagsChanged.rawValue)

            let userInfo = Unmanaged.passUnretained(self).toOpaque()
            let callback: CGEventTapCallBack = { _, type, event, userInfo in
                guard let userInfo else { return Unmanaged.passUnretained(event) }
                let worker = Unmanaged<EventTapWorker>.fromOpaque(userInfo).takeUnretainedValue()
                let shouldSwallow = worker.handleTapEvent(type: type, event: event)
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
                ready.signal()
                return
            }

            let runLoop = CFRunLoopGetCurrent()
            let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
            CFRunLoopAddSource(runLoop, source, .commonModes)
            CGEvent.tapEnable(tap: tap, enable: true)

            let activeHandles = Handles(tap: tap, runLoop: runLoop, runLoopSource: source)
            self.handlesLock.withLock { handles in
                handles = activeHandles
            }
            startedBox.withLock { $0 = true }
            ready.signal()

            CFRunLoopRun()

            // Clean up resources on the tap thread when the run loop exits.
            self.handlesLock.withLock { handles in
                if let tap = handles.tap {
                    CGEvent.tapEnable(tap: tap, enable: false)
                    CFMachPortInvalidate(tap)
                }
                if let source = handles.runLoopSource, let loop = handles.runLoop {
                    CFRunLoopRemoveSource(loop, source, .commonModes)
                }
                handles.tap = nil
                handles.runLoop = nil
                handles.runLoopSource = nil
            }
        }

        workerThread.name = "com.altsquare.eventtap"
        workerThread.qualityOfService = .userInteractive
        thread = workerThread
        workerThread.start()

        _ = ready.wait(timeout: .now() + 2.0)
        let started = startedBox.withLock { $0 }
        if !started {
            thread = nil
        }
        return started
    }

    func stop() {
        let handles = handlesLock.withLock { handles -> Handles in
            if let tap = handles.tap {
                CGEvent.tapEnable(tap: tap, enable: false)
            }
            return handles
        }
        if let runLoop = handles.runLoop {
            CFRunLoopStop(runLoop)
        }
        thread = nil
    }

    // MARK: - Background Thread Callback (Microsecond-Fast, Zero IPC, Zero AppKit)

    private func handleTapEvent(type: CGEventType, event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            return handleTapDisabled(type: type)
        }

        let modifiers = ModifierFlags(cgEventFlags: event.flags)
        let location = event.location
        let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
        let isAutorepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0

        let (swallow, dispatchEvent): (Bool, TapDispatchEvent?) = stateLock.withLock { state in
            switch type {
            case .flagsChanged:
                if state.isSwitcherActive && !modifiers.contains(.option) {
                    state.isSwitcherActive = false
                    state.hudAXFrame = nil
                    return (false, .switcherCommit(nil))
                }
                if state.isPassiveMouseDown {
                    return (false, .passiveFlagsChanged(modifiers, location))
                }
                return (false, nil)

            case .keyDown:
                guard !state.isRecordingShortcut else { return (false, nil) }
                guard keyCode >= 0, keyCode <= Int64(UInt16.max) else { return (false, nil) }
                let code = UInt16(keyCode)

                if code == UInt16(kVK_Escape) {
                    if state.isSwitcherActive {
                        state.isSwitcherActive = false
                        state.hudAXFrame = nil
                        return (true, .switcherCancel)
                    }
                    if state.isThrowArmed {
                        state.isThrowArmed = false
                        return (true, .throwCancel)
                    }
                    if state.isPassiveMouseDown {
                        state.isPassiveMouseDown = false
                        return (false, .passiveCancel)
                    }
                }

                if state.isSwitcherActive {
                    switch Int(code) {
                    case kVK_Tab:
                        return (true, .switcherOpenOrStep(backwards: modifiers.contains(.shift)))
                    case kVK_ANSI_Grave:
                        return (true, .switcherOpenSlotStack(backwards: modifiers.contains(.shift)))
                    case kVK_ANSI_S:
                        return (true, .switcherToggleSlotFilter)
                    case kVK_DownArrow:
                        return (true, .switcherStepForward)
                    case kVK_UpArrow:
                        return (true, .switcherStepBackward)
                    case kVK_LeftArrow:
                        state.isSwitcherActive = false
                        state.hudAXFrame = nil
                        return (true, .switcherCommit(.leftHalf))
                    case kVK_RightArrow:
                        state.isSwitcherActive = false
                        state.hudAXFrame = nil
                        return (true, .switcherCommit(.rightHalf))
                    case kVK_ANSI_F:
                        state.isSwitcherActive = false
                        state.hudAXFrame = nil
                        return (true, .switcherCommit(.fullscreen))
                    case kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5,
                         kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9:
                        let globalNumber = Self.digitNumber(for: Int(code))
                        if globalNumber >= 1 && globalNumber <= state.totalWorkspaceZoneCount {
                            state.isSwitcherActive = false
                            state.hudAXFrame = nil
                            return (true, .switcherCommitZone(globalNumber))
                        }
                        return (true, nil)
                    case kVK_Return, kVK_ANSI_KeypadEnter:
                        state.isSwitcherActive = false
                        state.hudAXFrame = nil
                        return (true, .switcherCommit(nil))
                    default:
                        return (false, nil)
                    }
                }

                if code == UInt16(kVK_Tab) && (modifiers == [.option] || modifiers == [.option, .shift]) {
                    if !isAutorepeat {
                        state.isSwitcherActive = true
                        return (true, .switcherOpenOrStep(backwards: modifiers.contains(.shift)))
                    }
                    return (true, nil)
                }

                if code == UInt16(kVK_ANSI_Grave) && (modifiers == [.option] || modifiers == [.option, .shift]) {
                    if !isAutorepeat {
                        state.isSwitcherActive = true
                        return (true, .switcherOpenSlotStack(backwards: modifiers.contains(.shift)))
                    }
                    return (true, nil)
                }

                if let action = state.bindings.action(matching: code, modifiers: modifiers) {
                    return (true, isAutorepeat ? nil : .snapAction(action))
                }
                return (false, nil)

            case .leftMouseDown:
                // Safety: recover immediately if a previous throw missed mouseUp.
                if state.isThrowArmed {
                    state.isThrowArmed = false
                    return (false, .throwCancel)
                }

                // Clicking outside the visible HUD dismisses it and passes the click straight through.
                if state.isSwitcherActive {
                    let insideHUD = state.hudAXFrame?.contains(location) ?? false
                    if !insideHUD {
                        state.isSwitcherActive = false
                        state.hudAXFrame = nil
                        return (false, .switcherCancel)
                    }
                    return (false, nil)
                }

                guard !state.isRecordingShortcut else { return (false, nil) }

                // Never intercept clicks outside any display's usable visible area (menu bar / Dock).
                let insideVisibleDisplay =
                    state.displayVisibleFrames.isEmpty
                    || state.displayVisibleFrames.contains(where: { $0.contains(location) })

                if insideVisibleDisplay && modifiers == state.bindings.throwModifier.modifiers {
                    state.isThrowArmed = true
                    state.isPassiveMouseDown = false
                    return (true, .throwBegin(location))
                }

                // Passive observation for native titlebar drag + Option-to-snap (never swallows click).
                if insideVisibleDisplay {
                    state.isPassiveMouseDown = true
                    return (false, .passiveMouseDown(location, modifiers))
                }
                return (false, nil)

            case .leftMouseDragged:
                if state.isThrowArmed {
                    return (true, .throwDrag(location))
                }
                if state.isPassiveMouseDown {
                    return (false, .passiveMouseDrag(location, modifiers))
                }
                return (false, nil)

            case .leftMouseUp:
                if state.isThrowArmed {
                    state.isThrowArmed = false
                    return (true, .throwEnd(location))
                }
                if state.isPassiveMouseDown {
                    state.isPassiveMouseDown = false
                    return (false, .passiveMouseUp(location, modifiers))
                }
                return (false, nil)

            default:
                return (false, nil)
            }
        }

        if let dispatchEvent {
            onEvent(dispatchEvent)
        }
        return swallow
    }

    private static func digitNumber(for keyCode: Int) -> Int {
        switch keyCode {
        case kVK_ANSI_1: 1
        case kVK_ANSI_2: 2
        case kVK_ANSI_3: 3
        case kVK_ANSI_4: 4
        case kVK_ANSI_5: 5
        case kVK_ANSI_6: 6
        case kVK_ANSI_7: 7
        case kVK_ANSI_8: 8
        case kVK_ANSI_9: 9
        default: 0
        }
    }

    private func handleTapDisabled(type: CGEventType) -> Bool {
        let shouldTripBreaker: Bool = stateLock.withLock { state in
            state.isThrowArmed = false
            state.isPassiveMouseDown = false
            state.isSwitcherActive = false
            state.hudAXFrame = nil

            guard type == .tapDisabledByTimeout else { return false }
            let now = CFAbsoluteTimeGetCurrent()
            state.recentTimeouts = state.recentTimeouts.filter { now - $0 < 5.0 }
            state.recentTimeouts.append(now)
            return state.recentTimeouts.count >= 3
        }

        if shouldTripBreaker {
            onEvent(.tapCircuitBreakerTripped)
            stop()
            return false
        }

        handlesLock.withLock { handles in
            if let tap = handles.tap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
        }
        onEvent(.throwCancel)
        onEvent(.switcherCancel)
        return false
    }
}

/// Main-actor coordinator owning the dedicated background `EventTapWorker` and executing
/// all AppKit / `AXUIElement` actions asynchronously off the event-tap path.
@MainActor
final class GlobalInputMonitor {
    private struct ActiveThrow {
        let capturedWindow: CapturedWindow
        let cursorOrigin: CGPoint
        let initialWindowOrigin: CGPoint
        let restoreEnhancedUI: Bool
        var targetDisplay: DisplayInfo
    }

    private struct PassiveTitlebarDrag {
        let capturedWindow: CapturedWindow
        let initialFrame: CGRect
        var hasWindowMoved: Bool
        var lastCursorLocation: CGPoint
        var lastModifiers: ModifierFlags
        var previewTarget: SnapTarget?
        var previewDisplay: DisplayInfo?
    }

    private let windowController: AXWindowController
    private let shortcutStore: ShortcutStore
    private let switcherController: WindowSwitcherController
    private let previewOverlay = SnapPreviewOverlay()

    private var worker: EventTapWorker?
    private var screenObserver: NSObjectProtocol?

    private var activeThrow: ActiveThrow?
    private var pendingDragLocation: CGPoint?
    private var isDragUpdateScheduled = false

    private var passiveDrag: PassiveTitlebarDrag?
    private var pendingPassiveDrag: (location: CGPoint, modifiers: ModifierFlags)?
    private var isPassiveDragUpdateScheduled = false

    /// Set to `true` while the Shortcuts window is recording a new key combo so events pass through.
    var isRecordingShortcut = false {
        didSet {
            let value = isRecordingShortcut
            worker?.updateState { $0.isRecordingShortcut = value }
        }
    }

    var isRunning: Bool {
        worker?.isRunning ?? false
    }

    init(
        windowController: AXWindowController,
        shortcutStore: ShortcutStore,
        switcherController: WindowSwitcherController
    ) {
        self.windowController = windowController
        self.shortcutStore = shortcutStore
        self.switcherController = switcherController

        self.switcherController.onHUDStateChanged = { [weak self] visible, axFrame in
            self?.worker?.updateState { state in
                state.isSwitcherActive = visible
                state.hudAXFrame = axFrame
            }
        }

        self.shortcutStore.onChange = { [weak self] in
            guard let self else { return }
            let updated = self.shortcutStore.bindings
            let totalZones = DisplayProvider.workspaceZones(for: updated).count
            self.worker?.updateState { state in
                state.bindings = updated
                state.totalWorkspaceZoneCount = totalZones
            }
        }

        self.screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refreshCachedDisplays()
            }
        }
    }

    /// Starts the dedicated background `CGEventTap` thread if Accessibility is granted.
    @discardableResult
    func startIfNeeded() -> Bool {
        if let worker, worker.isRunning { return true }
        guard Permissions.isAccessibilityGranted else { return false }

        let displays = DisplayProvider.currentDisplays()
        let totalZones = WorkspaceZoneMap.build(displays: displays) { display in
            shortcutStore.bindings.screenLayout(forDisplayID: display.id)
        }.count

        let initialState = TapSharedState(
            isRecordingShortcut: isRecordingShortcut,
            isSwitcherActive: switcherController.isVisible,
            isThrowArmed: false,
            bindings: shortcutStore.bindings,
            hudAXFrame: nil,
            displayVisibleFrames: displays.map(\.visibleFrame),
            totalWorkspaceZoneCount: totalZones
        )

        let newWorker = EventTapWorker(initialState: initialState) { [weak self] event in
            DispatchQueue.main.async { [weak self] in
                self?.handleDispatchedEvent(event)
            }
        }

        guard newWorker.start() else {
            print("[altSquare] Failed to start background CGEventTap.")
            fflush(stdout)
            return false
        }

        worker = newWorker
        print("[altSquare] Dedicated background CGEventTap active.")
        fflush(stdout)
        return true
    }

    func stop() {
        cancelActiveThrow()
        cancelPassiveDrag()
        switcherController.cancel()
        worker?.stop()
        worker = nil

        if let observer = screenObserver {
            NotificationCenter.default.removeObserver(observer)
            screenObserver = nil
        }
    }

    private func refreshCachedDisplays() {
        let displays = DisplayProvider.currentDisplays()
        let frames = displays.map(\.visibleFrame)
        let totalZones = WorkspaceZoneMap.build(displays: displays) { display in
            shortcutStore.bindings.screenLayout(forDisplayID: display.id)
        }.count
        worker?.updateState { state in
            state.displayVisibleFrames = frames
            state.totalWorkspaceZoneCount = totalZones
        }
    }

    // MARK: - Main-Actor Execution of Dispatched Events

    private func handleDispatchedEvent(_ event: TapDispatchEvent) {
        switch event {
        case let .switcherOpenOrStep(backwards):
            switcherController.handleTab(backwards: backwards)

        case let .switcherOpenSlotStack(backwards):
            switcherController.handleSlotTab(backwards: backwards)

        case .switcherToggleSlotFilter:
            switcherController.toggleSlotFilter()

        case .switcherStepForward:
            switcherController.stepForward()

        case .switcherStepBackward:
            switcherController.stepBackward()

        case let .switcherCommit(snapAction):
            switcherController.commitCurrent(snappingTo: snapAction)

        case let .switcherCommitZone(globalNumber):
            switcherController.commitCurrent(globalZoneNumber: globalNumber)

        case .switcherCancel:
            switcherController.cancel()

        case let .snapAction(action):
            let bindings = shortcutStore.bindings
            print("[altSquare] Hotkey fired: \(action.displayName)")
            fflush(stdout)
            windowController.perform(action) { display in
                bindings.screenLayout(forDisplayID: display.id)
            }

        case let .throwBegin(location):
            beginThrow(at: location)

        case let .throwDrag(location):
            pendingDragLocation = location
            if !isDragUpdateScheduled {
                isDragUpdateScheduled = true
                DispatchQueue.main.async { [weak self] in
                    self?.processCoalescedDrag()
                }
            }

        case let .throwEnd(location):
            pendingDragLocation = nil
            endThrow(at: location)

        case .throwCancel:
            cancelActiveThrow()

        case let .passiveMouseDown(location, modifiers):
            beginPassiveDrag(at: location, modifiers: modifiers)

        case let .passiveMouseDrag(location, modifiers):
            pendingPassiveDrag = (location, modifiers)
            if !isPassiveDragUpdateScheduled {
                isPassiveDragUpdateScheduled = true
                DispatchQueue.main.async { [weak self] in
                    self?.processCoalescedPassiveDrag()
                }
            }

        case let .passiveFlagsChanged(modifiers, location):
            updatePassiveDragModifiers(modifiers, at: location)

        case let .passiveMouseUp(location, modifiers):
            pendingPassiveDrag = nil
            endPassiveDrag(at: location, modifiers: modifiers)

        case .passiveCancel:
            cancelPassiveDrag()

        case .tapCircuitBreakerTripped:
            print("[altSquare] CGEventTap circuit breaker tripped — stopped tap to protect macOS responsiveness.")
            fflush(stdout)
            cancelActiveThrow()
            cancelPassiveDrag()
            switcherController.cancel()
            worker = nil
        }
    }

    // MARK: - Window Throw Execution

    private func beginThrow(at location: CGPoint) {
        guard let captured = windowController.window(at: location),
              let initialFrame = windowController.frame(of: captured),
              let display = DisplayProvider.display(containing: location)
        else {
            worker?.updateState { $0.isThrowArmed = false }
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
        guard var throwState = activeThrow,
              let location = pendingDragLocation
        else {
            return
        }

        if (NSEvent.pressedMouseButtons & 1) == 0 {
            worker?.updateState { $0.isThrowArmed = false }
            endThrow(at: location)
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
            let layout = shortcutStore.bindings.screenLayout(forDisplayID: throwState.targetDisplay.id)
            let target: SnapTarget
            switch action {
            case .fullscreen:
                target = .fullscreen
            case .leftHalf:
                target = layout.zones.first.map(SnapTarget.zone) ?? .fullscreen
            case .rightHalf:
                target = layout.zones.last.map(SnapTarget.zone) ?? .fullscreen
            }
            let targetFrame = target.frame(in: throwState.targetDisplay.visibleFrame)
            previewOverlay.show(axFrame: targetFrame, title: target.displayName)
        } else {
            previewOverlay.hide()
        }
    }

    private func endThrow(at location: CGPoint) {
        guard let throwState = activeThrow else {
            previewOverlay.hide()
            return
        }

        activeThrow = nil
        previewOverlay.hide()

        let finalDisplay = DisplayProvider.display(containing: location) ?? throwState.targetDisplay
        let finalAction = ThrowGesture.action(from: throwState.cursorOrigin, to: location)

        if let finalAction {
            let layout = shortcutStore.bindings.screenLayout(forDisplayID: finalDisplay.id)
            windowController.perform(
                finalAction,
                on: throwState.capturedWindow,
                targetDisplay: finalDisplay,
                raiseAfterSnap: true,
                layout: layout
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

    // MARK: - Passive Titlebar Drag + Option-to-Snap

    private func beginPassiveDrag(at location: CGPoint, modifiers: ModifierFlags) {
        passiveDrag = nil
        pendingPassiveDrag = nil

        guard let captured = windowController.window(at: location),
              let frame = windowController.frame(of: captured)
        else {
            return
        }

        passiveDrag = PassiveTitlebarDrag(
            capturedWindow: captured,
            initialFrame: frame,
            hasWindowMoved: false,
            lastCursorLocation: location,
            lastModifiers: modifiers,
            previewTarget: nil,
            previewDisplay: nil
        )
    }

    private func processCoalescedPassiveDrag() {
        isPassiveDragUpdateScheduled = false
        guard var drag = passiveDrag,
              let pending = pendingPassiveDrag
        else {
            return
        }

        drag.lastCursorLocation = pending.location
        drag.lastModifiers = pending.modifiers

        if !drag.hasWindowMoved {
            guard let currentFrame = windowController.frame(of: drag.capturedWindow) else {
                return
            }
            let movedDistance = hypot(
                currentFrame.origin.x - drag.initialFrame.origin.x,
                currentFrame.origin.y - drag.initialFrame.origin.y
            )
            let sizeUnchanged =
                abs(currentFrame.size.width - drag.initialFrame.size.width) <= 2
                && abs(currentFrame.size.height - drag.initialFrame.size.height) <= 2

            // Only engage once the window's position genuinely moved without resizing (proves titlebar drag).
            if movedDistance >= 4 && sizeUnchanged {
                drag.hasWindowMoved = true
            }
        }

        updatePassivePreview(for: &drag)
        passiveDrag = drag
    }

    private func updatePassiveDragModifiers(_ modifiers: ModifierFlags, at location: CGPoint) {
        guard var drag = passiveDrag else { return }
        drag.lastModifiers = modifiers
        drag.lastCursorLocation = location
        updatePassivePreview(for: &drag)
        passiveDrag = drag
    }

    private func updatePassivePreview(for drag: inout PassiveTitlebarDrag) {
        guard drag.hasWindowMoved, drag.lastModifiers == [.option] else {
            drag.previewTarget = nil
            drag.previewDisplay = nil
            if activeThrow == nil {
                previewOverlay.hide()
            }
            return
        }

        guard let display = DisplayProvider.display(containing: drag.lastCursorLocation) else {
            drag.previewTarget = nil
            drag.previewDisplay = nil
            previewOverlay.hide()
            return
        }

        let bindings = shortcutStore.bindings
        let layout = bindings.screenLayout(forDisplayID: display.id)
        let target = DragSnapZone.target(for: drag.lastCursorLocation, in: display.visibleFrame, layout: layout)
        drag.previewTarget = target
        drag.previewDisplay = display

        let allWorkspaceZones = DisplayProvider.workspaceZones(for: bindings)
        let zonesOnDisplay = WorkspaceZoneMap.zones(on: display.id, from: allWorkspaceZones)
        previewOverlay.showLayoutZones(
            displayVisibleAXFrame: display.visibleFrame,
            workspaceZonesOnDisplay: zonesOnDisplay,
            highlightedTarget: target
        )
    }

    private func endPassiveDrag(at location: CGPoint, modifiers: ModifierFlags) {
        guard var drag = passiveDrag else { return }
        passiveDrag = nil
        previewOverlay.hide()

        drag.lastCursorLocation = location
        drag.lastModifiers = modifiers

        guard drag.hasWindowMoved, modifiers == [.option] else { return }
        guard let display = DisplayProvider.display(containing: location) ?? drag.previewDisplay else { return }

        let layout = shortcutStore.bindings.screenLayout(forDisplayID: display.id)
        let target = DragSnapZone.target(for: location, in: display.visibleFrame, layout: layout)
        let captured = drag.capturedWindow

        // Brief settle delay lets macOS finish its native titlebar drag release before AX snaps the window.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { [weak self] in
            print("[altSquare] Option-Drag Snap: \(captured.appName) -> \(target.displayName)")
            fflush(stdout)
            self?.windowController.perform(
                target,
                on: captured,
                targetDisplay: display,
                raiseAfterSnap: true
            )
        }
    }

    private func cancelPassiveDrag() {
        pendingPassiveDrag = nil
        passiveDrag = nil
        if activeThrow == nil {
            previewOverlay.hide()
        }
    }
}
