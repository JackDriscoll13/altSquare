import Foundation

/// Modifier keys supported for customizable shortcuts and Window Throw.
public struct ModifierFlags: OptionSet, Codable, Sendable, Hashable {
    public let rawValue: UInt8

    public init(rawValue: UInt8) {
        self.rawValue = rawValue
    }

    public static let control = ModifierFlags(rawValue: 1 << 0)
    public static let option  = ModifierFlags(rawValue: 1 << 1)
    public static let shift   = ModifierFlags(rawValue: 1 << 2)
    public static let command = ModifierFlags(rawValue: 1 << 3)

    /// Standard macOS glyph order: ⌃⌥⇧⌘
    public var displayString: String {
        var result = ""
        if contains(.control) { result += "⌃" }
        if contains(.option)  { result += "⌥" }
        if contains(.shift)   { result += "⇧" }
        if contains(.command) { result += "⌘" }
        return result
    }
}

/// A keyboard shortcut represented by a macOS virtual key code and modifier flags.
public struct KeyShortcut: Codable, Sendable, Hashable {
    public let keyCode: UInt16
    public let modifiers: ModifierFlags

    public init(keyCode: UInt16, modifiers: ModifierFlags) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    public static let returnKeyCode: UInt16 = 36
    public static let keypadEnterKeyCode: UInt16 = 76
    public static let leftArrowKeyCode: UInt16 = 123
    public static let rightArrowKeyCode: UInt16 = 124
    public static let downArrowKeyCode: UInt16 = 125
    public static let upArrowKeyCode: UInt16 = 126

    /// Matches an incoming key event, treating Return (36) and Keypad Enter (76) interchangeably.
    public func matches(keyCode incomingKeyCode: UInt16, modifiers incomingModifiers: ModifierFlags) -> Bool {
        guard modifiers == incomingModifiers else { return false }
        if keyCode == incomingKeyCode {
            return true
        }
        if (keyCode == Self.returnKeyCode && incomingKeyCode == Self.keypadEnterKeyCode)
            || (keyCode == Self.keypadEnterKeyCode && incomingKeyCode == Self.returnKeyCode) {
            return true
        }
        return false
    }

    public var displayString: String {
        modifiers.displayString + KeyCodeFormatter.displayName(for: keyCode)
    }
}

/// Selectable modifier presets for Window Throw (modifier + click & drag).
public enum ThrowModifierPreset: String, CaseIterable, Codable, Sendable, Hashable {
    case commandOption
    case controlOption
    case option
    case commandControl
    case commandShift

    public var modifiers: ModifierFlags {
        switch self {
        case .commandOption:  [.command, .option]
        case .controlOption:  [.control, .option]
        case .option:         [.option]
        case .commandControl: [.command, .control]
        case .commandShift:   [.command, .shift]
        }
    }

    public var shortLabel: String {
        modifiers.displayString
    }

    public var displayName: String {
        switch self {
        case .commandOption:  "Cmd + Opt (⌥⌘)"
        case .controlOption:  "Ctrl + Opt (⌃⌥)"
        case .option:         "Opt (⌥)"
        case .commandControl: "Ctrl + Cmd (⌃⌘)"
        case .commandShift:   "Shift + Cmd (⇧⌘)"
        }
    }
}

/// Selectable HUD layouts for the Opt+Tab window switcher.
public enum SwitcherLayout: String, CaseIterable, Codable, Sendable, Hashable {
    case horizontalThumbnails
    case verticalWithPreview
    case compactList

    public var displayName: String {
        switch self {
        case .horizontalThumbnails: "Horizontal Thumbnails"
        case .verticalWithPreview: "Vertical + Preview"
        case .compactList: "Compact List"
        }
    }

    public var usesThumbnails: Bool {
        self != .compactList
    }
}

/// Pure grid sizing calculator for the Horizontal Thumbnails switcher layout.
public struct SwitcherGridMetrics: Equatable, Sendable {
    public let columns: Int
    public let totalRows: Int
    public let visibleRows: Int

    public init(columns: Int, totalRows: Int, visibleRows: Int) {
        self.columns = columns
        self.totalRows = totalRows
        self.visibleRows = visibleRows
    }

    public static func compute(
        itemCount: Int,
        maxAvailableWidth: CGFloat,
        cardWidth: CGFloat,
        spacing: CGFloat,
        outerPadding: CGFloat,
        maxColumns: Int = 6,
        maxVisibleRows: Int = 3
    ) -> SwitcherGridMetrics {
        guard itemCount > 0 else {
            return SwitcherGridMetrics(columns: 1, totalRows: 1, visibleRows: 1)
        }
        let usableWidth = max(cardWidth, maxAvailableWidth - outerPadding * 2)
        let fittingColumns = max(1, Int(floor((usableWidth + spacing) / (cardWidth + spacing))))
        let columns = max(1, min(itemCount, min(maxColumns, fittingColumns)))
        let totalRows = Int(ceil(Double(itemCount) / Double(columns)))
        let visibleRows = min(totalRows, maxVisibleRows)
        return SwitcherGridMetrics(columns: columns, totalRows: totalRows, visibleRows: visibleRows)
    }
}

