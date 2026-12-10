import AltSquareCore
import AppKit

/// A layout drawn as one screen outline whose lines can be dragged: the lines between columns move
/// left and right, the line inside a split column moves up and down. Clicking a column selects it.
/// When not editable it is only a picture.
@MainActor
final class LayoutEditorView: NSView {
    /// Called when an edit is finished (mouse released, or a column added, removed or split).
    var onCommit: ((ColumnLayout) -> Void)?
    var onSelectionChange: (() -> Void)?

    private(set) var columns: ColumnLayout
    private(set) var selectedColumn: Int?
    private let isEditable: Bool

    private enum Line: Equatable {
        case divider(Int)
        case split(column: Int)
    }

    private var draggedLine: Line?
    private static let grabDistance: CGFloat = 5

    init(columns: ColumnLayout, isEditable: Bool) {
        self.columns = columns
        self.isEditable = isEditable
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override var isFlipped: Bool { true }

    /// Shows `newColumns` unless a drag is in progress (the drag's own state is newer).
    func update(columns newColumns: ColumnLayout) {
        guard draggedLine == nil, newColumns != columns else { return }
        columns = newColumns
        if let selectedColumn, selectedColumn >= columns.columns.count {
            self.selectedColumn = nil
        }
        refresh()
    }

    // MARK: - Column actions

    /// The column the buttons act on: the selected one, else the widest.
    private var targetColumn: Int {
        selectedColumn ?? columns.widestColumnIndex
    }

    var canAddColumn: Bool { columns.canDivideColumn(targetColumn) }
    var canRemoveColumn: Bool { selectedColumn.map { columns.canRemoveColumn($0) } ?? false }
    var canToggleSplit: Bool { selectedColumn.map { columns.canToggleSplit(inColumn: $0) } ?? false }
    var selectedColumnIsSplit: Bool { selectedColumn.map { columns.columns[$0].split != nil } ?? false }

    func addColumn() {
        guard columns.divideColumn(targetColumn) else { return }
        commit()
    }

    func removeSelectedColumn() {
        guard let selectedColumn, columns.removeColumn(selectedColumn) else { return }
        self.selectedColumn = nil
        commit()
    }

    func toggleSplitInSelectedColumn() {
        guard let selectedColumn, columns.toggleSplit(inColumn: selectedColumn) else { return }
        commit()
    }

    private func commit() {
        refresh()
        onCommit?(columns)
        onSelectionChange?()
    }

    private func refresh() {
        needsDisplay = true
        window?.invalidateCursorRects(for: self)
    }

    // MARK: - Geometry

    private var screenRect: NSRect {
        bounds.insetBy(dx: 1, dy: 1)
    }

    private func viewX(_ fraction: CGFloat) -> CGFloat {
        screenRect.minX + fraction * screenRect.width
    }

    private func viewY(_ fraction: CGFloat) -> CGFloat {
        screenRect.minY + fraction * screenRect.height
    }

    private func columnRect(_ index: Int) -> NSRect {
        let edges = columns.edges
        return NSRect(
            x: viewX(edges[index]),
            y: screenRect.minY,
            width: (edges[index + 1] - edges[index]) * screenRect.width,
            height: screenRect.height
        )
    }

    /// The draggable line under `point`, if any. Column lines win over split lines where they meet.
    private func line(at point: NSPoint) -> Line? {
        let edges = columns.edges
        for index in 0..<(columns.columns.count - 1)
        where abs(point.x - viewX(edges[index + 1])) <= Self.grabDistance {
            return .divider(index)
        }
        let column = columns.columnIndex(atX: (point.x - screenRect.minX) / max(screenRect.width, 1))
        if let split = columns.columns[column].split, abs(point.y - viewY(split)) <= Self.grabDistance {
            return .split(column: column)
        }
        return nil
    }

    // MARK: - Mouse

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        guard isEditable else { return }
        let point = convert(event.locationInWindow, from: nil)
        if let line = line(at: point) {
            draggedLine = line
            return
        }
        guard screenRect.contains(point) else { return }
        let column = columns.columnIndex(atX: (point.x - screenRect.minX) / max(screenRect.width, 1))
        selectedColumn = (selectedColumn == column) ? nil : column
        needsDisplay = true
        onSelectionChange?()
    }

