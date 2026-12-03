import Foundation

public enum SnapAction: String, CaseIterable, Sendable, Hashable {
    // Halves
    case leftHalf
    case rightHalf
    case topHalf
    case bottomHalf

    // Quarters
    case topLeft
    case topRight
    case bottomLeft
    case bottomRight

    // Thirds & Two-Thirds
    case firstThird
    case centerThird
    case lastThird
    case firstTwoThirds
    case lastTwoThirds

    // Full / Center
    case maximize
    case center

    // Display navigation & Undo
    case nextDisplay
    case previousDisplay
    case restore

    public var displayName: String {
        switch self {
        case .leftHalf: "Left Half"
        case .rightHalf: "Right Half"
        case .topHalf: "Top Half"
        case .bottomHalf: "Bottom Half"
        case .topLeft: "Top Left Quarter"
        case .topRight: "Top Right Quarter"
        case .bottomLeft: "Bottom Left Quarter"
        case .bottomRight: "Bottom Right Quarter"
        case .firstThird: "First Third"
        case .centerThird: "Center Third"
        case .lastThird: "Last Third"
        case .firstTwoThirds: "First Two Thirds"
        case .lastTwoThirds: "Last Two Thirds"
        case .maximize: "Maximize"
        case .center: "Center"
        case .nextDisplay: "Next Display"
        case .previousDisplay: "Previous Display"
        case .restore: "Restore Previous Size"
        }
    }

    public var shortcutHint: String {
        switch self {
        case .leftHalf: "⌃⌥←"
        case .rightHalf: "⌃⌥→"
        case .topHalf: "⌃⌥↑"
        case .bottomHalf: "⌃⌥↓"
        case .topLeft: "⌃⌥U"
        case .topRight: "⌃⌥I"
        case .bottomLeft: "⌃⌥J"
        case .bottomRight: "⌃⌥K"
        case .firstThird: "⌃⌥D"
        case .centerThird: "⌃⌥F"
        case .lastThird: "⌃⌥G"
        case .firstTwoThirds: "⌃⌥E"
        case .lastTwoThirds: "⌃⌥T"
        case .maximize: "⌃⌥↩"
        case .center: "⌃⌥C"
        case .nextDisplay: "⌃⌥⌘→"
        case .previousDisplay: "⌃⌥⌘←"
        case .restore: "⌃⌥⌫"
        }
    }
}
