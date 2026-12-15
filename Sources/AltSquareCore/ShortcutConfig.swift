import CoreGraphics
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

/// One connected screen inside a `ScreenSetup`, with the layout chosen for it in that setup.
public struct SetupScreen: Codable, Equatable, Sendable, Hashable {
    /// Stable screen identity (`DisplayInfo.id`), the same every time this screen is connected.
    public let id: String
    public var name: String
    /// Id of the layout chosen for this screen, built in or saved. Resolve it with `ShortcutBindings.layout(withID:)`.
    public var layoutID: String
    /// Screen size in points as last seen, so setups can be drawn to scale even when not connected.
    public var pointWidth: Double?
    public var pointHeight: Double?

    public init(
        id: String,
        name: String,
        layoutID: String,
        pointWidth: Double? = nil,
        pointHeight: Double? = nil
    ) {
        self.id = id
        self.name = name
        self.layoutID = layoutID
        self.pointWidth = pointWidth
        self.pointHeight = pointHeight
    }

    /// The layout id is stored as `layout`, where older settings kept a built-in layout's name
    /// (`"halves"` etc.). Built-in ids are those same names, so older settings load unchanged.
    private enum CodingKeys: String, CodingKey {
        case id
        case name
        case layoutID = "layout"
        case pointWidth
        case pointHeight
    }

    /// Size to draw this screen at, falling back to a generic 16:10 screen when the size is unknown.
    public var drawingSize: CGSize {
        guard let pointWidth, let pointHeight, pointWidth > 0, pointHeight > 0 else {
            return CGSize(width: 1600, height: 1000)
        }
        return CGSize(width: pointWidth, height: pointHeight)
    }
}

/// A screen that is connected right now, as reported by the system.
public struct ConnectedScreen: Equatable, Sendable {
    public let id: String
    public let name: String
    public let size: CGSize?

    public init(id: String, name: String, size: CGSize? = nil) {
        self.id = id
        self.name = name
        self.size = size
    }
}

/// A remembered combination of connected screens (e.g. "laptop only" or "laptop + monitor"),
/// each with its own layout. Screens are kept in left-to-right order as last seen.
public struct ScreenSetup: Codable, Equatable, Sendable, Hashable {
    public var screens: [SetupScreen]
    /// A name the user gave this setup (e.g. "Desk"). When nil the name is built from its screens.
    public var customName: String?

    public init(screens: [SetupScreen], customName: String? = nil) {
        self.screens = screens
        self.customName = customName
    }

    /// Identifies a setup by which screens are connected, regardless of their arrangement.
    public var key: String {
        Self.key(forScreenIDs: screens.map(\.id))
    }

    public static func key(forScreenIDs ids: [String]) -> String {
        ids.sorted().joined(separator: "+")
    }

    public var displayName: String {
        screens.enumerated()
            .map { index, screen in screen.name.isEmpty ? "Display \(index + 1)" : screen.name }
            .joined(separator: " + ")
    }
}

/// Complete persisted shortcut, switcher, and screen layout configuration for altSquare.
public struct ShortcutBindings: Codable, Equatable, Sendable {
    public var snapShortcuts: [SnapAction: KeyShortcut]
    public var zoneShortcutsEnabled = false
    public var throwModifier: ThrowModifierPreset
    public var switcherLayout: SwitcherLayout
    /// Every combination of screens seen so far, in the order first seen.
    public var setups: [ScreenSetup]
    /// Key of the setup matching the screens connected right now.
    public var currentSetupKey: String?
    /// Names the user has given to screens, keyed by screen identity. Used wherever a screen is shown.
    public var screenNicknames: [String: String]
    /// Layouts the user made, listed after the built-in ones.
    public var savedLayouts: [ScreenLayout]
    /// Layouts, built in or saved, the user chose to leave out of the layout menus.
    public var hiddenLayoutIDs: Set<String>

    /// Layout given to a screen that has never been seen in any setup, or whose layout no longer exists.
    public static let defaultScreenLayout: ScreenLayout = .halves

