import AltSquareCore
import AppKit
import ApplicationServices

/// Coordinates window discovery, MRU selection state, slot-aware stacking (`Opt + \`` and `S` toggle),
/// live `ScreenCaptureKit` preview thumbnails, configurable HUD layouts, and direct placement.
@MainActor
final class WindowSwitcherController {
    private let registry: WindowRegistry
    private let windowController: AXWindowController
    private let shortcutStore: ShortcutStore
    private let thumbnailProvider = WindowThumbnailProvider()
    private let hud = SwitcherHUD()

    private var state = SwitcherState()
    private var allEntries: [LiveWindowEntry] = []
    private var entries: [LiveWindowEntry] = []
    private var workspaceZones: [WorkspaceZone] = []
    private var activeSlotFilter: WindowSlotLocation?
    private var activeLayout: SwitcherLayout = .horizontalThumbnails
    private var previewTask: Task<Void, Never>?
    private var prewarmTask: Task<Void, Never>?

    var isVisible: Bool {
        state.isVisible
    }

    /// Notifies `GlobalInputMonitor` whenever the HUD visibility or AX bounds change.
    var onHUDStateChanged: ((Bool, CGRect?) -> Void)?

    init(
        registry: WindowRegistry,
        windowController: AXWindowController,
        shortcutStore: ShortcutStore
    ) {
        self.registry = registry
        self.windowController = windowController
        self.shortcutStore = shortcutStore
        self.hud.onSelectIndex = { [weak self] index in
            self?.commit(index: index)
        }
        self.hud.onHoverIndex = { [weak self] index in
            self?.hover(index: index)
        }
        self.hud.onCloseIndex = { [weak self] index in
            self?.closeWindow(at: index)
        }
        self.hud.onToggleMinimizeIndex = { [weak self] index in
            self?.toggleMinimizeWindow(at: index)
        }
        self.hud.onSnapZoneIndex = { [weak self] rowIndex, globalZoneNumber in
            self?.commit(index: rowIndex, globalZoneNumber: globalZoneNumber)
        }
    }

    /// Handles `Opt + Tab` (or `Opt + Shift + Tab`): opens all-windows HUD if closed, otherwise steps selection.
    func handleTab(backwards: Bool) {
        if !state.isVisible {
            openHUD(slotOnly: false, backwards: backwards)
        } else {
            step(backwards: backwards)
        }
    }

    /// Handles `Opt + \`` (or `Opt + Shift + \``): opens HUD filtered to the front window's snapped slot stack,
    /// or steps selection if the HUD is already open.
    func handleSlotTab(backwards: Bool) {
        if !state.isVisible {
            openHUD(slotOnly: true, backwards: backwards)
        } else {
            step(backwards: backwards)
        }
    }

    /// Toggles between showing all windows and filtering to only windows stacked in the highlighted window's slot.
    func toggleSlotFilter() {
        guard state.isVisible else { return }

        let currentID = currentSelectedEntry()?.item.id

        if activeSlotFilter != nil {
            // Return to all windows while keeping focus on the currently highlighted window.
            activeSlotFilter = nil
            entries = allEntries
            state.replaceItems(entries.map(\.item), preserving: currentID)
            hud.show(
                entries: entries,
                selectedIndex: state.selectedIndex,
                layout: activeLayout,
                workspaceZones: workspaceZones,
                headerText: nil
            )
            onHUDStateChanged?(true, hud.currentAXFrame)
            startThumbnailsForSession()
            return
        }

        // Filter to the currently highlighted window's snapped slot (falling back to frontmost window's slot).
        let candidateLocation = currentSelectedEntry()?.item.slotLocation ?? allEntries.first?.item.slotLocation
        guard let location = candidateLocation, location.slot.isSnappedSlot else {
            return
        }

        let filteredItems = WindowSlotClassifier.windows(in: location, from: allEntries.map(\.item))
        guard !filteredItems.isEmpty else { return }

        let allowedIDs = Set(filteredItems.map(\.id))
        let filteredEntries = allEntries.filter { allowedIDs.contains($0.item.id) }
        guard !filteredEntries.isEmpty else { return }

        activeSlotFilter = location
        entries = filteredEntries
        state.replaceItems(entries.map(\.item), preserving: currentID)
        let header = "\(location.slot.stackTitle) · \(entries.count) window\(entries.count == 1 ? "" : "s") (S for all)"
        hud.show(
            entries: entries,
            selectedIndex: state.selectedIndex,
            layout: activeLayout,
            workspaceZones: workspaceZones,
            headerText: header
        )
        onHUDStateChanged?(true, hud.currentAXFrame)
        startThumbnailsForSession()
    }

