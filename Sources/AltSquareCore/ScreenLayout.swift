import CoreGraphics
import Foundation

/// A single normalized rectangular zone inside a `ScreenLayout` (coordinates in `0.0...1.0`, top-left origin).
public struct LayoutZone: Equatable, Codable, Sendable, Hashable {
    public let id: String
    public let index: Int
    public let displayName: String
    public let symbolName: String
    public let x: CGFloat
    public let y: CGFloat
    public let width: CGFloat
    public let height: CGFloat

    public init(
        id: String,
        index: Int,
        displayName: String,
        symbolName: String,
        x: CGFloat,
        y: CGFloat,
        width: CGFloat,
        height: CGFloat
    ) {
        self.id = id
        self.index = index
        self.displayName = displayName
        self.symbolName = symbolName
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    /// Computes a pixel-flush AX frame inside `visibleFrame`.
    /// Rounding boundary coordinates guarantees adjacent zones share exact integer edges with zero gaps.
    public func frame(in visibleFrame: CGRect) -> CGRect {
        let minX = visibleFrame.minX + round(x * visibleFrame.width)
        let maxX = visibleFrame.minX + round((x + width) * visibleFrame.width)
        let minY = visibleFrame.minY + round(y * visibleFrame.height)
        let maxY = visibleFrame.minY + round((y + height) * visibleFrame.height)
        return CGRect(x: minX, y: minY, width: max(1, maxX - minX), height: max(1, maxY - minY))
    }
}

/// How one screen is cut into zones: either one of the six built-in layouts or one the user saved.
public struct ScreenLayout: Codable, Equatable, Sendable, Hashable, Identifiable {
    /// Stable identity. Built-ins use fixed ids (`"halves"` etc.); saved layouts get a generated one.
    public let id: String
    public var name: String
    /// Zones in number order (left to right, then top to bottom); each zone's `index` is its position here.
    public var zones: [LayoutZone]

    public init(id: String, name: String, zones: [LayoutZone]) {
        self.id = id
        self.name = name
        self.zones = zones
    }

    public var displayName: String { name }

    public var isBuiltIn: Bool {
        Self.builtIns.contains { $0.id == id }
    }

    /// The built-in layouts, in menu order.
    public static let builtIns: [ScreenLayout] = [fullscreen, halves, twoThirdsLeft, twoThirdsRight, thirds, quadrants]

    public static func builtIn(withID id: String) -> ScreenLayout? {
        builtIns.first { $0.id == id }
    }

    public static let fullscreen = ScreenLayout(id: "fullscreen", name: "Fullscreen", zones: [
        LayoutZone(id: "fullscreen", index: 0, displayName: "Fullscreen", symbolName: "rectangle.inset.filled", x: 0, y: 0, width: 1, height: 1),
    ])

    public static let halves = ScreenLayout(id: "halves", name: "Halves", zones: [
        LayoutZone(id: "leftHalf", index: 0, displayName: "Left Half", symbolName: "rectangle.lefthalf.filled", x: 0, y: 0, width: 0.5, height: 1),
        LayoutZone(id: "rightHalf", index: 1, displayName: "Right Half", symbolName: "rectangle.righthalf.filled", x: 0.5, y: 0, width: 0.5, height: 1),
    ])

    public static let twoThirdsLeft: ScreenLayout = {
        let split: CGFloat = 2.0 / 3.0
        return ScreenLayout(id: "twoThirdsLeft", name: "Two-Thirds Left", zones: [
            LayoutZone(id: "leftTwoThirds", index: 0, displayName: "Left Two-Thirds", symbolName: "rectangle.lefthalf.filled", x: 0, y: 0, width: split, height: 1),
            LayoutZone(id: "rightThird", index: 1, displayName: "Right Third", symbolName: "rectangle.righthalf.filled", x: split, y: 0, width: 1 - split, height: 1),
        ])
    }()

    public static let twoThirdsRight: ScreenLayout = {
        let split: CGFloat = 1.0 / 3.0
        return ScreenLayout(id: "twoThirdsRight", name: "Two-Thirds Right", zones: [
            LayoutZone(id: "leftThird", index: 0, displayName: "Left Third", symbolName: "rectangle.lefthalf.filled", x: 0, y: 0, width: split, height: 1),
            LayoutZone(id: "rightTwoThirds", index: 1, displayName: "Right Two-Thirds", symbolName: "rectangle.righthalf.filled", x: split, y: 0, width: 1 - split, height: 1),
        ])
    }()