    override func mouseDragged(with event: NSEvent) {
        guard let draggedLine else { return }
        let point = convert(event.locationInWindow, from: nil)
        switch draggedLine {
        case let .divider(index):
            columns.moveDivider(index, to: (point.x - screenRect.minX) / max(screenRect.width, 1))
        case let .split(column):
            columns.moveSplit(inColumn: column, to: (point.y - screenRect.minY) / max(screenRect.height, 1))
        }
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard draggedLine != nil else { return }
        draggedLine = nil
        commit()
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        guard isEditable else { return }
        let grab = Self.grabDistance
        let edges = columns.edges
        for (index, column) in columns.columns.enumerated() {
            if let split = column.split {
                let rect = columnRect(index)
                addCursorRect(
                    NSRect(x: rect.minX + grab, y: viewY(split) - grab, width: max(0, rect.width - grab * 2), height: grab * 2),
                    cursor: .resizeUpDown
                )
            }
            if index < columns.columns.count - 1 {
                addCursorRect(
                    NSRect(x: viewX(edges[index + 1]) - grab, y: screenRect.minY, width: grab * 2, height: screenRect.height),
                    cursor: .resizeLeftRight
                )
            }
        }
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        let screenRect = self.screenRect
        let outline = NSBezierPath(roundedRect: screenRect, xRadius: 8, yRadius: 8)
        NSColor.labelColor.withAlphaComponent(0.07).setFill()
        outline.fill()

        NSGraphicsContext.saveGraphicsState()
        outline.addClip()

        if let selectedColumn {
            NSColor.controlAccentColor.withAlphaComponent(0.22).setFill()
            columnRect(selectedColumn).fill()
        }

        let lines = NSBezierPath()
        lines.lineWidth = isEditable ? 1.5 : 1
        let edges = columns.edges
        for (index, column) in columns.columns.enumerated() {
            let rect = columnRect(index)
            if index < columns.columns.count - 1 {
                lines.move(to: NSPoint(x: viewX(edges[index + 1]), y: rect.minY))
                lines.line(to: NSPoint(x: viewX(edges[index + 1]), y: rect.maxY))
            }
            if let split = column.split {
                lines.move(to: NSPoint(x: rect.minX, y: viewY(split)))
                lines.line(to: NSPoint(x: rect.maxX, y: viewY(split)))
            }
        }
        NSColor.secondaryLabelColor.withAlphaComponent(isEditable ? 0.75 : 0.45).setStroke()
        lines.stroke()
        NSGraphicsContext.restoreGraphicsState()

        NSColor.secondaryLabelColor.withAlphaComponent(0.7).setStroke()
        outline.lineWidth = 1.5
        outline.stroke()

        // Each zone shows its number and, underneath, how much of the screen it takes.
        let numberAttributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 17, weight: .medium),
            .foregroundColor: NSColor.secondaryLabelColor,
        ]
        let sizeAttributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular),
            .foregroundColor: NSColor.tertiaryLabelColor,
        ]
        for zone in columns.zones {
            let rect = NSRect(
                x: viewX(zone.x),
                y: viewY(zone.y),
                width: zone.width * screenRect.width,
                height: zone.height * screenRect.height
            )
            let number = NSString(string: "\(zone.index + 1)")
            let numberSize = number.size(withAttributes: numberAttributes)
            let widthPercent = Int((zone.width * 100).rounded())
            let heightPercent = Int((zone.height * 100).rounded())
            let size = NSString(string: heightPercent == 100 ? "\(widthPercent)%" : "\(widthPercent) × \(heightPercent)%")
            let sizeSize = size.size(withAttributes: sizeAttributes)
            let showsSize = sizeSize.width <= rect.width - 4 && numberSize.height + sizeSize.height <= rect.height - 4
            let totalHeight = numberSize.height + (showsSize ? sizeSize.height : 0)
            let top = rect.midY - totalHeight / 2
            number.draw(at: NSPoint(x: rect.midX - numberSize.width / 2, y: top), withAttributes: numberAttributes)
            if showsSize {
                size.draw(
                    at: NSPoint(x: rect.midX - sizeSize.width / 2, y: top + numberSize.height),
                    withAttributes: sizeAttributes
                )
            }
        }
    }
}

