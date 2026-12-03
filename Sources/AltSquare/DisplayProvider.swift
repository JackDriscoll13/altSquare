import AltSquareCore
import AppKit

@MainActor
enum DisplayProvider {
    /// Returns all currently connected displays converted into AX (top-left origin, +Y down) coordinates.
    static func currentDisplays() -> [DisplayInfo] {
        let screens = NSScreen.screens
        guard let primary = screens.first(where: { $0.frame.origin == .zero }) ?? screens.first else {
            return []
        }

        let primaryHeight = primary.frame.height

        return screens.enumerated().map { index, screen in
            let screenID: String
            if let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
                screenID = number.stringValue
            } else {
                screenID = "screen-\(index)"
            }

            let axFrame = CoordinateConverter.cocoaToAX(screen.frame, primaryScreenHeight: primaryHeight)
            let axVisible = CoordinateConverter.cocoaToAX(screen.visibleFrame, primaryScreenHeight: primaryHeight)
            return DisplayInfo(id: screenID, frame: axFrame, visibleFrame: axVisible)
        }
    }
}
