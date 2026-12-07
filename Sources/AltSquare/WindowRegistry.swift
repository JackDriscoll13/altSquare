import AltSquareCore
import AppKit
import ApplicationServices
import CoreGraphics

struct LiveWindowEntry {
    let item: SwitcherItem
    let axElement: AXUIElement
    let app: NSRunningApplication
    let icon: NSImage?
    let frame: CGRect?
}

/// Discovers open windows via public Accessibility + CoreGraphics APIs and maintains MRU focus order.
@MainActor
final class WindowRegistry {
    private struct OnScreenWindowInfo {
        let windowID: UInt32
        let pid: pid_t
        let bounds: CGRect
        let zOrder: Int
    }

    private var mruCounter: Int = 0
    private var appMRUSequence: [pid_t: Int] = [:]
    private var windowMRUSequence: [String: Int] = [:]
    private var workspaceObserver: NSObjectProtocol?

    init() {
        workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else {
                return
            }
            let pid = app.processIdentifier
            MainActor.assumeIsolated {
                self?.recordAppActivation(pid: pid)
            }
        }
    }

    func stopObserving() {
        if let observer = workspaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
            workspaceObserver = nil
        }
    }

    private func recordAppActivation(pid: pid_t) {
        mruCounter += 1
        appMRUSequence[pid] = mruCounter
    }

    private func recordWindowFocus(id: String, pid: pid_t) {
        mruCounter += 1
        appMRUSequence[pid] = mruCounter
        windowMRUSequence[id] = mruCounter
    }

    /// Enumerates all regular user windows sorted in MRU order (visible front-to-back, then minimized/hidden),
    /// classifying each window's slot against its own display's active layout.
    func listWindows(layoutForDisplay: (DisplayInfo) -> ScreenLayoutPreset) -> [LiveWindowEntry] {
        guard Permissions.isAccessibilityGranted else { return [] }

        let selfPID = ProcessInfo.processInfo.processIdentifier
        let displays = DisplayProvider.currentDisplays()
        let onScreenWindows = fetchCGWindows(onScreenOnly: true)
        let allCGWindows = fetchCGWindows(onScreenOnly: false)
        var usedOnScreenIDs: Set<UInt32> = []
        var usedAllIDs: Set<UInt32> = []

        var entriesByID: [String: LiveWindowEntry] = [:]
        var sortInputs: [MRUOrder.SortInput] = []

        let regularApps = NSWorkspace.shared.runningApplications.filter { app in
            app.activationPolicy == .regular
                && !app.isTerminated
                && app.processIdentifier != selfPID
        }

        for app in regularApps {
            let pid = app.processIdentifier
            let appName = app.localizedName ?? "Unknown App"
            let appElement = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(appElement, 0.10)
            let axWindows = copyWindows(of: appElement)

            for (index, window) in axWindows.enumerated() {
                AXUIElementSetMessagingTimeout(window, 0.10)
                guard shouldIncludeWindow(window) else { continue }

                let title = copyStringAttribute(window, kAXTitleAttribute) ?? ""
                let isMinimized = copyBoolAttribute(window, kAXMinimizedAttribute) ?? false
                let isHidden = app.isHidden
                let frame = readFrame(of: window)

                // Match against on-screen CGWindowList for exact front-to-back Z-order.
                let matchedOnScreen = (!isMinimized && !isHidden)
                    ? matchCGWindow(pid: pid, frame: frame, candidates: onScreenWindows, excluding: usedOnScreenIDs)
                    : nil

                if let matchedOnScreen {
                    usedOnScreenIDs.insert(matchedOnScreen.windowID)
                    usedAllIDs.insert(matchedOnScreen.windowID)
                }

                // Also resolve CGWindowID for minimized/hidden windows so cached/SCKit thumbnails still match.
                let resolvedWindowID: UInt32?
                if let matchedOnScreen {
                    resolvedWindowID = matchedOnScreen.windowID
                } else if let matchedAny = matchCGWindow(pid: pid, frame: frame, candidates: allCGWindows, excluding: usedAllIDs) {
                    usedAllIDs.insert(matchedAny.windowID)
                    resolvedWindowID = matchedAny.windowID
                } else {
                    resolvedWindowID = nil
                }

                let stableID: String
                if let cgID = resolvedWindowID {
                    stableID = "cg:\(cgID)"
                } else {
                    stableID = "ax:\(pid):\(CFHash(window)):\(index)"
                }

                let slotLocation = (!isMinimized && !isHidden)
                    ? WindowSlotClassifier.classify(frame: frame, in: displays, layoutForDisplay: layoutForDisplay)
                    : nil

                let item = SwitcherItem(
                    id: stableID,
                    pid: pid,
                    windowID: resolvedWindowID,
                    appName: appName,
                    title: title,
                    isMinimized: isMinimized,
                    isHidden: isHidden,
                    slotLocation: slotLocation
                )

                let entry = LiveWindowEntry(
                    item: item,
                    axElement: window,
                    app: app,
                    icon: app.icon,
                    frame: frame
                )
                entriesByID[stableID] = entry

                let mruRank = windowMRUSequence[stableID] ?? appMRUSequence[pid]
                sortInputs.append(
                    MRUOrder.SortInput(
                        item: item,
                        zOrderIndex: matchedOnScreen?.zOrder,
                        mruSequence: mruRank
                    )
                )
            }
        }

        let orderedItems = MRUOrder.sort(sortInputs)
        return orderedItems.compactMap { entriesByID[$0.id] }
    }

    /// Raises and focuses the exact target window, unhiding its app or unminimizing the window if needed.
    func focus(_ entry: LiveWindowEntry) {
        if entry.app.isHidden {
            entry.app.unhide()
        }

        if entry.item.isMinimized || copyBoolAttribute(entry.axElement, kAXMinimizedAttribute) == true {
            AXUIElementSetAttributeValue(entry.axElement, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
        }

        AXUIElementSetAttributeValue(entry.axElement, kAXMainAttribute as CFString, kCFBooleanTrue)
        AXUIElementPerformAction(entry.axElement, kAXRaiseAction as CFString)
        entry.app.activate()

        recordWindowFocus(id: entry.item.id, pid: entry.item.pid)
    }

    /// Presses the window's native AX close button without activating/focusing it.
    @discardableResult
    func close(_ entry: LiveWindowEntry) -> Bool {
        AXUIElementSetMessagingTimeout(entry.axElement, 0.15)
        var closeButtonRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(entry.axElement, kAXCloseButtonAttribute as CFString, &closeButtonRef) == .success,
              let ref = closeButtonRef,
              CFGetTypeID(ref) == AXUIElementGetTypeID()
        else {
            return false
        }
        let closeButton = ref as! AXUIElement
        AXUIElementSetMessagingTimeout(closeButton, 0.15)
        return AXUIElementPerformAction(closeButton, kAXPressAction as CFString) == .success
    }

    /// Toggles minimized state on the window without focusing it, returning the new minimized state.
    func toggleMinimize(_ entry: LiveWindowEntry) -> Bool {
        AXUIElementSetMessagingTimeout(entry.axElement, 0.15)
        let currentlyMinimized = copyBoolAttribute(entry.axElement, kAXMinimizedAttribute) ?? entry.item.isMinimized
        let nextMinimized = !currentlyMinimized
        AXUIElementSetAttributeValue(
            entry.axElement,
            kAXMinimizedAttribute as CFString,
            nextMinimized ? kCFBooleanTrue : kCFBooleanFalse
        )
        return nextMinimized
    }

    // MARK: - Window Filtering & Matching

    private func shouldIncludeWindow(_ window: AXUIElement) -> Bool {
        let role = copyStringAttribute(window, kAXRoleAttribute)
        guard role == kAXWindowRole else { return false }

        let subrole = copyStringAttribute(window, kAXSubroleAttribute)
        if subrole == "AXDesktop" || subrole == "AXSystemDialog" || subrole == "AXFloatingWindow" || subrole == "AXUnknown" {
            return false
        }

        // Skip tiny invisible helper windows (e.g. Chromium/Electron off-screen helpers).
        if let size = readSize(of: window) {
            if size.width < 80 || size.height < 60 {
                return false
            }
        }

        return true
    }

    private func fetchCGWindows(onScreenOnly: Bool) -> [OnScreenWindowInfo] {
        let options: CGWindowListOption = onScreenOnly
            ? [.optionOnScreenOnly, .excludeDesktopElements]
            : [.excludeDesktopElements]
        guard let rawList = CGWindowListCopyWindowInfo(
            options,
            kCGNullWindowID
        ) as? [[String: Any]] else {
            return []
        }

        var result: [OnScreenWindowInfo] = []
        var zOrder = 0

        for dict in rawList {
            guard let layer = dict[kCGWindowLayer as String] as? Int, layer == 0,
                  let windowID = dict[kCGWindowNumber as String] as? UInt32,
                  let pid = dict[kCGWindowOwnerPID as String] as? pid_t,
                  let boundsDict = dict[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict)
            else {
                continue
            }

            guard bounds.width >= 80, bounds.height >= 60 else { continue }

            result.append(OnScreenWindowInfo(windowID: windowID, pid: pid, bounds: bounds, zOrder: zOrder))
            zOrder += 1
        }

        return result
    }

    private func matchCGWindow(
        pid: pid_t,
        frame: CGRect?,
        candidates: [OnScreenWindowInfo],
        excluding usedIDs: Set<UInt32>
    ) -> OnScreenWindowInfo? {
        let samePID = candidates.filter { $0.pid == pid && !usedIDs.contains($0.windowID) }
        guard !samePID.isEmpty else { return nil }

        guard let frame else {
            return samePID.first
        }

        // Pick the candidate with closest matching bounds (within small tolerance for shadows/borders).
        var best: OnScreenWindowInfo?
        var bestScore = CGFloat.greatestFiniteMagnitude

        for candidate in samePID {
            let delta =
                abs(candidate.bounds.origin.x - frame.origin.x)
                + abs(candidate.bounds.origin.y - frame.origin.y)
                + abs(candidate.bounds.size.width - frame.size.width)
                + abs(candidate.bounds.size.height - frame.size.height)
            if delta < bestScore {
                bestScore = delta
                best = candidate
            }
        }

        // Accept close geometric match, or fallback to first unused window of same PID if only 1 exists.
        if let best, bestScore <= 40 {
            return best
        }
        return samePID.count == 1 ? samePID.first : nil
    }

    // MARK: - AX Helpers

    private func copyWindows(of appElement: AXUIElement) -> [AXUIElement] {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &value) == .success,
              let array = value as? [AXUIElement]
        else {
            return []
        }
        return array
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
}