    public static let thirds: ScreenLayout = {
        let oneThird: CGFloat = 1.0 / 3.0
        let twoThirds: CGFloat = 2.0 / 3.0
        return ScreenLayout(id: "thirds", name: "Thirds", zones: [
            LayoutZone(id: "firstThird", index: 0, displayName: "Left Third", symbolName: "rectangle.leadingthird.inset.filled", x: 0, y: 0, width: oneThird, height: 1),
            LayoutZone(id: "centerThird", index: 1, displayName: "Center Third", symbolName: "rectangle.center.inset.filled", x: oneThird, y: 0, width: oneThird, height: 1),
            LayoutZone(id: "lastThird", index: 2, displayName: "Right Third", symbolName: "rectangle.trailingthird.inset.filled", x: twoThirds, y: 0, width: 1 - twoThirds, height: 1),
        ])
    }()

    public static let quadrants = ScreenLayout(id: "quadrants", name: "Quadrants", zones: [
        LayoutZone(id: "topLeft", index: 0, displayName: "Top Left", symbolName: "rectangle.inset.topleft.filled", x: 0, y: 0, width: 0.5, height: 0.5),
        LayoutZone(id: "topRight", index: 1, displayName: "Top Right", symbolName: "rectangle.inset.topright.filled", x: 0.5, y: 0, width: 0.5, height: 0.5),
        LayoutZone(id: "bottomLeft", index: 2, displayName: "Bottom Left", symbolName: "rectangle.inset.bottomleft.filled", x: 0, y: 0.5, width: 0.5, height: 0.5),
        LayoutZone(id: "bottomRight", index: 3, displayName: "Bottom Right", symbolName: "rectangle.inset.bottomright.filled", x: 0.5, y: 0.5, width: 0.5, height: 0.5),
    ])
}

/// A single globally numbered zone (`1`, `2`, `3`, …) bound to a concrete connected display.
public struct WorkspaceZone: Equatable, Sendable, Hashable {
    public let globalNumber: Int
    public let display: DisplayInfo
    public let zone: LayoutZone

    public init(globalNumber: Int, display: DisplayInfo, zone: LayoutZone) {
        self.globalNumber = globalNumber
        self.display = display
        self.zone = zone
    }

    public var frame: CGRect {
        zone.frame(in: display.visibleFrame)
    }

    public var tooltip: String {
        let screenPart = display.name.isEmpty ? "" : " (\(display.name))"
        return "Zone \(globalNumber): \(zone.displayName)\(screenPart)"
    }
}

/// Builds continuous left-to-right zone numbering (`1`, `2`, `3`, …) across all connected displays.
public enum WorkspaceZoneMap {
    /// Sorts displays physically left-to-right (then top-to-bottom) and numbers every display's zones sequentially.
    public static func build(
        displays: [DisplayInfo],
        layoutForDisplay: (DisplayInfo) -> ScreenLayout
    ) -> [WorkspaceZone] {
        let ordered = displays.sorted { lhs, rhs in
            if lhs.frame.minX != rhs.frame.minX {
                return lhs.frame.minX < rhs.frame.minX
            }
            return lhs.frame.minY < rhs.frame.minY
        }

        var result: [WorkspaceZone] = []
        var number = 1
        for display in ordered {
            let preset = layoutForDisplay(display)
            for zone in preset.zones {
                result.append(WorkspaceZone(globalNumber: number, display: display, zone: zone))
                number += 1
            }
        }
        return result
    }

    /// Returns only the numbered zones belonging to `displayID`.
    public static func zones(on displayID: String, from allZones: [WorkspaceZone]) -> [WorkspaceZone] {
        allZones.filter { $0.display.id == displayID }
    }

    /// Formats a short range label like `"1"` or `"2–3"` for a display in Settings/menus.
    public static func numberRangeLabel(for displayID: String, in allZones: [WorkspaceZone]) -> String {
        let matching = zones(on: displayID, from: allZones)
        guard let first = matching.first?.globalNumber, let last = matching.last?.globalNumber else {
            return ""
        }
        return first == last ? "\(first)" : "\(first)–\(last)"
    }
}

/// Concrete placement destination: either a specific zone in a `ScreenLayout` or Fullscreen.
public enum SnapTarget: Equatable, Sendable, Hashable {
    case zone(LayoutZone)
    case fullscreen