/// The layout picked in the layouts list: drawn large, with its name and, for a saved layout,
/// buttons to add or remove a column and to split one into top and bottom.
@MainActor
final class LayoutDetailView: NSView {
    private let onZonesChange: ([LayoutZone]) -> Void
    private let nameLabel = NSTextField(labelWithString: "")
    private var editor: LayoutEditorView?
    private let addButton = NSButton(title: "Add Column", target: nil, action: nil)
    private let removeButton = NSButton(title: "Remove Column", target: nil, action: nil)
    private let splitButton = NSButton(title: "Split Top/Bottom", target: nil, action: nil)

    init(layout: ScreenLayout, pictureSize: CGSize, onZonesChange: @escaping ([LayoutZone]) -> Void) {
        self.onZonesChange = onZonesChange
        super.init(frame: .zero)

        // Every layout altSquare makes is columns; anything else is shown as a plain picture.
        let picture: NSView
        if let columns = ColumnLayout(zones: layout.zones) {
            let editor = LayoutEditorView(columns: columns, isEditable: !layout.isBuiltIn)
            editor.onCommit = { [weak self] columns in
                self?.onZonesChange(columns.zones)
            }
            editor.onSelectionChange = { [weak self] in
                self?.updateButtons()
            }
            self.editor = editor
            picture = editor
        } else {
            picture = LayoutWireframeView(layout: layout, startingZoneNumber: 1)
        }
        picture.translatesAutoresizingMaskIntoConstraints = false

        nameLabel.stringValue = layout.displayName
        nameLabel.font = NSFont.systemFont(ofSize: 12)
        nameLabel.alignment = .center
        nameLabel.lineBreakMode = .byTruncatingMiddle
        nameLabel.translatesAutoresizingMaskIntoConstraints = false

        let footer: NSView
        if layout.isBuiltIn || editor == nil {
            let note = NSTextField(labelWithString: "Built in. Press + to make a copy you can edit.")
            note.font = NSFont.systemFont(ofSize: 11)
            note.textColor = .tertiaryLabelColor
            footer = note
        } else {
            for (button, action) in [
                (addButton, #selector(addColumn)),
                (removeButton, #selector(removeColumn)),
                (splitButton, #selector(toggleSplit)),
            ] {
                button.target = self
                button.action = action
                button.bezelStyle = .rounded
                button.controlSize = .small
                button.font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
            }
            addButton.toolTip = "Cuts the selected column in two, or the widest when none is selected."
            removeButton.toolTip = "Click a column to select it first."
            splitButton.toolTip = "Click a column to select it first."
            let buttons = NSStackView(views: [addButton, removeButton, splitButton])
            buttons.orientation = .horizontal
            buttons.spacing = 8
            footer = buttons
        }
        footer.translatesAutoresizingMaskIntoConstraints = false

        addSubview(picture)
        addSubview(nameLabel)
        addSubview(footer)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: pictureSize.width),

            picture.topAnchor.constraint(equalTo: topAnchor),
            picture.centerXAnchor.constraint(equalTo: centerXAnchor),
            picture.widthAnchor.constraint(equalToConstant: pictureSize.width),
            picture.heightAnchor.constraint(equalToConstant: pictureSize.height),

            nameLabel.topAnchor.constraint(equalTo: picture.bottomAnchor, constant: 8),
            nameLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
            nameLabel.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor),

            footer.topAnchor.constraint(equalTo: nameLabel.bottomAnchor, constant: 10),
            footer.centerXAnchor.constraint(equalTo: centerXAnchor),
            footer.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        updateButtons()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    /// Shows the layout's current name and zones without rebuilding, so a selection survives edits.
    func update(layout: ScreenLayout) {
        if nameLabel.stringValue != layout.displayName {
            nameLabel.stringValue = layout.displayName
        }
        if let columns = ColumnLayout(zones: layout.zones) {
            editor?.update(columns: columns)
        }
        updateButtons()
    }

    private func updateButtons() {
        guard let editor else { return }
        addButton.isEnabled = editor.canAddColumn
        removeButton.isEnabled = editor.canRemoveColumn
        splitButton.isEnabled = editor.canToggleSplit
        splitButton.title = editor.selectedColumnIsSplit ? "Join Top/Bottom" : "Split Top/Bottom"
    }

    @objc private func addColumn() { editor?.addColumn() }
    @objc private func removeColumn() { editor?.removeSelectedColumn() }
    @objc private func toggleSplit() { editor?.toggleSplitInSelectedColumn() }
}