    public init(
        snapShortcuts: [SnapAction: KeyShortcut],
        throwModifier: ThrowModifierPreset,
        switcherLayout: SwitcherLayout = .horizontalThumbnails,
        setups: [ScreenSetup] = [],
        currentSetupKey: String? = nil,
        screenNicknames: [String: String] = [:],
        savedLayouts: [ScreenLayout] = [],
        hiddenLayoutIDs: Set<String> = []
    ) {
        self.snapShortcuts = snapShortcuts
        self.throwModifier = throwModifier
        self.switcherLayout = switcherLayout
        self.setups = setups
        self.currentSetupKey = currentSetupKey
        self.screenNicknames = screenNicknames
        self.savedLayouts = savedLayouts
        self.hiddenLayoutIDs = hiddenLayoutIDs
    }

    private enum CodingKeys: String, CodingKey {
        case snapShortcuts
        case zoneShortcutsEnabled
        case throwModifier
        case switcherLayout
        case setups
        case currentSetupKey
        case screenNicknames
        case savedLayouts
        case hiddenLayoutIDs
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        snapShortcuts = try container.decode([SnapAction: KeyShortcut].self, forKey: .snapShortcuts)
        zoneShortcutsEnabled = try container.decodeIfPresent(Bool.self, forKey: .zoneShortcutsEnabled) ?? false
        throwModifier = try container.decode(ThrowModifierPreset.self, forKey: .throwModifier)
        switcherLayout = try container.decodeIfPresent(SwitcherLayout.self, forKey: .switcherLayout) ?? .horizontalThumbnails
        setups = try container.decodeIfPresent([ScreenSetup].self, forKey: .setups) ?? []
        currentSetupKey = try container.decodeIfPresent(String.self, forKey: .currentSetupKey)
        screenNicknames = try container.decodeIfPresent([String: String].self, forKey: .screenNicknames) ?? [:]
        // A saved layout that reuses a built-in id, or has no zones, is ignored rather than trusted.
        savedLayouts = (try container.decodeIfPresent([ScreenLayout].self, forKey: .savedLayouts) ?? [])
            .filter { !$0.isBuiltIn && !$0.zones.isEmpty }
        hiddenLayoutIDs = try container.decodeIfPresent(Set<String>.self, forKey: .hiddenLayoutIDs) ?? []
    }

    public static let defaults = ShortcutBindings(
        snapShortcuts: [
            .leftHalf: KeyShortcut(keyCode: KeyShortcut.leftArrowKeyCode, modifiers: [.command, .option]),
            .rightHalf: KeyShortcut(keyCode: KeyShortcut.rightArrowKeyCode, modifiers: [.command, .option]),
            .fullscreen: KeyShortcut(keyCode: KeyShortcut.returnKeyCode, modifiers: [.command, .option]),
        ],
        throwModifier: .commandOption,
        switcherLayout: .horizontalThumbnails
    )

    /// The setup matching the screens connected right now, if one has been entered.
    public var currentSetup: ScreenSetup? {
        guard let currentSetupKey else { return nil }
        return setups.first { $0.key == currentSetupKey }
    }

    /// The name to show for a screen: the user's nickname if they gave one, else the system's name.
    public func screenName(forID id: String, systemName: String) -> String {
        if let nickname = screenNicknames[id], !nickname.isEmpty {
            return nickname
        }
        return systemName.isEmpty ? "Display" : systemName
    }

    /// The name to show for a setup: the user's name for it if they gave one, else `automaticName`.
    public func displayName(for setup: ScreenSetup) -> String {
        if let customName = setup.customName, !customName.isEmpty {
            return customName
        }
        return automaticName(for: setup)
    }

    /// A setup's name built from its screens' names in left-to-right order.
    public func automaticName(for setup: ScreenSetup) -> String {
        setup.screens
            .map { screenName(forID: $0.id, systemName: $0.name) }
            .joined(separator: " + ")
    }