    public var displayName: String {
        switch self {
        case let .zone(zone): zone.displayName
        case .fullscreen: "Fullscreen"
        }
    }

    public func frame(in visibleFrame: CGRect) -> CGRect {
        switch self {
        case let .zone(zone): zone.frame(in: visibleFrame)
        case .fullscreen: visibleFrame
        }
    }
}

/// Pure zone classifier for Option + titlebar drag snapping (AX coordinates: +Y down).
public enum DragSnapZone {
    /// Classifies `cursor` using the display's `ScreenLayout`:
    /// - Pushing the cursor up into the menu bar (`cursor.y < visibleFrame.minY`) selects `.fullscreen`.
    /// - Anywhere inside the usable screen selects the layout zone containing `cursor` (or nearest zone center).
    public static func target(
        for cursor: CGPoint,
        in visibleFrame: CGRect,
        layout: ScreenLayout
    ) -> SnapTarget {
        if cursor.y < visibleFrame.minY {
            return .fullscreen
        }

        let zones = layout.zones
        guard !zones.isEmpty else { return .fullscreen }

        for zone in zones {
            if zone.frame(in: visibleFrame).contains(cursor) {
                return .zone(zone)
            }
        }

        let nearest = zones.min { lhs, rhs in
            let lf = lhs.frame(in: visibleFrame)
            let rf = rhs.frame(in: visibleFrame)
            let ld = hypot(cursor.x - lf.midX, cursor.y - lf.midY)
            let rd = hypot(cursor.x - rf.midX, cursor.y - rf.midY)
            return ld < rd
        }
        return nearest.map(SnapTarget.zone) ?? .fullscreen
    }
}

/// Resolves keyboard snap actions (`leftHalf` / `rightHalf` / `fullscreen`) strictly on the window's current monitor.
public enum LayoutNavigation {
    /// - On 1-zone layouts (Fullscreen): always `.fullscreen`.
    /// - On 2-zone layouts (Halves, Two-Thirds Left/Right, or a saved two-zone layout): `leftHalf` -> Zone 0, `rightHalf` -> Zone 1.
    /// - On 3+ zone layouts (Thirds, Quadrants): cycles backwards/forwards through zones on that monitor.
    public static func resolveTarget(
        for action: SnapAction,
        currentFrame: CGRect,
        in visibleFrame: CGRect,
        layout: ScreenLayout,
        edgeTolerance: CGFloat = 28,
        heightTolerance: CGFloat = 44
    ) -> SnapTarget {
        switch action {
        case .fullscreen:
            return .fullscreen

        case .leftHalf, .rightHalf:
            let zones = layout.zones
            guard !zones.isEmpty else { return .fullscreen }

            if zones.count == 1 {
                return .zone(zones[0])
            }

            if zones.count == 2 {
                return .zone(action == .leftHalf ? zones[0] : zones[1])
            }

            if let currentIndex = matchingZoneIndex(
                for: currentFrame,
                in: visibleFrame,
                zones: zones,
                edgeTolerance: edgeTolerance,
                heightTolerance: heightTolerance
            ) {
                let step = (action == .rightHalf) ? 1 : -1
                let nextIndex = (currentIndex + step + zones.count) % zones.count
                return .zone(zones[nextIndex])
            }

            return .zone(action == .leftHalf ? zones[0] : zones[zones.count - 1])
        }
    }

    public static func matchingZoneIndex(
        for frame: CGRect,
        in visibleFrame: CGRect,
        zones: [LayoutZone],
        edgeTolerance: CGFloat = 28,
        heightTolerance: CGFloat = 44
    ) -> Int? {
        for (idx, zone) in zones.enumerated() {
            let target = zone.frame(in: visibleFrame)
            let matchesX =
                abs(frame.minX - target.minX) <= edgeTolerance
                && abs(frame.width - target.width) <= edgeTolerance
            let matchesY =
                abs(frame.minY - target.minY) <= edgeTolerance
                && frame.height >= target.height - heightTolerance
                && frame.height <= target.height + edgeTolerance
            if matchesX && matchesY {
                return idx
            }
        }
        return nil
    }
}
