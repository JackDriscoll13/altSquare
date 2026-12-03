import Foundation

public enum SnapAction: String, CaseIterable, Sendable, Hashable {
    case leftHalf
    case rightHalf

    public var displayName: String {
        switch self {
        case .leftHalf: "Left Half"
        case .rightHalf: "Right Half"
        }
    }

    public var shortcutHint: String {
        switch self {
        case .leftHalf: "⌃⌥←"
        case .rightHalf: "⌃⌥→"
        }
    }
}
