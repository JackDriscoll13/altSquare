import AltSquareCore
import AppKit

/// What can be chosen from a screen's layout menu, in Settings or in the menu bar.
enum LayoutMenuAction {
    case select(ScreenLayout)
    case new
    case rename
    case delete
}

/// Fills a menu with a screen's layout choices: the built-in layouts, the saved ones, then
/// New Layout… and, when the screen is on a saved layout, Rename… and Delete….
/// The same items are used by the Settings pop-up and the menu bar submenu.
@MainActor
final class LayoutMenuItems: NSObject {
    private let onAction: (LayoutMenuAction) -> Void
    private var layouts: [ScreenLayout] = []

    init(onAction: @escaping (LayoutMenuAction) -> Void) {
        self.onAction = onAction
    }

    /// Replaces `menu`'s items. Returns the item for `current`, so a pop-up can show it as selected.
    @discardableResult
    func fill(
        _ menu: NSMenu,
        layouts: [ScreenLayout],
        current: ScreenLayout,
        showsThumbnails: Bool,
        checksCurrent: Bool
    ) -> NSMenuItem? {
        self.layouts = layouts
        menu.removeAllItems()
        var currentItem: NSMenuItem?

        var wasBuiltIn = true
        for (index, layout) in layouts.enumerated() {
            if wasBuiltIn, !layout.isBuiltIn {
                menu.addItem(.separator())
            }
            wasBuiltIn = layout.isBuiltIn

            let item = NSMenuItem(title: layout.displayName, action: #selector(selectLayout(_:)), keyEquivalent: "")
            item.target = self
            item.tag = index
            if showsThumbnails {
                item.image = Self.thumbnail(for: layout)
            }
            if layout.id == current.id {
                currentItem = item
                if checksCurrent {
                    item.state = .on
                }
            }
            menu.addItem(item)
        }

        menu.addItem(.separator())
        menu.addItem(actionItem("New Layout…", #selector(newLayout)))
        if !current.isBuiltIn {
            menu.addItem(actionItem("Rename “\(current.displayName)”…", #selector(renameLayout)))
            menu.addItem(actionItem("Delete “\(current.displayName)”…", #selector(deleteLayout)))
        }
        return currentItem
    }

    private func actionItem(_ title: String, _ action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    @objc private func selectLayout(_ sender: NSMenuItem) {
        guard layouts.indices.contains(sender.tag) else { return }
        onAction(.select(layouts[sender.tag]))
    }

    @objc private func newLayout() { onAction(.new) }
    @objc private func renameLayout() { onAction(.rename) }
    @objc private func deleteLayout() { onAction(.delete) }

    /// Small template picture of a layout's zones, tinted by the menu like any other menu icon.
    static func thumbnail(for layout: ScreenLayout) -> NSImage {
        let size = NSSize(width: 22, height: 14)
        let zones = layout.zones
        let image = NSImage(size: size, flipped: true) { rect in
            let outline = rect.insetBy(dx: 0.5, dy: 0.5)
            NSColor.black.setStroke()
            let border = NSBezierPath(roundedRect: outline, xRadius: 2.5, yRadius: 2.5)
            border.lineWidth = 1
            border.stroke()

            let inner = rect.insetBy(dx: 2, dy: 2)
            NSColor.black.withAlphaComponent(0.45).setFill()
            for zone in zones {
                let frame = zone.frame(in: inner).insetBy(dx: 0.5, dy: 0.5)
                NSBezierPath(roundedRect: frame, xRadius: 1, yRadius: 1).fill()
            }
            return true
        }
        image.isTemplate = true
        return image
    }
}

/// Carries out a `LayoutMenuAction` for one screen, asking for a name or a confirmation where needed.
@MainActor
enum LayoutActions {
    /// `setupKey` nil means the setup connected right now.
    static func perform(
        _ action: LayoutMenuAction,
        displayID: String,
        setupKey: String?,
        store: ShortcutStore
    ) {
        guard let key = setupKey ?? store.bindings.currentSetupKey,
              let screen = store.bindings.setups.first(where: { $0.key == key })?
                  .screens.first(where: { $0.id == displayID })
        else { return }
        let current = store.bindings.layout(for: screen)

        switch action {
        case let .select(layout):
            store.setScreenLayout(layout, forDisplayID: displayID, inSetupWithKey: key)

        case .new:
            guard let name = askForName(
                title: "New Layout",
                message: "Starts as a copy of \(current.displayName).",
                value: store.bindings.suggestedLayoutName,
                confirm: "Save"
            ) else { return }
            let layout = store.addSavedLayout(named: name, copying: current)
            store.setScreenLayout(layout, forDisplayID: displayID, inSetupWithKey: key)

        case .rename:
            guard !current.isBuiltIn,
                  let name = askForName(title: "Rename Layout", message: "", value: current.displayName, confirm: "Rename")
            else { return }
            store.renameSavedLayout(withID: current.id, to: name)

        case .delete:
            guard !current.isBuiltIn else { return }
            let count = store.bindings.screenCount(usingLayoutWithID: current.id)
            let alert = NSAlert()
            alert.messageText = "Delete “\(current.displayName)”?"
            alert.informativeText = count == 1
                ? "The screen using it goes back to Halves."
                : "The \(count) screens using it go back to Halves."
            alert.addButton(withTitle: "Delete").hasDestructiveAction = true
            alert.addButton(withTitle: "Cancel")
            NSApp.activate(ignoringOtherApps: true)
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            store.deleteSavedLayout(withID: current.id)
        }
    }

    /// Asks for a name in a small dialog. Returns nil when cancelled or left empty.
    private static func askForName(title: String, message: String, value: String, confirm: String) -> String? {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: confirm)
        alert.addButton(withTitle: "Cancel")

        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 230, height: 24))
        field.stringValue = value
        field.placeholderString = "Name"
        alert.accessoryView = field
        alert.window.initialFirstResponder = field

        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : name
    }
}
