import AltSquareCore
import AppKit

/// Coordinates window discovery, MRU selection state, and the floating switcher HUD.
@MainActor
final class WindowSwitcherController {
    private let registry: WindowRegistry
    private let hud = SwitcherHUD()

    private var state = SwitcherState()
    private var entries: [LiveWindowEntry] = []

    var isVisible: Bool {
        state.isVisible
    }

    init(registry: WindowRegistry) {
        self.registry = registry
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

    func commitCurrent() {
        guard state.isVisible else { return }
        let chosen = state.commit()
        let snapshot = entries
        entries = []
        hud.hide()

        if let chosen, let entry = snapshot.first(where: { $0.item.id == chosen.id }) {
            print("[altSquare] Switcher -> \(entry.item.appName): \(entry.item.displayTitle)")
            fflush(stdout)
            registry.focus(entry)
        }
    }

    func commit(index: Int) {
        guard state.isVisible else { return }
        state.select(index: index)
        commitCurrent()
    }

    func cancel() {
        guard state.isVisible else { return }
        state.cancel()
        entries = []
        hud.hide()
    }
}
