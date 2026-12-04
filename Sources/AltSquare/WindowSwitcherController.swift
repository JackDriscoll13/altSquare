import AltSquareCore
import AppKit
import ApplicationServices

/// Coordinates window discovery, MRU selection state, live `ScreenCaptureKit` preview thumbnails,
/// configurable HUD layouts, and direct placement (Left Half / Right Half / Fullscreen).
@MainActor
final class WindowSwitcherController {
    private let registry: WindowRegistry
    private let windowController: AXWindowController
    private let shortcutStore: ShortcutStore
    private let thumbnailProvider = WindowThumbnailProvider()
    private let hud = SwitcherHUD()

    private var state = SwitcherState()
    private var entries: [LiveWindowEntry] = []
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
    }

    /// Handles `Opt + Tab` (or `Opt + Shift + Tab`): opens HUD if closed, otherwise steps selection.
    func handleTab(backwards: Bool) {
        if !state.isVisible {
            let discovered = registry.listWindows()
            guard !discovered.isEmpty else {
                onHUDStateChanged?(false, nil)
                return
            }

            entries = discovered
            let items = discovered.map(\.item)
            guard state.open(with: items, backwards: backwards) else {
                onHUDStateChanged?(false, nil)
                return
            }

            activeLayout = shortcutStore.bindings.switcherLayout
            hud.show(entries: entries, selectedIndex: state.selectedIndex, layout: activeLayout)
            onHUDStateChanged?(true, hud.currentAXFrame)
            startThumbnailsForSession()
        } else {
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
    }

    func stepForward() {
        guard state.isVisible else { return }
        state.selectNext()
        hud.updateSelection(selectedIndex: state.selectedIndex)
        if activeLayout == .verticalWithPreview {
            loadSidePreviewForCurrentSelection()
        }
    }

    func stepBackward() {
        guard state.isVisible else { return }
        state.selectPrevious()
        hud.updateSelection(selectedIndex: state.selectedIndex)
        if activeLayout == .verticalWithPreview {
            loadSidePreviewForCurrentSelection()
        }
    }

    /// Commits the highlighted window, focusing it and optionally snapping it onto the HUD's monitor.
    func commitCurrent(snappingTo snapAction: SnapAction? = nil) {
        guard state.isVisible else { return }
        stopPreviewTasks()

        let chosen = state.commit()
        let snapshot = entries
        let targetDisplay = hud.targetDisplay
        entries = []
        hud.hide()
        onHUDStateChanged?(false, nil)

        guard let chosen, let entry = snapshot.first(where: { $0.item.id == chosen.id }) else {
            return
        }

        if let snapAction {
            print("[altSquare] Switcher -> \(entry.item.appName): \(entry.item.displayTitle) [\(snapAction.displayName)]")
        } else {
            print("[altSquare] Switcher -> \(entry.item.appName): \(entry.item.displayTitle)")
        }
        fflush(stdout)

        registry.focus(entry)

        if let snapAction {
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
                        snapAction,
                        on: captured,
                        targetDisplay: targetDisplay,
                        raiseAfterSnap: true
                    )
                }
            } else {
                windowController.perform(
                    snapAction,
                    on: captured,
                    targetDisplay: targetDisplay,
                    raiseAfterSnap: true
                )
            }
        }
    }

    func commit(index: Int, snappingTo snapAction: SnapAction? = nil) {
        guard state.isVisible else { return }
        state.select(index: index)
        commitCurrent(snappingTo: snapAction)
    }

    func cancel() {
        guard state.isVisible else {
            onHUDStateChanged?(false, nil)
            return
        }
        stopPreviewTasks()
        state.cancel()
        entries = []
        hud.hide()
        onHUDStateChanged?(false, nil)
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

        // Prioritize the currently selected window first, then remaining cards sequentially.
        let selectedID = currentSelectedEntry()?.item.id
        let orderedTargets = targets.sorted { lhs, rhs in
            if lhs.entryID == selectedID { return true }
            if rhs.entryID == selectedID { return false }
            return false
        }

        let provider = thumbnailProvider
        previewTask = Task { [weak self] in
            guard let self else { return }

            // Frame 1: populate all cached cards immediately.
            let cachedMap = await provider.cachedImages(for: orderedTargets.map(\.windowID))
            guard !Task.isCancelled, self.state.isVisible else { return }
            for target in orderedTargets {
                if let cached = cachedMap[target.windowID] {
                    self.hud.updateGridThumbnail(forEntryID: target.entryID, cgImage: cached)
                }
            }

            // Refresh SCShareableContent once, then capture cards strictly one at a time
            // so we never flood WindowServer / replayd with concurrent capture streams.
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