    func stepForward() {
        step(backwards: false)
    }

    func stepBackward() {
        step(backwards: true)
    }

    /// Commits the highlighted window, focusing it and optionally snapping it to a `SnapTarget` on `overrideDisplay`.
    func commitCurrent(target snapTarget: SnapTarget? = nil, onDisplay overrideDisplay: DisplayInfo? = nil) {
        guard state.isVisible else { return }
        stopPreviewTasks()

        let chosen = state.commit()
        let snapshot = entries
        let targetDisplay = overrideDisplay ?? hud.targetDisplay
        allEntries = []
        entries = []
        workspaceZones = []
        activeSlotFilter = nil
        hud.hide()
        onHUDStateChanged?(false, nil)

        guard let chosen, let entry = snapshot.first(where: { $0.item.id == chosen.id }) else {
            return
        }

        if let snapTarget {
            print("[altSquare] Switcher -> \(entry.item.appName): \(entry.item.displayTitle) [\(snapTarget.displayName)]")
        } else {
            print("[altSquare] Switcher -> \(entry.item.appName): \(entry.item.displayTitle)")
        }
        fflush(stdout)

        registry.focus(entry)

        if let snapTarget {
            let captured = CapturedWindow(
                window: entry.axElement,
                appElement: AXUIElementCreateApplication(entry.item.pid),
                pid: entry.item.pid,
                appName: entry.item.appName
            )
            let needsRestoreDelay = entry.item.isMinimized || entry.item.isHidden
            if needsRestoreDelay {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
                    self?.windowController.perform(
                        snapTarget,
                        on: captured,
                        targetDisplay: targetDisplay,
                        raiseAfterSnap: true
                    )
                }
            } else {
                windowController.perform(
                    snapTarget,
                    on: captured,
                    targetDisplay: targetDisplay,
                    raiseAfterSnap: true
                )
            }
        }
    }

    /// Commits the highlighted window snapped to a `SnapAction` resolved against the HUD monitor's screen layout.
    func commitCurrent(snappingTo snapAction: SnapAction?) {
        guard let snapAction else {
            commitCurrent(target: nil)
            return
        }
        let layout = shortcutStore.bindings.screenLayout(forDisplayID: hud.targetDisplay?.id)
        let zones = layout.zones
        let target: SnapTarget
        switch snapAction {
        case .fullscreen:
            target = .fullscreen
        case .leftHalf:
            target = zones.first.map(SnapTarget.zone) ?? .fullscreen
        case .rightHalf:
            target = zones.last.map(SnapTarget.zone) ?? .fullscreen
        }
        commitCurrent(target: target)
    }

    /// Commits the highlighted window snapped directly into 1-based `globalZoneNumber` (cross-monitor!).
    func commitCurrent(globalZoneNumber: Int) {
        guard let match = workspaceZones.first(where: { $0.globalNumber == globalZoneNumber }) else {
            return
        }
        commitCurrent(target: .zone(match.zone), onDisplay: match.display)
    }

    func commit(index: Int, snappingTo snapAction: SnapAction? = nil) {
        guard state.isVisible else { return }
        state.select(index: index)
        commitCurrent(snappingTo: snapAction)
    }

    func commit(index: Int, globalZoneNumber: Int) {
        guard state.isVisible else { return }
        state.select(index: index)
        commitCurrent(globalZoneNumber: globalZoneNumber)
    }

    func hover(index: Int) {
        guard state.isVisible, entries.indices.contains(index), state.selectedIndex != index else {
            return
        }
        state.select(index: index)
        hud.updateSelection(selectedIndex: state.selectedIndex, fromKeyboard: false)
        if activeLayout == .verticalWithPreview {
            loadSidePreviewForCurrentSelection()
        }
    }

    func closeWindow(at index: Int) {
        guard state.isVisible, entries.indices.contains(index) else { return }
        let target = entries[index]
        guard registry.close(target) else { return }

        allEntries.removeAll { $0.item.id == target.item.id }
        entries.remove(at: index)

        if !state.remove(id: target.item.id) {
            stopPreviewTasks()
            allEntries = []
            entries = []
            activeSlotFilter = nil
            hud.hide()
            onHUDStateChanged?(false, nil)
            return
        }

        let header = activeSlotFilter.map {
            "\($0.slot.stackTitle) · \(entries.count) window\(entries.count == 1 ? "" : "s") (S for all)"
        }
        hud.show(
            entries: entries,
            selectedIndex: state.selectedIndex,
            layout: activeLayout,
            workspaceZones: workspaceZones,
            headerText: header,
            resetHoverGate: false
        )
        onHUDStateChanged?(true, hud.currentAXFrame)
        startThumbnailsForSession()
    }

    func toggleMinimizeWindow(at index: Int) {
        guard state.isVisible, entries.indices.contains(index) else { return }
        let target = entries[index]
        let nowMinimized = registry.toggleMinimize(target)

        let updatedItem = SwitcherItem(
            id: target.item.id,
            pid: target.item.pid,
            windowID: target.item.windowID,
            appName: target.item.appName,
            title: target.item.title,
            isMinimized: nowMinimized,
            isHidden: target.item.isHidden,
            slotLocation: nowMinimized ? nil : target.item.slotLocation
        )
        let updatedEntry = LiveWindowEntry(
            item: updatedItem,
            axElement: target.axElement,
            app: target.app,
            icon: target.icon,
            frame: target.frame
        )

        entries[index] = updatedEntry
        if let allIdx = allEntries.firstIndex(where: { $0.item.id == target.item.id }) {
            allEntries[allIdx] = updatedEntry
        }

        state.replaceItems(entries.map(\.item), preserving: currentSelectedEntry()?.item.id)
        let header = activeSlotFilter.map {
            "\($0.slot.stackTitle) · \(entries.count) window\(entries.count == 1 ? "" : "s") (S for all)"
        }
        hud.show(
            entries: entries,
            selectedIndex: state.selectedIndex,
            layout: activeLayout,
            workspaceZones: workspaceZones,
            headerText: header,
            resetHoverGate: false
        )
        onHUDStateChanged?(true, hud.currentAXFrame)
        startThumbnailsForSession()
    }

    func cancel() {
        guard state.isVisible else {
            onHUDStateChanged?(false, nil)
            return
        }
        stopPreviewTasks()
        state.cancel()
        allEntries = []
        entries = []
        workspaceZones = []
        activeSlotFilter = nil
        hud.hide()
        onHUDStateChanged?(false, nil)
    }

    // MARK: - Opening & Stepping

    private func openHUD(slotOnly: Bool, backwards: Bool) {
        let bindings = shortcutStore.bindings
        let discovered = registry.listWindows { display in
            bindings.screenLayout(forDisplayID: display.id)
        }
        guard !discovered.isEmpty else {
            onHUDStateChanged?(false, nil)
            return
        }

        allEntries = discovered
        workspaceZones = DisplayProvider.workspaceZones(for: bindings)
        activeSlotFilter = nil
        var headerText: String?

        if slotOnly, let frontSlot = discovered.first?.item.slotLocation, frontSlot.slot.isSnappedSlot {
            let matchingItems = WindowSlotClassifier.windows(in: frontSlot, from: discovered.map(\.item))
            if matchingItems.count >= 2 {
                let matchingIDs = Set(matchingItems.map(\.id))
                entries = discovered.filter { matchingIDs.contains($0.item.id) }
                activeSlotFilter = frontSlot
                headerText = "\(frontSlot.slot.stackTitle) · \(entries.count) windows (S for all)"
            } else {
                entries = discovered
                headerText = "Only 1 window in \(frontSlot.slot.stackTitle) — showing all"
            }
        } else if slotOnly {
            entries = discovered
            headerText = "Front window isn't in a snapped slot — showing all"
        } else {
            entries = discovered
        }

        let items = entries.map(\.item)
        guard state.open(with: items, backwards: backwards) else {
            onHUDStateChanged?(false, nil)
            return
        }

        activeLayout = bindings.switcherLayout
        hud.show(
            entries: entries,
            selectedIndex: state.selectedIndex,
            layout: activeLayout,
            workspaceZones: workspaceZones,
            headerText: headerText
        )
        onHUDStateChanged?(true, hud.currentAXFrame)
        startThumbnailsForSession()
    }

    private func step(backwards: Bool) {
        guard state.isVisible else { return }
        if backwards {
            state.selectPrevious()
        } else {
            state.selectNext()
        }
        hud.updateSelection(selectedIndex: state.selectedIndex)
        if activeLayout == .verticalWithPreview {
            loadSidePreviewForCurrentSelection()
        }
    }

    // MARK: - Live Preview Capture (Strictly Serial to Never Overload WindowServer)

    private func startThumbnailsForSession() {
        stopPreviewTasks()

        switch activeLayout {
        case .compactList:
            return
        case .verticalWithPreview:
            startVerticalSidePreviewSession()
        case .horizontalThumbnails:
            startHorizontalGridPreviewSession()
        }
    }

    private func startVerticalSidePreviewSession() {
        guard let selectedEntry = currentSelectedEntry() else { return }

        let granted = Permissions.isScreenRecordingGranted
        hud.updateSidePreview(for: selectedEntry, cgImage: nil, screenRecordingGranted: granted)
        guard granted else { return }

        let selectedID = selectedEntry.item.id
        let selectedWindowID = selectedEntry.item.windowID
        let prewarmWindowIDs = entries.prefix(6).compactMap(\.item.windowID)

        previewTask = Task { [weak self] in
            guard let self else { return }

            if let windowID = selectedWindowID,
               let cached = await self.thumbnailProvider.cachedImage(for: windowID),
               !Task.isCancelled,
               self.currentSelectedEntry()?.item.id == selectedID {
                self.hud.updateSidePreview(for: selectedEntry, cgImage: cached, screenRecordingGranted: true)
            }

            await self.thumbnailProvider.beginSession()
            guard !Task.isCancelled else { return }

            if let windowID = selectedWindowID,
               let live = await self.thumbnailProvider.captureThumbnail(for: windowID, maxDimension: 720),
               !Task.isCancelled,
               self.currentSelectedEntry()?.item.id == selectedID {
                self.hud.updateSidePreview(for: selectedEntry, cgImage: live, screenRecordingGranted: true)
            }

            self.prewarmTask = Task { [weak self] in
                guard let self else { return }
                for windowID in prewarmWindowIDs where windowID != selectedWindowID {
                    guard !Task.isCancelled, self.state.isVisible else { return }
                    _ = await self.thumbnailProvider.captureThumbnail(for: windowID, maxDimension: 720)
                }
            }
        }
    }

    private func loadSidePreviewForCurrentSelection() {
        previewTask?.cancel()
        guard let selectedEntry = currentSelectedEntry() else { return }

        let granted = Permissions.isScreenRecordingGranted
        let selectedID = selectedEntry.item.id

        guard granted, let windowID = selectedEntry.item.windowID else {
            hud.updateSidePreview(for: selectedEntry, cgImage: nil, screenRecordingGranted: granted)
            return
        }

        previewTask = Task { [weak self] in
            guard let self else { return }

            if let cached = await self.thumbnailProvider.cachedImage(for: windowID) {
                guard !Task.isCancelled, self.currentSelectedEntry()?.item.id == selectedID else { return }
                self.hud.updateSidePreview(for: selectedEntry, cgImage: cached, screenRecordingGranted: true)
            } else {
                self.hud.updateSidePreview(for: selectedEntry, cgImage: nil, screenRecordingGranted: true)
            }

            if let fresh = await self.thumbnailProvider.captureThumbnail(for: windowID, maxDimension: 720),
               !Task.isCancelled,
               self.currentSelectedEntry()?.item.id == selectedID {
                self.hud.updateSidePreview(for: selectedEntry, cgImage: fresh, screenRecordingGranted: true)
            }
        }
    }

    private func startHorizontalGridPreviewSession() {
        guard Permissions.isScreenRecordingGranted else { return }

        let targets: [(entryID: String, windowID: UInt32)] = entries.prefix(15).compactMap { entry in
            guard let windowID = entry.item.windowID else { return nil }
            return (entry.item.id, windowID)
        }
        guard !targets.isEmpty else { return }

        let selectedID = currentSelectedEntry()?.item.id
        let orderedTargets = targets.sorted { lhs, rhs in
            if lhs.entryID == selectedID { return true }
            if rhs.entryID == selectedID { return false }
            return false
        }

        let provider = thumbnailProvider
        previewTask = Task { [weak self] in
            guard let self else { return }

            let cachedMap = await provider.cachedImages(for: orderedTargets.map(\.windowID))
            guard !Task.isCancelled, self.state.isVisible else { return }
            for target in orderedTargets {
                if let cached = cachedMap[target.windowID] {
                    self.hud.updateGridThumbnail(forEntryID: target.entryID, cgImage: cached)
                }
            }

            await provider.beginSession()
            guard !Task.isCancelled, self.state.isVisible else { return }

            for target in orderedTargets {
                guard !Task.isCancelled, self.state.isVisible else { return }
                if let image = await provider.captureThumbnail(for: target.windowID, maxDimension: 400) {
                    guard !Task.isCancelled, self.state.isVisible else { return }
                    self.hud.updateGridThumbnail(forEntryID: target.entryID, cgImage: image)
                }
                await Task.yield()
            }
        }
    }

    private func stopPreviewTasks() {
        previewTask?.cancel()
        previewTask = nil
        prewarmTask?.cancel()
        prewarmTask = nil
        let provider = thumbnailProvider
        Task {
            await provider.endSession()
        }
    }

    private func currentSelectedEntry() -> LiveWindowEntry? {
        guard state.isVisible, entries.indices.contains(state.selectedIndex) else { return nil }
        return entries[state.selectedIndex]
    }
}
