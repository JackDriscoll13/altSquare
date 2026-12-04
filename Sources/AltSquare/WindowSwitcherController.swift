import AltSquareCore
import AppKit
import ApplicationServices

/// Coordinates window discovery, MRU selection state, the floating switcher HUD,
/// and direct placement (Left Half / Right Half / Fullscreen) from the switcher.
@MainActor
final class WindowSwitcherController {
    private let registry: WindowRegistry
    private let windowController: AXWindowController
    private let hud = SwitcherHUD()

    private var state = SwitcherState()
    private var entries: [LiveWindowEntry] = []

    var isVisible: Bool {
        state.isVisible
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
            guard !discovered.isEmpty else { return }

            entries = discovered
            let items = discovered.map(\.item)
            guard state.open(with: items, backwards: backwards) else { return }
            hud.show(entries: entries, selectedIndex: state.selectedIndex)
        } else {
            if backwards {
                state.selectPrevious()
            } else {
                state.selectNext()
            }
            hud.updateSelection(selectedIndex: state.selectedIndex)
        }
    }

    func stepForward() {
        guard state.isVisible else { return }
        state.selectNext()
        hud.updateSelection(selectedIndex: state.selectedIndex)
    }

    func stepBackward() {
        guard state.isVisible else { return }
        state.selectPrevious()
        hud.updateSelection(selectedIndex: state.selectedIndex)
    }

    /// Commits the highlighted window, focusing it and optionally snapping it onto the HUD's monitor.
    func commitCurrent(snappingTo snapAction: SnapAction? = nil) {
        guard state.isVisible else { return }
        let chosen = state.commit()
        let snapshot = entries
        let targetDisplay = hud.targetDisplay
        entries = []
        hud.hide()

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
        guard state.isVisible else { return }
        state.cancel()
        entries = []
        hud.hide()
    }
}
