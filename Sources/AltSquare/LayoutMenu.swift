import AltSquareCore
import AppKit

/// Fills a menu with the layouts a screen can use: built-in ones, a separator, then saved ones.
/// The same items are used by the Settings pop-up and the menu bar submenu.
@MainActor
final class LayoutMenuItems: NSObject {
    private let onSelect: (ScreenLayout) -> Void
    private var layouts: [ScreenLayout] = []

    init(onSelect: @escaping (ScreenLayout) -> Void) {
        self.onSelect = onSelect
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

        var previousWasBuiltIn: Bool?
        for (index, layout) in layouts.enumerated() {
            if previousWasBuiltIn == true, !layout.isBuiltIn {
                menu.addItem(.separator())
            }
            previousWasBuiltIn = layout.isBuiltIn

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
        return currentItem
    }

    @objc private func selectLayout(_ sender: NSMenuItem) {
        guard layouts.indices.contains(sender.tag) else { return }
        onSelect(layouts[sender.tag])
    }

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
