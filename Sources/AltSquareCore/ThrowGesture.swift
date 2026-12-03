import CoreGraphics
import Foundation

/// Pure directional gesture classifier for Window Throw (AX coordinates: +X right, +Y down).
public enum ThrowGesture {
    /// Minimum cursor travel (in points) from click origin before a throw direction activates.
    public static let defaultDeadZone: CGFloat = 24

    /// Classifies a drag vector from `origin` to `current` into a `SnapAction`, or `nil` if
    /// inside the dead zone or dragged downward (cancel).
    ///
    /// Compass mapping (AX coordinates where negative Y is up):
    /// - Left 90° cone   -> `.leftHalf`
    /// - Right 90° cone  -> `.rightHalf`
    /// - Up 90° cone     -> `.fullscreen`
    /// - Down 90° cone   -> `nil` (cancel)
    public static func action(
        from origin: CGPoint,
        to current: CGPoint,
        deadZone: CGFloat = defaultDeadZone
    ) -> SnapAction? {
        let dx = current.x - origin.x
        let dy = current.y - origin.y

        guard hypot(dx, dy) >= deadZone else {
            return nil
        }

        if abs(dx) > abs(dy) {
            return dx < 0 ? .leftHalf : .rightHalf
        } else {
            // In AX/CG screen coordinates, negative Y points upward.
            return dy < 0 ? .fullscreen : nil
        }
    }
}
