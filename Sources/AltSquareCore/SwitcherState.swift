import CoreGraphics
import Foundation

/// Prevents accidental hover selection when the HUD opens directly underneath a resting mouse cursor.
/// Hover stays disarmed until the cursor moves at least `threshold` points from `anchor`.
public struct HoverActivationGate: Equatable, Sendable {
    public private(set) var anchor: CGPoint
    public let threshold: CGFloat
    public private(set) var isArmed: Bool

    public init(anchor: CGPoint = .zero, threshold: CGFloat = 6) {
        self.anchor = anchor
        self.threshold = threshold
        self.isArmed = false
    }

    public mutating func reset(anchor: CGPoint) {
        self.anchor = anchor
        self.isArmed = false
    }

    /// Returns `true` once the cursor has moved past `threshold` from the anchor point.
    public mutating func checkActivation(at current: CGPoint) -> Bool {
        if isArmed { return true }
        if hypot(current.x - anchor.x, current.y - anchor.y) >= threshold {
            isArmed = true
            return true
        }
        return false
    }
}

/// Pure metadata for a single window shown in the switcher HUD.
public struct SwitcherItem: Equatable, Sendable, Hashable {
    public let id: String
    public let pid: Int32
    public let windowID: UInt32?
    public let appName: String
    public let title: String
    public let isMinimized: Bool
    public let isHidden: Bool
    public let slotLocation: WindowSlotLocation?

    public init(
        id: String,
        pid: Int32,
        windowID: UInt32?,
        appName: String,
        title: String,
        isMinimized: Bool,
        isHidden: Bool,
        slotLocation: WindowSlotLocation? = nil
    ) {
        self.id = id
        self.pid = pid
        self.windowID = windowID
        self.appName = appName
        self.title = title
        self.isMinimized = isMinimized
        self.isHidden = isHidden
        self.slotLocation = slotLocation
    }

    public var displayTitle: String {
        title.isEmpty ? appName : title
    }
}

/// Pure state machine driving the AltTab-style switcher HUD selection & lifecycle.
public struct SwitcherState: Equatable, Sendable {
    public private(set) var isVisible: Bool = false
    public private(set) var items: [SwitcherItem] = []
    public private(set) var selectedIndex: Int = 0

    public init() {}

    public var selectedItem: SwitcherItem? {
        guard isVisible, items.indices.contains(selectedIndex) else { return nil }
        return items[selectedIndex]
    }

    /// Opens the switcher with MRU-ordered windows.
    /// Defaults to index 1 (the previously focused window) when 2+ windows are open, matching AltTab behavior.
    @discardableResult
    public mutating func open(with items: [SwitcherItem], backwards: Bool = false) -> Bool {
        guard !items.isEmpty else {
            cancel()
            return false
        }
        self.items = items
        self.isVisible = true
        if items.count == 1 {
            self.selectedIndex = 0
        } else {
            self.selectedIndex = backwards ? (items.count - 1) : 1
        }
        return true
    }

    public mutating func selectNext() {
        guard isVisible, !items.isEmpty else { return }
        selectedIndex = (selectedIndex + 1) % items.count
    }

    public mutating func selectPrevious() {
        guard isVisible, !items.isEmpty else { return }
        selectedIndex = (selectedIndex - 1 + items.count) % items.count
    }

    public mutating func select(index: Int) {
        guard isVisible, items.indices.contains(index) else { return }
        selectedIndex = index
    }

    /// Replaces visible items in-place (e.g. when toggling slot filter inside an open HUD),
    /// preserving selection on `preferredID` if still present.
    public mutating func replaceItems(_ newItems: [SwitcherItem], preserving preferredID: String?) {
        guard isVisible, !newItems.isEmpty else { return }
        self.items = newItems
        if let preferredID, let idx = newItems.firstIndex(where: { $0.id == preferredID }) {
            self.selectedIndex = idx
        } else {
            self.selectedIndex = min(selectedIndex, newItems.count - 1)
        }
    }

    /// Removes a window (e.g. after clicking Close in the HUD). Closes the switcher if no windows remain.
    @discardableResult
    public mutating func remove(id: String) -> Bool {
        guard isVisible, let removedIndex = items.firstIndex(where: { $0.id == id }) else {
            return isVisible
        }
        items.remove(at: removedIndex)
        if items.isEmpty {
            cancel()
            return false
        }
        if selectedIndex >= items.count {
            selectedIndex = items.count - 1
        } else if removedIndex < selectedIndex {
            selectedIndex -= 1
        }
        return true
    }

    /// Commits the current selection, resets state, and returns the chosen window.
    public mutating func commit() -> SwitcherItem? {
        let chosen = selectedItem
        cancel()
        return chosen
    }

    public mutating func cancel() {
        isVisible = false
        items = []
        selectedIndex = 0
    }
}

/// Pure MRU ordering helper combining WindowServer front-to-back Z-order with explicit focus history.
public enum MRUOrder {
    public struct SortInput: Sendable {
        public let item: SwitcherItem
        /// Lower index = closer to the front on screen; `nil` if minimized/hidden/off-screen.
        public let zOrderIndex: Int?
        /// Higher rank = more recently focused explicitly (e.g. via altSquare or app activation).
        public let mruSequence: Int?

        public init(item: SwitcherItem, zOrderIndex: Int?, mruSequence: Int?) {
            self.item = item
            self.zOrderIndex = zOrderIndex
            self.mruSequence = mruSequence
        }
    }

    /// Sorts windows so visible on-screen windows come first in front-to-back order (with explicit
    /// MRU tie-breaking), followed by minimized/hidden windows ordered by most-recently-focused.
    public static func sort(_ inputs: [SortInput]) -> [SwitcherItem] {
        inputs
            .sorted { lhs, rhs in
                let lhsVisible = !lhs.item.isMinimized && !lhs.item.isHidden
                let rhsVisible = !rhs.item.isMinimized && !rhs.item.isHidden

                if lhsVisible != rhsVisible {
                    return lhsVisible
                }

                if lhsVisible {
                    switch (lhs.zOrderIndex, rhs.zOrderIndex) {
                    case let (lz?, rz?) where lz != rz:
                        return lz < rz
                    case (_?, nil):
                        return true
                    case (nil, _?):
                        return false
                    default:
                        break
                    }
                }

                let lm = lhs.mruSequence ?? -1
                let rm = rhs.mruSequence ?? -1
                if lm != rm {
                    return lm > rm
                }

                if lhs.item.appName != rhs.item.appName {
                    return lhs.item.appName.localizedCaseInsensitiveCompare(rhs.item.appName) == .orderedAscending
                }
                return lhs.item.displayTitle.localizedCaseInsensitiveCompare(rhs.item.displayTitle) == .orderedAscending
            }
            .map(\.item)
    }
}
