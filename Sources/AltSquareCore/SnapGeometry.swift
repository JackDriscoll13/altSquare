import CoreGraphics
import Foundation

/// A display's geometry represented entirely in Accessibility (top-left origin, +Y down) coordinates.
public struct DisplayInfo: Equatable, Sendable, Hashable {
    public let id: String
    public let name: String
    /// Full display bounds in AX coordinates (used to determine which display owns a window).
    public let frame: CGRect
    /// Usable display bounds excluding menu bar & Dock, in AX coordinates.
    public let visibleFrame: CGRect

    public init(id: String, name: String = "", frame: CGRect, visibleFrame: CGRect) {
        self.id = id
        self.name = name
        self.frame = frame
        self.visibleFrame = visibleFrame
    }
}

public enum SnapGeometry {
    /// Finds the display with the greatest intersection area with `windowFrame` (AX coords).
    /// Falls back to the display whose center is closest to the window center.
    public static func display(containing windowFrame: CGRect, in displays: [DisplayInfo]) -> DisplayInfo? {
        guard !displays.isEmpty else { return nil }

        var bestDisplay: DisplayInfo?
        var bestArea: CGFloat = 0

        for display in displays {
            let intersection = windowFrame.intersection(display.frame)
            if !intersection.isNull {
                let area = intersection.width * intersection.height
                if area > bestArea {
                    bestArea = area
                    bestDisplay = display
                }
            }
        }

        if let bestDisplay {
            return bestDisplay
        }

        let windowCenter = CGPoint(x: windowFrame.midX, y: windowFrame.midY)
        return displays.min { lhs, rhs in
            squaredDistance(windowCenter, CGPoint(x: lhs.frame.midX, y: lhs.frame.midY))
                < squaredDistance(windowCenter, CGPoint(x: rhs.frame.midX, y: rhs.frame.midY))
        }
    }

    /// Computes the target AX frame for a snap action on `visibleFrame` (AX coordinates).
    public static func targetFrame(for action: SnapAction, in visibleFrame: CGRect) -> CGRect {
        let x = visibleFrame.origin.x
        let y = visibleFrame.origin.y
        let w = visibleFrame.size.width
        let h = visibleFrame.size.height

        let leftW = floor(w / 2)
        let rightW = w - leftW

        switch action {
        case .leftHalf:
            return CGRect(x: x, y: y, width: leftW, height: h)
        case .rightHalf:
            return CGRect(x: x + leftW, y: y, width: rightW, height: h)
        case .fullscreen:
            return visibleFrame
        }
    }

    /// Clamps a window's origin so it stays within `bounds` (e.g. if an app enforces a minimum width).
    public static func clampFrame(_ frame: CGRect, inside bounds: CGRect) -> CGRect {
        var result = frame
        if result.maxX > bounds.maxX {
            result.origin.x = bounds.maxX - result.width
        }
        if result.origin.x < bounds.minX {
            result.origin.x = bounds.minX
        }
        if result.maxY > bounds.maxY {
            result.origin.y = bounds.maxY - result.height
        }
        if result.origin.y < bounds.minY {
            result.origin.y = bounds.minY
        }
        return result
    }

    private static func squaredDistance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = a.x - b.x
        let dy = a.y - b.y
        return dx * dx + dy * dy
    }
}
