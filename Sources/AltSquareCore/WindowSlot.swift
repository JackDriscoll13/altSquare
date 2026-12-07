import CoreGraphics
import Foundation

/// Logical placement zone occupied by a window on a display, derived from the active `ScreenLayoutPreset`.
public enum WindowSlot: Equatable, Codable, Sendable, Hashable {
    case zone(LayoutZone)
    case fullscreen
    case floating

    public var symbolName: String? {
        switch self {
        case let .zone(zone): zone.symbolName
        case .fullscreen: "rectangle.inset.filled"
        case .floating: nil
        }
    }

    public var displayName: String {
        switch self {
        case let .zone(zone): zone.displayName
        case .fullscreen: "Fullscreen"
        case .floating: "Floating"
        }
    }

    public var stackTitle: String {
        switch self {
        case let .zone(zone): "\(zone.displayName) Stack"
        case .fullscreen: "Fullscreen Stack"
        case .floating: "Floating Windows"
        }
    }

    public var isSnappedSlot: Bool {
        if case .floating = self { return false }
        return true
    }
}

/// Identifies a specific slot on a specific monitor (so Left Half on monitor A is distinct from monitor B).
public struct WindowSlotLocation: Equatable, Codable, Sendable, Hashable {
    public let displayID: String
    public let slot: WindowSlot

    public init(displayID: String, slot: WindowSlot) {
        self.displayID = displayID
        self.slot = slot
    }
}

/// Classifies a window's AX frame into a `WindowSlotLocation` against the active `ScreenLayoutPreset`
/// (with tolerant height matching for apps like Terminal whose height snaps to character-cell increments).
public enum WindowSlotClassifier {
    public static func classify(
        frame: CGRect?,
        in displays: [DisplayInfo],
        layout: ScreenLayoutPreset = .halves,
        edgeTolerance: CGFloat = 28,
        heightTolerance: CGFloat = 44
    ) -> WindowSlotLocation? {
        classify(
            frame: frame,
            in: displays,
            layoutForDisplay: { _ in layout },
            edgeTolerance: edgeTolerance,
            heightTolerance: heightTolerance
        )
    }

    public static func classify(
        frame: CGRect?,
        in displays: [DisplayInfo],
        layoutForDisplay: (DisplayInfo) -> ScreenLayoutPreset,
        edgeTolerance: CGFloat = 28,
        heightTolerance: CGFloat = 44
    ) -> WindowSlotLocation? {
        guard let frame,
              let display = SnapGeometry.display(containing: frame, in: displays)
        else {
            return nil
        }

        let visible = display.visibleFrame
        let layout = layoutForDisplay(display)

        // Check Fullscreen first (also matches single-zone `.fullscreen` preset cleanly).
        let fillsFullscreen =
            abs(frame.minX - visible.minX) <= edgeTolerance
            && abs(frame.maxX - visible.maxX) <= edgeTolerance
            && abs(frame.minY - visible.minY) <= edgeTolerance
            && frame.height >= visible.height - heightTolerance
            && frame.height <= visible.height + edgeTolerance
        if fillsFullscreen {
            return WindowSlotLocation(displayID: display.id, slot: .fullscreen)
        }

        // Check each zone in this display's active screen layout.
        if let matchIndex = LayoutNavigation.matchingZoneIndex(
            for: frame,
            in: visible,
            zones: layout.zones,
            edgeTolerance: edgeTolerance,
            heightTolerance: heightTolerance
        ) {
            return WindowSlotLocation(displayID: display.id, slot: .zone(layout.zones[matchIndex]))
        }

        return WindowSlotLocation(displayID: display.id, slot: .floating)
    }

    /// Returns only windows parked in `targetLocation` (excluding minimized/hidden windows).
    public static func windows(
        in targetLocation: WindowSlotLocation,
        from items: [SwitcherItem]
    ) -> [SwitcherItem] {
        items.filter { item in
            !item.isMinimized && !item.isHidden && item.slotLocation == targetLocation
        }
    }
}
