import CoreGraphics
import Foundation

/// Pure whole-screen zone classifier for Option + titlebar drag snapping (AX coordinates: +Y down).
public enum DragSnapZone {
    /// Classifies `cursor` inside `visibleFrame` into:
    /// - Top ~14% strip (clamped to 80...160pt) -> `.fullscreen`
    /// - Left half below top strip              -> `.leftHalf`
    /// - Right half below top strip             -> `.rightHalf`
    public static func action(for cursor: CGPoint, in visibleFrame: CGRect) -> SnapAction {
        let topStripHeight = min(160, max(80, visibleFrame.height * 0.14))
        if cursor.y <= visibleFrame.minY + topStripHeight {
            return .fullscreen
        }
        return cursor.x < visibleFrame.midX ? .leftHalf : .rightHalf
    }
}