    /// Names a setup. An empty name, or one equal to the automatic name, removes the custom name.
    public func settingSetupName(_ name: String?, forSetupWithKey key: String) -> ShortcutBindings {
        var copy = self
        guard let index = copy.setups.firstIndex(where: { $0.key == key }) else { return self }
        let trimmed = (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let isAutomatic = trimmed.isEmpty || trimmed == automaticName(for: copy.setups[index])
        copy.setups[index].customName = isAutomatic ? nil : trimmed
        return copy
    }

    /// Forgets a remembered setup and its layouts. The connected setup cannot be forgotten.
    /// Nicknames of screens that no longer appear in any setup are dropped with it.
    public func forgettingSetup(withKey key: String) -> ShortcutBindings {
        guard key != currentSetupKey, setups.contains(where: { $0.key == key }) else { return self }
        var copy = self
        copy.setups.removeAll { $0.key == key }
        let remainingIDs = Set(copy.setups.flatMap { $0.screens.map(\.id) })
        copy.screenNicknames = copy.screenNicknames.filter { remainingIDs.contains($0.key) }
        return copy
    }

    /// Gives a screen a nickname. An empty name, or one equal to the system's, removes the nickname.
    public func settingNickname(_ nickname: String?, forScreenID id: String, systemName: String) -> ShortcutBindings {
        var copy = self
        let trimmed = (nickname ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == systemName {
            copy.screenNicknames[id] = nil
        } else {
            copy.screenNicknames[id] = trimmed
        }
        return copy
    }

    /// Every layout a screen can use: the built-in ones, then the saved ones.
    public var allLayouts: [ScreenLayout] {
        ScreenLayout.builtIns + savedLayouts
    }

    /// The layouts to offer in a screen's layout menu: every layout that is not hidden, plus the one
    /// the screen is using even if it is hidden, so the menu can always show the current choice.
    public func menuLayouts(currentID: String) -> [ScreenLayout] {
        allLayouts.filter { !hiddenLayoutIDs.contains($0.id) || $0.id == currentID }
    }

    /// Hides a layout from the layout menus, or shows it again. Screens already using it keep it.
    public func settingLayout(withID id: String, hidden: Bool) -> ShortcutBindings {
        guard allLayouts.contains(where: { $0.id == id }) else { return self }
        var copy = self
        if hidden {
            copy.hiddenLayoutIDs.insert(id)
        } else {
            copy.hiddenLayoutIDs.remove(id)
        }
        return copy
    }

    /// Looks a layout up by id. An id that no longer exists gives `defaultScreenLayout`.
    public func layout(withID id: String) -> ScreenLayout {
        ScreenLayout.builtIn(withID: id)
            ?? savedLayouts.first { $0.id == id }
            ?? Self.defaultScreenLayout
    }

    /// The layout a remembered screen uses.
    public func layout(for screen: SetupScreen) -> ScreenLayout {
        layout(withID: screen.layoutID)
    }

    /// A name for the next saved layout that no layout uses yet: "Layout 1", "Layout 2", …
    public var suggestedLayoutName: String {
        let taken = Set(allLayouts.map(\.name))
        var number = savedLayouts.count + 1
        while taken.contains("Layout \(number)") {
            number += 1
        }
        return "Layout \(number)"
    }

    /// Saves a new layout with the same zones as `source`. Returns the new layout too, so it can be
    /// assigned to a screen. An empty name gives `suggestedLayoutName`.
    public func addingSavedLayout(
        named name: String,
        copying source: ScreenLayout,
        id: String = "custom-" + UUID().uuidString
    ) -> (bindings: ShortcutBindings, layout: ScreenLayout) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let layout = ScreenLayout(id: id, name: trimmed.isEmpty ? suggestedLayoutName : trimmed, zones: source.zones)
        guard !layout.isBuiltIn, !savedLayouts.contains(where: { $0.id == id }) else {
            return (self, source)
        }
        var copy = self
        copy.savedLayouts.append(layout)
        return (copy, layout)
    }

    /// Renames a saved layout. Built-in layouts and empty names are left alone.
    public func renamingSavedLayout(withID id: String, to name: String) -> ShortcutBindings {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let index = savedLayouts.firstIndex(where: { $0.id == id }) else { return self }
        var copy = self
        copy.savedLayouts[index].name = trimmed
        return copy
    }

    /// Replaces a saved layout's zones (after editing). Built-in layouts and empty zone lists are left alone.
    public func settingZones(_ zones: [LayoutZone], forSavedLayoutWithID id: String) -> ShortcutBindings {
        guard !zones.isEmpty, let index = savedLayouts.firstIndex(where: { $0.id == id }) else { return self }
        var copy = self
        copy.savedLayouts[index].zones = zones
        return copy
    }

    /// Deletes a saved layout. Screens using it, in any setup, go back to `defaultScreenLayout`.
    public func deletingSavedLayout(withID id: String) -> ShortcutBindings {
        guard savedLayouts.contains(where: { $0.id == id }) else { return self }
        var copy = self
        copy.savedLayouts.removeAll { $0.id == id }
        copy.hiddenLayoutIDs.remove(id)
        for setupIndex in copy.setups.indices {
            for screenIndex in copy.setups[setupIndex].screens.indices
            where copy.setups[setupIndex].screens[screenIndex].layoutID == id {
                copy.setups[setupIndex].screens[screenIndex].layoutID = Self.defaultScreenLayout.id
            }
        }
        return copy
    }

    /// How many screens, across all setups, use the layout with this id.
    public func screenCount(usingLayoutWithID id: String) -> Int {
        setups.reduce(0) { $0 + $1.screens.filter { $0.layoutID == id }.count }
    }

    /// Returns the layout for `displayID` in the current setup.
    public func screenLayout(forDisplayID displayID: String?) -> ScreenLayout {
        guard let displayID,
              let screen = currentSetup?.screens.first(where: { $0.id == displayID })
        else {
            return Self.defaultScreenLayout
        }
        return layout(for: screen)
    }

    /// Makes the given connected screens the current setup.
    ///
    /// A setup seen before keeps its layouts (only names and order are refreshed). A setup seen for the
    /// first time starts each screen on the layout it had in the setup being left, else in any other
    /// setup, else `defaultScreenLayout`.
    public func enteringSetup(screens connected: [ConnectedScreen]) -> ShortcutBindings {
        var copy = self
        let key = ScreenSetup.key(forScreenIDs: connected.map(\.id))
        copy.currentSetupKey = key

        if let index = copy.setups.firstIndex(where: { $0.key == key }) {
            let existing = copy.setups[index]
            copy.setups[index].screens = connected.map { item in
                let layoutID = existing.screens.first { $0.id == item.id }?.layoutID ?? Self.defaultScreenLayout.id
                return Self.makeScreen(item, layoutID: layoutID)
            }
            return copy
        }

        let previous = currentSetup
        let screens = connected.map { item in
            let inherited = previous?.screens.first { $0.id == item.id }?.layoutID
                ?? setups.reversed().lazy.compactMap { $0.screens.first { $0.id == item.id }?.layoutID }.first
            return Self.makeScreen(item, layoutID: inherited ?? Self.defaultScreenLayout.id)
        }
        copy.setups.append(ScreenSetup(screens: screens))
        return copy
    }

    private static func makeScreen(_ connected: ConnectedScreen, layoutID: String) -> SetupScreen {
        SetupScreen(
            id: connected.id,
            name: connected.name,
            layoutID: layoutID,
            pointWidth: connected.size.map { Double($0.width) },
            pointHeight: connected.size.map { Double($0.height) }
        )
    }

    /// Assigns `layout` to a screen in the current setup only; other setups are left alone.
    public func settingScreenLayout(_ layout: ScreenLayout, forDisplayID displayID: String) -> ShortcutBindings {
        guard let currentSetupKey else { return self }
        return settingScreenLayout(layout, forDisplayID: displayID, inSetupWithKey: currentSetupKey)
    }

    /// Assigns `layout` to a screen in a specific remembered setup (connected or not).
    public func settingScreenLayout(
        _ layout: ScreenLayout,
        forDisplayID displayID: String,
        inSetupWithKey key: String
    ) -> ShortcutBindings {
        var copy = self
        guard let setupIndex = copy.setups.firstIndex(where: { $0.key == key }),
              let screenIndex = copy.setups[setupIndex].screens.firstIndex(where: { $0.id == displayID })
        else {
            return self
        }
        copy.setups[setupIndex].screens[screenIndex].layoutID = layout.id
        return copy
    }

    public func shortcut(for action: SnapAction) -> KeyShortcut? {
        snapShortcuts[action]
    }

    public func action(matching keyCode: UInt16, modifiers: ModifierFlags) -> SnapAction? {
        for action in SnapAction.allCases {
            if !zoneShortcutsEnabled && (action == .leftHalf || action == .rightHalf) { continue }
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
