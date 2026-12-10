import AltSquareCore
import AppKit

/// Small views used by the Settings "Screen Layouts" tab: the setups list and the screen tiles
/// (outline, name and layout menu) of the selected setup.

/// A view that reports clicks and shows a pointing-hand cursor.
@MainActor
class ClickableView: NSView {
    var onClick: (() -> Void)?

    override func mouseDown(with event: NSEvent) {
        onClick?()
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .pointingHand)
    }
}

/// Draws one screen as a single outline, cut into its layout's numbered zones by thin divider lines.
@MainActor
final class LayoutWireframeView: NSView {
    private let layout: ScreenLayout
    private let startingZoneNumber: Int

    init(layout: ScreenLayout, startingZoneNumber: Int) {
        self.layout = layout
        self.startingZoneNumber = startingZoneNumber
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        let screenRect = bounds.insetBy(dx: 1, dy: 1)
        let outline = NSBezierPath(roundedRect: screenRect, xRadius: 6, yRadius: 6)
        NSColor.labelColor.withAlphaComponent(0.07).setFill()
        outline.fill()

        // Dividers are clipped to the outline so they meet its rounded corners cleanly.
        NSGraphicsContext.saveGraphicsState()
        outline.addClip()
        NSColor.secondaryLabelColor.withAlphaComponent(0.45).setStroke()
        for zone in layout.zones {
            let rect = zone.frame(in: screenRect)
            let dividers = NSBezierPath()
            dividers.lineWidth = 1
            if rect.maxX < screenRect.maxX - 0.5 {
                dividers.move(to: NSPoint(x: rect.maxX, y: rect.minY))
                dividers.line(to: NSPoint(x: rect.maxX, y: rect.maxY))
            }
            if rect.maxY < screenRect.maxY - 0.5 {
                dividers.move(to: NSPoint(x: rect.minX, y: rect.maxY))
                dividers.line(to: NSPoint(x: rect.maxX, y: rect.maxY))
            }
            dividers.stroke()
        }
        NSGraphicsContext.restoreGraphicsState()

        NSColor.secondaryLabelColor.withAlphaComponent(0.7).setStroke()
        outline.lineWidth = 1.5
        outline.stroke()

        let fontSize = max(10, min(15, bounds.height * 0.16))
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: fontSize, weight: .medium),
            .foregroundColor: NSColor.secondaryLabelColor,
        ]
        for zone in layout.zones {
            let rect = zone.frame(in: screenRect)
            let text = NSString(string: "\(startingZoneNumber + zone.index)")
            let size = text.size(withAttributes: attributes)
            text.draw(
                at: NSPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2),
                withAttributes: attributes
            )
        }
    }
}

/// One row in the setups list: a single line at a fixed height, with a dot marking the connected setup.
@MainActor
final class SetupListRowView: ClickableView {
    static let rowHeight: CGFloat = 28

    var onRename: ((String) -> Void)?
    var onForget: (() -> Void)?

    private let titleLabel = RenamableLabel(frame: .zero)
    private let connectedDot = NSView()
    private var automaticName = ""
    private var hasCustomName = false
    private var isConnected = false

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 6

        titleLabel.font = NSFont.systemFont(ofSize: 12.5)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.onRename = { [weak self] name in self?.onRename?(name) }
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        connectedDot.wantsLayer = true
        connectedDot.layer?.cornerRadius = 3.5
        connectedDot.layer?.backgroundColor = NSColor.controlAccentColor.cgColor
        connectedDot.toolTip = "Connected now"
        connectedDot.translatesAutoresizingMaskIntoConstraints = false

