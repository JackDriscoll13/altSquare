import CoreGraphics

/// Converts between Cocoa screen coordinates (origin at bottom-left of primary display, +Y up)
/// and Accessibility / CoreGraphics coordinates (origin at top-left of primary display, +Y down).
public enum CoordinateConverter {
    /// Converts a Cocoa-space rect into AX-space using the primary display's full height.
    /// Works for all displays, including secondary displays with negative AX `y` offsets.
    public static func cocoaToAX(_ cocoaRect: CGRect, primaryScreenHeight: CGFloat) -> CGRect {
        CGRect(
            x: cocoaRect.origin.x,
            y: primaryScreenHeight - cocoaRect.maxY,
            width: cocoaRect.size.width,
            height: cocoaRect.size.height
        )
    }

    /// Converts an AX-space rect into Cocoa-space using the primary display's full height.
    public static func axToCocoa(_ axRect: CGRect, primaryScreenHeight: CGFloat) -> CGRect {
        CGRect(
            x: axRect.origin.x,
            y: primaryScreenHeight - axRect.maxY,
            width: axRect.size.width,
            height: axRect.size.height
        )
    }
}
