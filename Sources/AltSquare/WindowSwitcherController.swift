import AltSquareCore
import AppKit
import ApplicationServices

/// Coordinates window discovery, MRU selection state, live `ScreenCaptureKit` preview thumbnails,
/// the floating switcher HUD, and direct placement (Left Half / Right Half / Fullscreen).
@MainActor
final class WindowSwitcherController {
    private let registry: WindowRegistry
    private let windowController: AXWindowController
    private let thumbnailProvider = WindowThumbnailProvider()
    private let hud = SwitcherHUD()

    private var state = SwitcherState()
    private var entries: [LiveWindowEntry] = []
    private var previewTask: Task<Void, Never>?
    private var prewarmTask: Task<Void, Never>?

    var isVisible: Bool {
        state.isVisible
    }

    /// Notifies `GlobalInputMonitor` whenever the HUD closes asynchronously (e.g. via mouse click or empty list).
    var onVisibilityChanged: ((Bool) -> Void)?

    func contains(axPoint: CGPoint) -> Bool {
        hud.contains(axPoint: axPoint)
    }

    init(registry: WindowRegistry, windowController: AXWindowController) {
        self.registry = registry
        self.windowController = windowController
        self.hud.onSelectIndex = { [weak self] index in
            self?.commit(index: index)
        }
    }

    /// Handles `Opt + Tab` (or `Opt + Shift + Tab`): opens HUD if closed, otherwise steps selection.
    func handleTab(backwards: Bool) {
        if !state.isVisible {
            let discovered = registry.listWindows()
            guard !discovered.isEmpty else {
                onVisibilityChanged?(false)
                return
            }

            entries = discovered
            let items = discovered.map(\.item)
            guard state.open(with: items, backwards: backwards) else {
                onVisibilityChanged?(false)
                return
            }
            hud.show(entries: entries, selectedIndex: state.selectedIndex)
            onVisibilityChanged?(true)
            startPreviewSessionAndLoadCurrent()
        } else {
            if backwards {
                state.selectPrevious()
            } else {
                state.selectNext()
            }
            hud.updateSelection(selectedIndex: state.selectedIndex)
            loadPreviewForCurrentSelection()
        }
    }

    func stepForward() {
        guard state.isVisible else { return }
        state.selectNext()
        hud.updateSelection(selectedIndex: state.selectedIndex)
        loadPreviewForCurrentSelection()
    }

    func stepBackward() {
        guard state.isVisible else { return }
        state.selectPrevious()
        hud.updateSelection(selectedIndex: state.selectedIndex)
        loadPreviewForCurrentSelection()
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
        onVisibilityChanged?(false)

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
            onVisibilityChanged?(false)
            return
        }
        stopPreviewTasks()
        state.cancel()
        entries = []
        hud.hide()
        onVisibilityChanged?(false)
    }

    // MARK: - Live Preview Capture

    private func startPreviewSessionAndLoadCurrent() {
        stopPreviewTasks()
        guard let selectedEntry = currentSelectedEntry() else { return }

        let granted = Permissions.isScreenRecordingGranted
        hud.updatePreview(for: selectedEntry, image: nil, screenRecordingGranted: granted)
        guard granted else { return }

        let selectedID = selectedEntry.item.id
        let selectedWindowID = selectedEntry.item.windowID
        let prewarmWindowIDs = entries.prefix(6).compactMap(\.item.windowID)

        previewTask = Task { [weak self] in
            guard let self else { return }

            // Show cached image immediately on frame 1 if we have one.
            if let windowID = selectedWindowID,
               let cached = await self.thumbnailProvider.cachedImage(for: windowID),
               !Task.isCancelled,
               self.currentSelectedEntry()?.item.id == selectedID {
                let nsImage = NSImage(cgImage: cached, size: NSSize(width: cached.width, height: cached.height))
                self.hud.updatePreview(for: selectedEntry, image: nsImage, screenRecordingGranted: true)
            }

            // Refresh SCShareableContent once for this HUD session, then capture the active preview live.
            await self.thumbnailProvider.beginSession()
            guard !Task.isCancelled else { return }

            if let windowID = selectedWindowID,
               let live = await self.thumbnailProvider.captureThumbnail(for: windowID),
               !Task.isCancelled,
               self.currentSelectedEntry()?.item.id == selectedID {
                let nsImage = NSImage(cgImage: live, size: NSSize(width: live.width, height: live.height))
                self.hud.updatePreview(for: selectedEntry, image: nsImage, screenRecordingGranted: true)
            }

            // Gently pre-warm the top few windows so subsequent Tab/Down steps feel instant.
            self.prewarmTask = Task { [weak self] in
                guard let self else { return }
                for windowID in prewarmWindowIDs where windowID != selectedWindowID {
                    guard !Task.isCancelled, self.state.isVisible else { return }
                    _ = await self.thumbnailProvider.captureThumbnail(for: windowID)
                }
            }
        }
    }

    private func loadPreviewForCurrentSelection() {
        previewTask?.cancel()
        guard let selectedEntry = currentSelectedEntry() else { return }

        let granted = Permissions.isScreenRecordingGranted
        let selectedID = selectedEntry.item.id

        guard granted, let windowID = selectedEntry.item.windowID else {
            hud.updatePreview(for: selectedEntry, image: nil, screenRecordingGranted: granted)
            return
        }

        previewTask = Task { [weak self] in
            guard let self else { return }

            if let cached = await self.thumbnailProvider.cachedImage(for: windowID) {
                guard !Task.isCancelled, self.currentSelectedEntry()?.item.id == selectedID else { return }
                let nsImage = NSImage(cgImage: cached, size: NSSize(width: cached.width, height: cached.height))
                self.hud.updatePreview(for: selectedEntry, image: nsImage, screenRecordingGranted: true)
            } else {
                self.hud.updatePreview(for: selectedEntry, image: nil, screenRecordingGranted: true)
            }

            if let fresh = await self.thumbnailProvider.captureThumbnail(for: windowID),
               !Task.isCancelled,
               self.currentSelectedEntry()?.item.id == selectedID {
                let nsImage = NSImage(cgImage: fresh, size: NSSize(width: fresh.width, height: fresh.height))
                self.hud.updatePreview(for: selectedEntry, image: nsImage, screenRecordingGranted: true)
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
