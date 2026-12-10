import AltSquareCore
import AppKit

@MainActor
enum DisplayProvider {
    /// Returns the primary display's full height in points (used for Cocoa ↔ AX Y-axis flips).
    static func primaryScreenHeight() -> CGFloat {
        let screens = NSScreen.screens
        let primary = screens.first(where: { $0.frame.origin == .zero }) ?? screens.first
        return primary?.frame.height ?? 0
    }

    /// Returns all currently connected displays converted into AX (top-left origin, +Y down) coordinates,
    /// sorted deterministically left-to-right (then top-to-bottom).
    static func currentDisplays() -> [DisplayInfo] {
        let screens = NSScreen.screens
        guard let primary = screens.first(where: { $0.frame.origin == .zero }) ?? screens.first else {
            return []
        }

        let primaryHeight = primary.frame.height

        let raw: [DisplayInfo] = screens.enumerated().map { index, screen in
            let screenID = stableID(for: screen, index: index)

            let axFrame = CoordinateConverter.cocoaToAX(screen.frame, primaryScreenHeight: primaryHeight)
            let axVisible = CoordinateConverter.cocoaToAX(screen.visibleFrame, primaryScreenHeight: primaryHeight)
            return DisplayInfo(
                id: screenID,
                name: screen.localizedName,
                frame: axFrame,
                visibleFrame: axVisible
            )
        }

        return raw.sorted { lhs, rhs in
            if lhs.frame.minX != rhs.frame.minX {
                return lhs.frame.minX < rhs.frame.minX
            }
            return lhs.frame.minY < rhs.frame.minY
        }
    }

    /// Identity that stays the same each time a screen is connected, so its layout can be remembered.
    /// Uses the system's per-display UUID; the session-only screen number is a last resort.
    private static func stableID(for screen: NSScreen, index: Int) -> String {
        guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
            return "screen-\(index)"
        }
        let displayID = CGDirectDisplayID(number.uint32Value)
        if let uuid = CGDisplayCreateUUIDFromDisplayID(displayID)?.takeRetainedValue(),
           let string = CFUUIDCreateString(nil, uuid) as String? {
            return string
        }
        return number.stringValue
    }

    /// Builds the continuous global zone list (`1`, `2`, `3`, …) across all connected displays.
    static func workspaceZones(for bindings: ShortcutBindings) -> [WorkspaceZone] {
        WorkspaceZoneMap.build(displays: currentDisplays()) { display in
            bindings.screenLayout(forDisplayID: display.id)
        }
    }

    /// Finds the display whose AX frame contains `axPoint` (falling back to nearest display).
    static func display(containing axPoint: CGPoint) -> DisplayInfo? {
        let displays = currentDisplays()
        if let hit = displays.first(where: { $0.frame.contains(axPoint) }) {
            return hit
        }
        return SnapGeometry.display(
            containing: CGRect(origin: axPoint, size: CGSize(width: 1, height: 1)),
            in: displays
        )
    }
}