/// Complete persisted shortcut, switcher, and per-display screen layout configuration for altSquare.
public struct ShortcutBindings: Codable, Equatable, Sendable {
    public var snapShortcuts: [SnapAction: KeyShortcut]
    public var throwModifier: ThrowModifierPreset
    public var switcherLayout: SwitcherLayout
    public var activeScreenLayout: ScreenLayoutPreset
    public var enabledScreenLayouts: [ScreenLayoutPreset]
    /// Optional per-display overrides keyed by `DisplayInfo.id`. Displays without an entry fall back to `activeScreenLayout`.
    public var displayScreenLayouts: [String: ScreenLayoutPreset]

    public init(
        snapShortcuts: [SnapAction: KeyShortcut],
        throwModifier: ThrowModifierPreset,
        switcherLayout: SwitcherLayout = .horizontalThumbnails,
        activeScreenLayout: ScreenLayoutPreset = .halves,
        enabledScreenLayouts: [ScreenLayoutPreset] = [.halves],
        displayScreenLayouts: [String: ScreenLayoutPreset] = [:]
    ) {
        self.snapShortcuts = snapShortcuts
        self.throwModifier = throwModifier
        self.switcherLayout = switcherLayout
        self.activeScreenLayout = activeScreenLayout
        self.displayScreenLayouts = displayScreenLayouts
        self.enabledScreenLayouts = Self.normalizeEnabledLayouts(
            enabledScreenLayouts,
            ensuringActive: activeScreenLayout,
            displayLayouts: displayScreenLayouts
        )
    }

    private enum CodingKeys: String, CodingKey {
        case snapShortcuts
        case throwModifier
        case switcherLayout
        case activeScreenLayout
        case enabledScreenLayouts
        case displayScreenLayouts
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        snapShortcuts = try container.decode([SnapAction: KeyShortcut].self, forKey: .snapShortcuts)
        throwModifier = try container.decode(ThrowModifierPreset.self, forKey: .throwModifier)
        switcherLayout = try container.decodeIfPresent(SwitcherLayout.self, forKey: .switcherLayout) ?? .horizontalThumbnails
        let decodedActive = try container.decodeIfPresent(ScreenLayoutPreset.self, forKey: .activeScreenLayout) ?? .halves
        let decodedEnabled = try container.decodeIfPresent([ScreenLayoutPreset].self, forKey: .enabledScreenLayouts) ?? [.halves]
        let decodedPerDisplay = try container.decodeIfPresent([String: ScreenLayoutPreset].self, forKey: .displayScreenLayouts) ?? [:]
        activeScreenLayout = decodedActive
        displayScreenLayouts = decodedPerDisplay
        enabledScreenLayouts = Self.normalizeEnabledLayouts(
            decodedEnabled,
            ensuringActive: decodedActive,
            displayLayouts: decodedPerDisplay
        )
    }

    public static let defaults = ShortcutBindings(
        snapShortcuts: [
            .leftHalf: KeyShortcut(keyCode: KeyShortcut.leftArrowKeyCode, modifiers: [.command, .option]),
            .rightHalf: KeyShortcut(keyCode: KeyShortcut.rightArrowKeyCode, modifiers: [.command, .option]),
            .fullscreen: KeyShortcut(keyCode: KeyShortcut.returnKeyCode, modifiers: [.command, .option]),
        ],
        throwModifier: .commandOption,
        switcherLayout: .horizontalThumbnails,
        activeScreenLayout: .halves,
        enabledScreenLayouts: [.halves],
        displayScreenLayouts: [:]
    )

    /// Returns the active layout for `displayID` (falling back to the global default `activeScreenLayout`).
    public func screenLayout(forDisplayID displayID: String?) -> ScreenLayoutPreset {
        guard let displayID else { return activeScreenLayout }
        return displayScreenLayouts[displayID] ?? activeScreenLayout
    }

    /// Returns updated bindings with `preset` set as the global default (and ensures it is enabled in the menu bar).
    public func settingActiveScreenLayout(_ preset: ScreenLayoutPreset) -> ShortcutBindings {
        var copy = self
        copy.activeScreenLayout = preset
        copy.enabledScreenLayouts = Self.normalizeEnabledLayouts(
            copy.enabledScreenLayouts,
            ensuringActive: preset,
            displayLayouts: copy.displayScreenLayouts
        )
        return copy
    }

