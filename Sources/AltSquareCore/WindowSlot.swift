import CoreGraphics
import Foundation

/// Logical placement zone occupied by a window on a display.
public enum WindowSlot: String, CaseIterable, Codable, Sendable, Hashable {
    case leftHalf
    case rightHalf
    case fullscreen
    case floating

    public var shortBadge: String? {
        switch self {
        case .leftHalf: "◧"
        case .rightHalf: "◨"
        case .fullscreen: "▢"
        case .floating: nil
        }
    }

    public var symbolName: String? {
        switch self {
        case .leftHalf: "rectangle.lefthalf.filled"
        case .rightHalf: "rectangle.righthalf.filled"
        case .fullscreen: "rectangle.inset.filled"
        case .floating: nil
        }
    }

    public var displayName: String {
        switch self {
        case .leftHalf: "Left Half"
        case .rightHalf: "Right Half"
        case .fullscreen: "Fullscreen"
        case .floating: "Floating"
        }
    }

    public var stackTitle: String {
        switch self {
        case .leftHalf: "◧ Left Half Stack"
        case .rightHalf: "◨ Right Half Stack"
        case .fullscreen: "▢ Fullscreen Stack"
        case .floating: "Floating Windows"
        }
    }

    public var isSnappedSlot: Bool {
        self != .floating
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

/// Classifies a window's AX frame into a `WindowSlotLocation` using tolerant bounds matching
/// (accounting for apps like Terminal whose height snaps to character-cell increments).
public enum WindowSlotClassifier {
    public static func classify(
        frame: CGRect?,
        in displays: [DisplayInfo],
        edgeTolerance: CGFloat = 28,
        heightTolerance: CGFloat = 44
    ) -> WindowSlotLocation? {
        guard let frame,
              let display = SnapGeometry.display(containing: frame, in: displays)
        else {
            return nil
        }

        let visible = display.visibleFrame
        let leftTarget = SnapGeometry.targetFrame(for: .leftHalf, in: visible)
        let rightTarget = SnapGeometry.targetFrame(for: .rightHalf, in: visible)

        let fillsHeight =
            abs(frame.minY - visible.minY) <= edgeTolerance
            && frame.height >= visible.height - heightTolerance
            && frame.height <= visible.height + edgeTolerance

        if fillsHeight {
            let fillsFullWidth =
                abs(frame.minX - visible.minX) <= edgeTolerance
                && abs(frame.maxX - visible.maxX) <= edgeTolerance
            if fillsFullWidth {
                return WindowSlotLocation(displayID: display.id, slot: .fullscreen)
            }

            let matchesLeft =
                abs(frame.minX - leftTarget.minX) <= edgeTolerance
                && abs(frame.width - leftTarget.width) <= edgeTolerance
            if matchesLeft {
                return WindowSlotLocation(displayID: display.id, slot: .leftHalf)
            }

            let matchesRight =
                abs(frame.maxX - rightTarget.maxX) <= edgeTolerance
                && abs(frame.width - rightTarget.width) <= edgeTolerance
            if matchesRight {
                return WindowSlotLocation(displayID: display.id, slot: .rightHalf)
            }
        }

        return WindowSlotLocation(displayID: display.id, slot: .floating)
    }

    /// Returns only windows parked in `targetLocation` (excluding minimized/hidden windows that aren't currently visible in the slot).
    public static func windows(
        in targetLocation: WindowSlotLocation,
        from items: [SwitcherItem]
    ) -> [SwitcherItem] {
        items.filter { item in
            !item.isMinimized && !item.isHidden && item.slotLocation == targetLocation
        }
    }
}