        addSubview(titleLabel)
        addSubview(connectedDot)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: Self.rowHeight),

            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: connectedDot.leadingAnchor, constant: -6),

            connectedDot.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -9),
            connectedDot.centerYAnchor.constraint(equalTo: centerYAnchor),
            connectedDot.widthAnchor.constraint(equalToConstant: 7),
            connectedDot.heightAnchor.constraint(equalToConstant: 7),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    /// `automaticName` is the name built from the setup's screens; it differs from `title` once renamed.
    func configure(title: String, automaticName: String, isConnected: Bool, isSelected: Bool) {
        self.automaticName = automaticName
        self.hasCustomName = title != automaticName
        self.isConnected = isConnected
        if titleLabel.stringValue != title {
            titleLabel.stringValue = title
        }
        toolTip = hasCustomName ? "\(title): \(automaticName)" : title
        titleLabel.font = NSFont.systemFont(ofSize: 12.5, weight: isSelected ? .medium : .regular)
        connectedDot.isHidden = !isConnected
        layer?.backgroundColor = isSelected
            ? NSColor.labelColor.withAlphaComponent(0.10).cgColor
            : NSColor.clear.cgColor
    }

    /// Right-click: rename, go back to the automatic name, or forget the setup.
    override func menu(for event: NSEvent) -> NSMenu? {
        let contextMenu = NSMenu()
        contextMenu.autoenablesItems = false

        let renameItem = NSMenuItem(title: "Rename…", action: #selector(renameFromMenu), keyEquivalent: "")
        renameItem.target = self
        contextMenu.addItem(renameItem)

        if hasCustomName {
            let resetItem = NSMenuItem(
                title: "Use “\(automaticName)”",
                action: #selector(resetNameFromMenu),
                keyEquivalent: ""
            )
            resetItem.target = self
            contextMenu.addItem(resetItem)
        }

        contextMenu.addItem(.separator())
        let forgetItem = NSMenuItem(title: "Forget Setup", action: #selector(forgetFromMenu), keyEquivalent: "")
        forgetItem.target = self
        forgetItem.isEnabled = !isConnected
        if isConnected {
            forgetItem.toolTip = "The connected setup can't be forgotten."
        }
        contextMenu.addItem(forgetItem)
        return contextMenu
    }

    @objc private func renameFromMenu() {
        titleLabel.beginRenaming()
    }

    @objc private func resetNameFromMenu() {
        onRename?("")
    }

    @objc private func forgetFromMenu() {
        onForget?()
    }
}

/// A label that turns into a text field for renaming in place, on double-click or `beginRenaming()`.
/// Return or clicking away commits; Escape cancels.
@MainActor
final class RenamableLabel: NSTextField, NSTextFieldDelegate {
    var onRename: ((String) -> Void)?
    /// When false, double-clicking does nothing (used for built-in layouts, whose names are fixed).
    var allowsRenaming = true
    private var nameBeforeEditing = ""

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isEditable = false
        isSelectable = false
        isBordered = false
        drawsBackground = false
        focusRingType = .none
        delegate = self
        maximumNumberOfLines = 1
        cell?.usesSingleLineMode = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func mouseDown(with event: NSEvent) {
        guard event.clickCount == 2, allowsRenaming else {
            super.mouseDown(with: event)
            return
        }
        beginRenaming()
    }

    /// Switches the label into edit mode with its text selected.
    func beginRenaming() {
        guard !isEditable, allowsRenaming else { return }
        nameBeforeEditing = stringValue
        isEditable = true
        isSelectable = true
        drawsBackground = true
        backgroundColor = .textBackgroundColor
        window?.makeFirstResponder(self)
        currentEditor()?.selectAll(nil)
    }

    private func finishEditing(commit: Bool) {
        guard isEditable else { return }
        isEditable = false
        isSelectable = false
        drawsBackground = false
        let edited = stringValue
        stringValue = nameBeforeEditing
        if commit, edited != nameBeforeEditing {
            // Deferred: the handler rebuilds the view this label lives in.
            let handler = onRename
            DispatchQueue.main.async { handler?(edited) }
        }
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        finishEditing(commit: true)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if selector == #selector(NSResponder.cancelOperation(_:)) {
            // Discard the field editor's text first, or ending the edit would write it back.
            abortEditing()
            finishEditing(commit: false)
            window?.makeFirstResponder(nil)
            return true
        }
        return false
    }
}

/// One screen of a setup: its outline drawn to scale, its name, and a menu to choose its layout.
@MainActor
final class ScreenTileView: NSView {
    private let onSelectLayout: (ScreenLayout) -> Void
    private let layoutMenu = NSPopUpButton(frame: .zero, pullsDown: false)
    private var layoutMenuItems: LayoutMenuItems?
    private var currentLayoutItem: NSMenuItem?
    private let onRename: (String) -> Void
    private let nameLabel = RenamableLabel(frame: .zero)

