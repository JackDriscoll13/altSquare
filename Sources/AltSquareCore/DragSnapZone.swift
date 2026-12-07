import CoreGraphics
import Foundation

/// Active screen layout preset that informs Option + titlebar drag snap zones.
public enum SnapLayoutPreset: String, CaseIterable, Codable, Sendable, Hashable {
    case halves

    public var displayName: String {
        switch self {
        case .halves: "Left / Right Halves"
        }
    }

    /// Ordered horizontal zones from left to right across the display.
    public var zones: [SnapAction] {
        switch self {
        case .halves: [.leftHalf, .rightHalf]
        }
    }
}

/// Pure zone classifier for Option + titlebar drag snapping (AX coordinates: +Y down).
public enum DragSnapZone {
    /// Classifies `cursor` using the active layout preset across the entire usable screen:
    /// - Anywhere in `visibleFrame` splits evenly across `preset.zones` (default: Left Half / Right Half),
    ///   so grabbing a window's titlebar near the top of the screen never accidentally triggers Fullscreen.
    /// - Pushing the cursor all the way up into the menu bar (`cursor.y < visibleFrame.minY`) triggers `.fullscreen`.
    public static func action(
        for cursor: CGPoint,
        in visibleFrame: CGRect,
        preset: SnapLayoutPreset = .halves
    ) -> SnapAction {
        if cursor.y < visibleFrame.minY {
            return .fullscreen
        }

        let zones = preset.zones
        guard !zones.isEmpty else { return .leftHalf }
        guard visibleFrame.width > 0 else { return zones[0] }

        let normalizedX = (cursor.x - visibleFrame.minX) / visibleFrame.width
        let clampedIndex = min(zones.count - 1, max(0, Int(floor(normalizedX * CGFloat(zones.count)))))
        return zones[clampedIndex]
    }
}
