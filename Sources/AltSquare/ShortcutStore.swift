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

/// Persists shortcuts, the Window Throw modifier, and per-setup screen layouts in `UserDefaults`,
/// and keeps the current setup in step with the screens that are connected.
@MainActor
final class ShortcutStore {
    private static let storageKey = "altSquare.shortcutBindings.v1"

    private let defaults: UserDefaults
    private(set) var bindings: ShortcutBindings
    var onChange: (() -> Void)?
    private var screenObserver: NSObjectProtocol?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.storageKey),
           let decoded = try? JSONDecoder().decode(ShortcutBindings.self, from: data) {
            self.bindings = decoded
        } else {
            self.bindings = .defaults
        }

        // Registered before any other screen-change observer so they all read the new setup.
        syncCurrentSetup()
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.syncCurrentSetup()
            }
        }
    }

    func setShortcut(_ shortcut: KeyShortcut?, for action: SnapAction) {
        bindings = bindings.updating(shortcut: shortcut, for: action)
        save()
    }

    func setZoneShortcutsEnabled(_ enabled: Bool) {
        bindings.zoneShortcutsEnabled = enabled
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

    func setScreenLayout(_ layout: ScreenLayout, forDisplayID displayID: String) {
        bindings = bindings.settingScreenLayout(layout, forDisplayID: displayID)
        save()
    }

    /// Changes a screen's layout in any remembered setup, connected or not.
    func setScreenLayout(_ layout: ScreenLayout, forDisplayID displayID: String, inSetupWithKey key: String) {
        bindings = bindings.settingScreenLayout(layout, forDisplayID: displayID, inSetupWithKey: key)
        save()
    }

    /// Saves a new layout with the same zones as `source` and returns it.
    func addSavedLayout(named name: String, copying source: ScreenLayout) -> ScreenLayout {
        let result = bindings.addingSavedLayout(named: name, copying: source)
        bindings = result.bindings
        save()
        return result.layout
    }

    func renameSavedLayout(withID id: String, to name: String) {
        let updated = bindings.renamingSavedLayout(withID: id, to: name)
        guard updated != bindings else { return }
        bindings = updated
        save()
    }

    func setSavedLayoutZones(_ zones: [LayoutZone], withID id: String) {
        let updated = bindings.settingZones(zones, forSavedLayoutWithID: id)
        guard updated != bindings else { return }
        bindings = updated
        save()
    }

    func setLayoutHidden(_ hidden: Bool, withID id: String) {
        let updated = bindings.settingLayout(withID: id, hidden: hidden)
        guard updated != bindings else { return }
        bindings = updated
        save()
    }

    /// Deletes a saved layout; screens using it go back to Halves.
    func deleteSavedLayout(withID id: String) {
        let updated = bindings.deletingSavedLayout(withID: id)
        guard updated != bindings else { return }
        bindings = updated
        save()
    }

    func setNickname(_ nickname: String?, forScreenID id: String, systemName: String) {
        let updated = bindings.settingNickname(nickname, forScreenID: id, systemName: systemName)
        guard updated != bindings else { return }
        bindings = updated
        save()
    }

    func setSetupName(_ name: String?, forSetupWithKey key: String) {
        let updated = bindings.settingSetupName(name, forSetupWithKey: key)
        guard updated != bindings else { return }
        bindings = updated
        save()
    }

    func forgetSetup(withKey key: String) {
        let updated = bindings.forgettingSetup(withKey: key)
        guard updated != bindings else { return }
        bindings = updated
        save()
    }

    /// Points the bindings at the setup matching the connected screens, creating it the first time it is seen.
    func syncCurrentSetup() {
        let screens = DisplayProvider.currentDisplays().map {
            ConnectedScreen(id: $0.id, name: $0.name, size: $0.frame.size)
        }
        guard !screens.isEmpty else { return }
        let updated = bindings.enteringSetup(screens: screens)
        guard updated != bindings else { return }
        bindings = updated
        save()
    }

    func resetToDefaults() {
        bindings = .defaults
        syncCurrentSetup()
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(bindings) {
            defaults.set(data, forKey: Self.storageKey)
        }
        onChange?()
    }
}
