import AltSquareCore
import AppKit
import CoreGraphics

extension ModifierFlags {
    init(cgEventFlags flags: CGEventFlags) {
        var result: ModifierFlags = []
        if flags.contains(.maskControl) { result.insert(.control) }
        if flags.contains(.maskAlternate) { result.insert(.option) }
        if flags.contains(.maskShift) { result.insert(.shift) }
        if flags.contains(.maskCommand) { result.insert(.command) }
        self = result
    }

    init(nsEventFlags flags: NSEvent.ModifierFlags) {
        var result: ModifierFlags = []
        if flags.contains(.control) { result.insert(.control) }
        if flags.contains(.option) { result.insert(.option) }
        if flags.contains(.shift) { result.insert(.shift) }
        if flags.contains(.command) { result.insert(.command) }
        self = result
    }
}

/// Persists customizable keyboard shortcuts and Window Throw modifier in `UserDefaults`.
@MainActor
final class ShortcutStore {
    private static let storageKey = "altSquare.shortcutBindings.v1"

    private let defaults: UserDefaults
    private(set) var bindings: ShortcutBindings
    var onChange: (() -> Void)?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.storageKey),
           let decoded = try? JSONDecoder().decode(ShortcutBindings.self, from: data) {
            self.bindings = decoded
        } else {
            self.bindings = .defaults
        }
    }

    func setShortcut(_ shortcut: KeyShortcut?, for action: SnapAction) {
        bindings = bindings.updating(shortcut: shortcut, for: action)
        save()
    }

    func setThrowModifier(_ preset: ThrowModifierPreset) {
        bindings.throwModifier = preset
        save()
    }

    func setSwitcherLayout(_ layout: SwitcherLayout) {
        bindings.switcherLayout = layout
        save()
    }

    func setActiveScreenLayout(_ layout: ScreenLayoutPreset) {
        bindings = bindings.settingActiveScreenLayout(layout)
        save()
    }

    func setScreenLayout(_ layout: ScreenLayoutPreset, forDisplayID displayID: String) {
        bindings = bindings.settingScreenLayout(layout, forDisplayID: displayID)
        save()
    }

    func setScreenLayout(_ layout: ScreenLayoutPreset, enabled: Bool) {
        bindings = bindings.settingScreenLayout(layout, enabled: enabled)
        save()
    }

    func resetToDefaults() {
        bindings = .defaults
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(bindings) {
            defaults.set(data, forKey: Self.storageKey)
        }
        onChange?()
    }
}
