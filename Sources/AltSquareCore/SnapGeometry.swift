import CoreGraphics
import Foundation

/// A display's geometry represented entirely in Accessibility (top-left origin, +Y down) coordinates.
public struct DisplayInfo: Equatable, Sendable {
    public let id: String
    /// Full display bounds in AX coordinates (used for hit-testing which display owns a window).
    public let frame: CGRect
    /// Usable display bounds excluding menu bar & Dock, in AX coordinates.
    public let visibleFrame: CGRect

    public init(id: String, frame: CGRect, visibleFrame: CGRect) {
        self.id = id
        self.frame = frame
        self.visibleFrame = visibleFrame
    }
}

public enum SnapGeometry {
    /// Returns displays sorted deterministically left-to-right, then top-to-bottom.
    public static func orderedDisplays(_ displays: [DisplayInfo]) -> [DisplayInfo] {
        displays.sorted { lhs, rhs in
            if lhs.frame.minX != rhs.frame.minX {
                return lhs.frame.minX < rhs.frame.minX
            }
            return lhs.frame.minY < rhs.frame.minY
        }
    }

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
    /// Returns `nil` for actions that require display navigation or restore history.
    public static func targetFrame(
        for action: SnapAction,
        in visibleFrame: CGRect,
        currentWindowFrame: CGRect
    ) -> CGRect? {
        let x = visibleFrame.origin.x
        let y = visibleFrame.origin.y
        let w = visibleFrame.size.width
        let h = visibleFrame.size.height

        let leftW = floor(w / 2)
        let rightW = w - leftW
        let topH = floor(h / 2)
        let bottomH = h - topH

        let third1 = floor(w / 3)
        let third2 = floor((w - third1) / 2)
        let third3 = w - third1 - third2

        switch action {
        case .leftHalf:
            return CGRect(x: x, y: y, width: leftW, height: h)
        case .rightHalf:
            return CGRect(x: x + leftW, y: y, width: rightW, height: h)
        case .topHalf:
            return CGRect(x: x, y: y, width: w, height: topH)
        case .bottomHalf:
            return CGRect(x: x, y: y + topH, width: w, height: bottomH)

        case .topLeft:
            return CGRect(x: x, y: y, width: leftW, height: topH)
        case .topRight:
            return CGRect(x: x + leftW, y: y, width: rightW, height: topH)
        case .bottomLeft:
            return CGRect(x: x, y: y + topH, width: leftW, height: bottomH)
        case .bottomRight:
            return CGRect(x: x + leftW, y: y + topH, width: rightW, height: bottomH)

        case .firstThird:
            return CGRect(x: x, y: y, width: third1, height: h)
        case .centerThird:
            return CGRect(x: x + third1, y: y, width: third2, height: h)
        case .lastThird:
            return CGRect(x: x + third1 + third2, y: y, width: third3, height: h)
        case .firstTwoThirds:
            return CGRect(x: x, y: y, width: third1 + third2, height: h)
        case .lastTwoThirds:
            return CGRect(x: x + third1, y: y, width: third2 + third3, height: h)

        case .maximize:
            return visibleFrame

        case .center:
            let clampedW = min(currentWindowFrame.width, w)
            let clampedH = min(currentWindowFrame.height, h)
            let centeredX = x + floor((w - clampedW) / 2)
            let centeredY = y + floor((h - clampedH) / 2)
            return CGRect(x: centeredX, y: centeredY, width: clampedW, height: clampedH)

        case .nextDisplay, .previousDisplay, .restore:
            return nil
        }
    }

    /// Computes the target AX frame when moving a window from `sourceDisplay` to `targetDisplay`,
    /// preserving its relative offset/proportions while clamping to the target visible frame.
    public static func moveFrame(
        _ windowFrame: CGRect,
        from source: DisplayInfo,
        to target: DisplayInfo
    ) -> CGRect {
        let src = source.visibleFrame
        let dst = target.visibleFrame

        guard src.width > 0, src.height > 0 else {
            return clampFrame(windowFrame, inside: dst)
        }

        let widthRatio = windowFrame.width / src.width
        let heightRatio = windowFrame.height / src.height
        let xRatio = (windowFrame.minX - src.minX) / src.width
        let yRatio = (windowFrame.minY - src.minY) / src.height

        let newW = min(dst.width, max(100, round(dst.width * widthRatio)))
        let newH = min(dst.height, max(100, round(dst.height * heightRatio)))
        let rawX = dst.minX + round(dst.width * xRatio)
        let rawY = dst.minY + round(dst.height * yRatio)

        return clampFrame(CGRect(x: rawX, y: rawY, width: newW, height: newH), inside: dst)
    }

    /// Clamps a window's origin so it stays within `bounds` (useful after an app enforces a minimum window size).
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

    /// Picks the next or previous display in deterministic left-to-right order (wrapping around).
    public static func adjacentDisplay(
        from current: DisplayInfo,
        in displays: [DisplayInfo],
        direction: Int
    ) -> DisplayInfo? {
        let ordered = orderedDisplays(displays)
        guard ordered.count > 1,
              let index = ordered.firstIndex(of: current)
        else {
            return nil
        }
        let nextIndex = (index + direction % ordered.count + ordered.count) % ordered.count
        return ordered[nextIndex]
    }

    private static func squaredDistance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = a.x - b.x
        let dy = a.y - b.y
        return dx * dx + dy * dy
    }
}