    /// Assigns `preset` to a specific display (and ensures `preset` appears in `enabledScreenLayouts`).
    public func settingScreenLayout(_ preset: ScreenLayoutPreset, forDisplayID displayID: String) -> ShortcutBindings {
        var copy = self
        copy.displayScreenLayouts[displayID] = preset
        copy.enabledScreenLayouts = Self.normalizeEnabledLayouts(
            copy.enabledScreenLayouts,
            ensuringActive: copy.activeScreenLayout,
            displayLayouts: copy.displayScreenLayouts
        )
        return copy
    }

    /// Toggles whether `preset` appears in the menu bar dropdown while guaranteeing at least one layout remains enabled.
    public func settingScreenLayout(_ preset: ScreenLayoutPreset, enabled: Bool) -> ShortcutBindings {
        var copy = self
        var set = Set(copy.enabledScreenLayouts)
        if enabled {
            set.insert(preset)
        } else {
            guard set.count > 1 || !set.contains(preset) else {
                return copy
            }
            set.remove(preset)
        }
        let ordered = ScreenLayoutPreset.allCases.filter { set.contains($0) }
        copy.enabledScreenLayouts = ordered.isEmpty ? [.halves] : ordered
        let fallback = copy.enabledScreenLayouts[0]
        if !copy.enabledScreenLayouts.contains(copy.activeScreenLayout) {
            copy.activeScreenLayout = fallback
        }
        for (dispID, assigned) in copy.displayScreenLayouts where !copy.enabledScreenLayouts.contains(assigned) {
            copy.displayScreenLayouts[dispID] = fallback
        }
        return copy
    }

    private static func normalizeEnabledLayouts(
        _ layouts: [ScreenLayoutPreset],
        ensuringActive active: ScreenLayoutPreset,
        displayLayouts: [String: ScreenLayoutPreset]
    ) -> [ScreenLayoutPreset] {
        var set = Set(layouts)
        set.insert(active)
        for preset in displayLayouts.values {
            set.insert(preset)
        }
        return ScreenLayoutPreset.allCases.filter { set.contains($0) }
    }

    public func shortcut(for action: SnapAction) -> KeyShortcut? {
        snapShortcuts[action]
    }

    public func action(matching keyCode: UInt16, modifiers: ModifierFlags) -> SnapAction? {
        for action in SnapAction.allCases {
            if let shortcut = snapShortcuts[action], shortcut.matches(keyCode: keyCode, modifiers: modifiers) {
                return action
            }
        }
        return nil
    }

    /// Returns updated bindings with `shortcut` assigned to `action`, clearing any conflicting action that had the same shortcut.
    public func updating(shortcut: KeyShortcut?, for action: SnapAction) -> ShortcutBindings {
        var copy = self
        if let shortcut {
            for existingAction in SnapAction.allCases where existingAction != action {
                if let existing = copy.snapShortcuts[existingAction],
                   existing.matches(keyCode: shortcut.keyCode, modifiers: shortcut.modifiers) {
                    copy.snapShortcuts.removeValue(forKey: existingAction)
                }
            }
            copy.snapShortcuts[action] = shortcut
        } else {
            copy.snapShortcuts.removeValue(forKey: action)
        }
        return copy
    }
}

/// Maps common ANSI macOS virtual key codes to readable symbols.
public enum KeyCodeFormatter {
    public static func displayName(for keyCode: UInt16) -> String {
        switch keyCode {
        case 0: "A"
        case 1: "S"
        case 2: "D"
        case 3: "F"
        case 4: "H"
        case 5: "G"
        case 6: "Z"
        case 7: "X"
        case 8: "C"
        case 9: "V"
        case 11: "B"
        case 12: "Q"
        case 13: "W"
        case 14: "E"
        case 15: "R"
        case 16: "Y"
        case 17: "T"
        case 18: "1"
        case 19: "2"
        case 20: "3"
        case 21: "4"
        case 22: "6"
        case 23: "5"
        case 24: "="
        case 25: "9"
        case 26: "7"
        case 27: "-"
        case 28: "8"
        case 29: "0"
        case 30: "]"
        case 31: "O"
        case 32: "U"
        case 33: "["
        case 34: "I"
        case 35: "P"
        case 36: "↩"
        case 37: "L"
        case 38: "J"
        case 39: "'"
        case 40: "K"
        case 41: ";"
        case 42: "\\"
        case 43: ","
        case 44: "/"
        case 45: "N"
        case 46: "M"
        case 47: "."
        case 48: "⇥"
        case 49: "Space"
        case 50: "`"
        case 51: "⌫"
        case 53: "⎋"
        case 76: "⌤"
        case 122: "F1"
        case 120: "F2"
        case 99: "F3"
        case 118: "F4"
        case 96: "F5"
        case 97: "F6"
        case 98: "F7"
        case 100: "F8"
        case 101: "F9"
        case 109: "F10"
        case 103: "F11"
        case 111: "F12"
        case 123: "←"
        case 124: "→"
        case 125: "↓"
        case 126: "↑"
        default: "Key(\(keyCode))"
        }
    }
}