    init(
        screen: SetupScreen,
        layout: ScreenLayout,
        layouts: [ScreenLayout],
        displayName: String,
        startingZoneNumber: Int,
        wireframeSize: CGSize,
        onSelectLayout: @escaping (ScreenLayout) -> Void,
        onRename: @escaping (String) -> Void
    ) {
        self.onSelectLayout = onSelectLayout
        self.onRename = onRename
        super.init(frame: .zero)

        let wireframe = LayoutWireframeView(layout: layout, startingZoneNumber: startingZoneNumber)
        wireframe.translatesAutoresizingMaskIntoConstraints = false

        nameLabel.stringValue = displayName
        nameLabel.onRename = onRename
        nameLabel.toolTip = displayName == screen.name || screen.name.isEmpty
            ? "Double-click or right-click to rename"
            : "\(screen.name). Double-click or right-click to rename."
        nameLabel.font = NSFont.systemFont(ofSize: 12)
        nameLabel.alignment = .center
        nameLabel.lineBreakMode = .byTruncatingMiddle
        nameLabel.translatesAutoresizingMaskIntoConstraints = false

        layoutMenu.controlSize = .small
        layoutMenu.font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        let items = LayoutMenuItems { [weak self] layout in
            self?.onSelectLayout(layout)
        }
        layoutMenuItems = items
        if let menu = layoutMenu.menu {
            currentLayoutItem = items.fill(menu, layouts: layouts, current: layout, showsThumbnails: false, checksCurrent: false)
        }
        if let currentLayoutItem {
            layoutMenu.select(currentLayoutItem)
        }
        layoutMenu.translatesAutoresizingMaskIntoConstraints = false

        addSubview(wireframe)
        addSubview(nameLabel)
        addSubview(layoutMenu)
        NSLayoutConstraint.activate([
            // The tile is as wide as its widest part, so a small screen's name is not cut off.
            widthAnchor.constraint(greaterThanOrEqualToConstant: wireframeSize.width),
            widthAnchor.constraint(greaterThanOrEqualTo: nameLabel.widthAnchor),
            widthAnchor.constraint(greaterThanOrEqualTo: layoutMenu.widthAnchor),
            widthAnchor.constraint(lessThanOrEqualToConstant: max(wireframeSize.width, 190)),

            wireframe.topAnchor.constraint(equalTo: topAnchor),
            wireframe.centerXAnchor.constraint(equalTo: centerXAnchor),
            wireframe.widthAnchor.constraint(equalToConstant: wireframeSize.width),
            wireframe.heightAnchor.constraint(equalToConstant: wireframeSize.height),

            nameLabel.topAnchor.constraint(equalTo: wireframe.bottomAnchor, constant: 8),
            nameLabel.centerXAnchor.constraint(equalTo: centerXAnchor),

            layoutMenu.topAnchor.constraint(equalTo: nameLabel.bottomAnchor, constant: 5),
            layoutMenu.centerXAnchor.constraint(equalTo: centerXAnchor),
            layoutMenu.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        nameLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        // Right-clicking the outline or the name offers renaming.
        let contextMenu = NSMenu()
        let renameItem = NSMenuItem(title: "Rename…", action: #selector(renameFromMenu), keyEquivalent: "")
        renameItem.target = self
        contextMenu.addItem(renameItem)
        if displayName != screen.name, !screen.name.isEmpty {
            let resetItem = NSMenuItem(
                title: "Use “\(screen.name)”",
                action: #selector(resetNameFromMenu),
                keyEquivalent: ""
            )
            resetItem.target = self
            contextMenu.addItem(resetItem)
        }
        menu = contextMenu
        wireframe.menu = contextMenu
        nameLabel.menu = contextMenu
    }

    @objc private func renameFromMenu() {
        nameLabel.beginRenaming()
    }

    @objc private func resetNameFromMenu() {
        onRename("")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }
}

/// One row in the layouts list: a checkbox for whether the layout is offered in the layout menus,
/// then its name. Saved layouts can be renamed (double-click or right-click) and deleted.
@MainActor
final class LayoutListRowView: ClickableView {
    static let rowHeight: CGFloat = 26

    var onToggleShown: ((Bool) -> Void)?
    var onRename: ((String) -> Void)?
    var onDelete: (() -> Void)?

    private let checkbox = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let titleLabel = RenamableLabel(frame: .zero)
    private var isBuiltIn = true

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 6

        checkbox.controlSize = .small
        checkbox.target = self
        checkbox.action = #selector(checkboxChanged)
        checkbox.toolTip = "Show in layout menus"
        checkbox.translatesAutoresizingMaskIntoConstraints = false

        titleLabel.font = NSFont.systemFont(ofSize: 12.5)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.onRename = { [weak self] name in self?.onRename?(name) }
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        addSubview(checkbox)
        addSubview(titleLabel)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: Self.rowHeight),

            checkbox.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            checkbox.centerYAnchor.constraint(equalTo: centerYAnchor),

            titleLabel.leadingAnchor.constraint(equalTo: checkbox.trailingAnchor, constant: 4),
            titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -8),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    func configure(name: String, isShown: Bool, isSelected: Bool, isBuiltIn: Bool) {
        self.isBuiltIn = isBuiltIn
        if titleLabel.stringValue != name {
            titleLabel.stringValue = name
        }
        titleLabel.allowsRenaming = !isBuiltIn
        titleLabel.font = NSFont.systemFont(ofSize: 12.5, weight: isSelected ? .medium : .regular)
        titleLabel.textColor = isShown ? .labelColor : .secondaryLabelColor
        checkbox.state = isShown ? .on : .off
        layer?.backgroundColor = isSelected
            ? NSColor.labelColor.withAlphaComponent(0.10).cgColor
            : NSColor.clear.cgColor
    }

    func beginRenaming() {
        titleLabel.beginRenaming()
    }

    @objc private func checkboxChanged() {
        onToggleShown?(checkbox.state == .on)
    }

    /// Right-click on a saved layout: rename or delete. Built-in layouts have no menu.
    override func menu(for event: NSEvent) -> NSMenu? {
        guard !isBuiltIn else { return nil }
        let contextMenu = NSMenu()
        let renameItem = NSMenuItem(title: "Rename…", action: #selector(renameFromMenu), keyEquivalent: "")
        renameItem.target = self
        contextMenu.addItem(renameItem)
        contextMenu.addItem(.separator())
        let deleteItem = NSMenuItem(title: "Delete Layout", action: #selector(deleteFromMenu), keyEquivalent: "")
        deleteItem.target = self
        contextMenu.addItem(deleteItem)
        return contextMenu
    }

    @objc private func renameFromMenu() {
        titleLabel.beginRenaming()
    }

    @objc private func deleteFromMenu() {
        onDelete?()
    }
}

/// The layout picked in the layouts list, drawn large with its name underneath.
@MainActor
final class LayoutDetailView: NSView {
    init(layout: ScreenLayout, wireframeSize: CGSize) {
        super.init(frame: .zero)

        let wireframe = LayoutWireframeView(layout: layout, startingZoneNumber: 1)
        wireframe.translatesAutoresizingMaskIntoConstraints = false

        let nameLabel = NSTextField(labelWithString: layout.displayName)
        nameLabel.font = NSFont.systemFont(ofSize: 12)
        nameLabel.alignment = .center
        nameLabel.lineBreakMode = .byTruncatingMiddle
        nameLabel.translatesAutoresizingMaskIntoConstraints = false

        addSubview(wireframe)
        addSubview(nameLabel)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: wireframeSize.width),

            wireframe.topAnchor.constraint(equalTo: topAnchor),
            wireframe.centerXAnchor.constraint(equalTo: centerXAnchor),
            wireframe.widthAnchor.constraint(equalToConstant: wireframeSize.width),
            wireframe.heightAnchor.constraint(equalToConstant: wireframeSize.height),

            nameLabel.topAnchor.constraint(equalTo: wireframe.bottomAnchor, constant: 8),
            nameLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
            nameLabel.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor),
            nameLabel.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }
}
