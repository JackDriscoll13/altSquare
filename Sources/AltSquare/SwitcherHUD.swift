import AltSquareCore
import AppKit

/// Single clickable row inside the Step 3 switcher HUD (icon + title + app name + optional status badge).
@MainActor
private final class SwitcherRowView: NSView {
    private let onClick: () -> Void
    private var isSelectedRow: Bool = false

    init(entry: LiveWindowEntry, isSelected: Bool, onClick: @escaping () -> Void) {
        self.onClick = onClick
        self.isSelectedRow = isSelected
        super.init(frame: .zero)

        wantsLayer = true
        layer?.cornerRadius = 10
        updateSelectionStyle()

        let iconView = NSImageView()
        iconView.image = entry.icon ?? NSImage(systemSymbolName: "macwindow", accessibilityDescription: nil)
        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            iconView.widthAnchor.constraint(equalToConstant: 32),
            iconView.heightAnchor.constraint(equalToConstant: 32),
        ])

        let titleField = NSTextField(labelWithString: entry.item.displayTitle)
        titleField.font = NSFont.systemFont(ofSize: 14, weight: .medium)
        titleField.textColor = .labelColor
        titleField.lineBreakMode = .byTruncatingTail
        titleField.maximumNumberOfLines = 1
        titleField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        var subtitleParts = [entry.item.appName]
        if entry.item.isMinimized {
            subtitleParts.append("Minimized")
        } else if entry.item.isHidden {
            subtitleParts.append("Hidden")
        }
        let subtitleField = NSTextField(labelWithString: subtitleParts.joined(separator: " · "))
        subtitleField.font = NSFont.systemFont(ofSize: 11.5)
        subtitleField.textColor = .secondaryLabelColor
        subtitleField.lineBreakMode = .byTruncatingTail
        subtitleField.maximumNumberOfLines = 1

        let textStack = NSStackView(views: [titleField, subtitleField])
        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 2
        textStack.translatesAutoresizingMaskIntoConstraints = false

        let rowStack = NSStackView(views: [iconView, textStack])
        rowStack.orientation = .horizontal
        rowStack.alignment = .centerY
        rowStack.spacing = 12
        rowStack.edgeInsets = NSEdgeInsets(top: 8, left: 12, bottom: 8, right: 12)
        rowStack.translatesAutoresizingMaskIntoConstraints = false

        addSubview(rowStack)
        NSLayoutConstraint.activate([
            rowStack.leadingAnchor.constraint(equalTo: leadingAnchor),
            rowStack.trailingAnchor.constraint(equalTo: trailingAnchor),
            rowStack.topAnchor.constraint(equalTo: topAnchor),
            rowStack.bottomAnchor.constraint(equalTo: bottomAnchor),
            heightAnchor.constraint(equalToConstant: 52),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    func setSelected(_ selected: Bool) {
        guard isSelectedRow != selected else { return }
        isSelectedRow = selected
        updateSelectionStyle()
    }

    private func updateSelectionStyle() {
        if isSelectedRow {
            layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.28).cgColor
            layer?.borderWidth = 1.5
            layer?.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.85).cgColor
        } else {
            layer?.backgroundColor = NSColor.clear.cgColor
            layer?.borderWidth = 0
            layer?.borderColor = nil
        }
    }

    override func mouseDown(with event: NSEvent) {
        onClick()
    }
}

/// Non-activating floating AppKit HUD displaying MRU windows for Opt+Tab switching.
@MainActor
final class SwitcherHUD {
    private let panel: NSPanel
    private let effectView: NSVisualEffectView
    private let scrollView: NSScrollView
    private let stackView: NSStackView
    private let footerLabel: NSTextField

    private var rowViews: [SwitcherRowView] = []
    private(set) var targetDisplay: DisplayInfo?
    var onSelectIndex: ((Int) -> Void)?

    private static let hudWidth: CGFloat = 520
    private static let rowHeight: CGFloat = 52
    private static let rowSpacing: CGFloat = 4
    private static let outerPadding: CGFloat = 12
    private static let footerHeight: CGFloat = 24
    private static let maxVisibleRows: Int = 9

    init() {
        panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: Self.hudWidth, height: 120),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.animationBehavior = .none

        effectView = NSVisualEffectView()
        effectView.material = .hudWindow
        effectView.blendingMode = .behindWindow
        effectView.state = .active
        effectView.wantsLayer = true
        effectView.layer?.cornerRadius = 16
        effectView.layer?.masksToBounds = true
        effectView.layer?.borderWidth = 1
        effectView.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.5).cgColor

        stackView = NSStackView()
        stackView.orientation = .vertical
        stackView.alignment = .leading
        stackView.spacing = Self.rowSpacing
        stackView.translatesAutoresizingMaskIntoConstraints = false

        let documentView = FlippedView()
        documentView.translatesAutoresizingMaskIntoConstraints = false
        documentView.addSubview(stackView)

        scrollView = NSScrollView()
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.documentView = documentView
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        footerLabel = NSTextField(labelWithString: "← Left Half   ·   → Right Half   ·   F Fullscreen   ·   ⎋ Cancel")
        footerLabel.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        footerLabel.textColor = .secondaryLabelColor
        footerLabel.alignment = .center
        footerLabel.translatesAutoresizingMaskIntoConstraints = false

        effectView.addSubview(scrollView)
        effectView.addSubview(footerLabel)
        NSLayoutConstraint.activate([
            scrollView.leadingAnchor.constraint(equalTo: effectView.leadingAnchor, constant: Self.outerPadding),
            scrollView.trailingAnchor.constraint(equalTo: effectView.trailingAnchor, constant: -Self.outerPadding),
            scrollView.topAnchor.constraint(equalTo: effectView.topAnchor, constant: Self.outerPadding),
            scrollView.bottomAnchor.constraint(equalTo: footerLabel.topAnchor, constant: -8),

            footerLabel.leadingAnchor.constraint(equalTo: effectView.leadingAnchor, constant: Self.outerPadding),
            footerLabel.trailingAnchor.constraint(equalTo: effectView.trailingAnchor, constant: -Self.outerPadding),
            footerLabel.bottomAnchor.constraint(equalTo: effectView.bottomAnchor, constant: -10),
            footerLabel.heightAnchor.constraint(equalToConstant: 16),

            stackView.leadingAnchor.constraint(equalTo: documentView.leadingAnchor),
            stackView.trailingAnchor.constraint(equalTo: documentView.trailingAnchor),
            stackView.topAnchor.constraint(equalTo: documentView.topAnchor),
            stackView.bottomAnchor.constraint(equalTo: documentView.bottomAnchor),
            documentView.widthAnchor.constraint(equalTo: scrollView.contentView.widthAnchor),
        ])

        panel.contentView = effectView
    }

    func show(entries: [LiveWindowEntry], selectedIndex: Int) {
        rebuildRows(entries: entries, selectedIndex: selectedIndex)

        let visibleRows = min(entries.count, Self.maxVisibleRows)
        let contentHeight =
            CGFloat(visibleRows) * Self.rowHeight
            + CGFloat(max(0, visibleRows - 1)) * Self.rowSpacing
            + Self.outerPadding * 2
            + Self.footerHeight

        let targetScreen = screenUnderMouse() ?? NSScreen.main ?? NSScreen.screens.first
        let visibleFrame = targetScreen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        // Remember the AX DisplayInfo for the screen hosting the HUD so place-from-switcher targets it directly.
        if let targetScreen {
            let primaryHeight = DisplayProvider.primaryScreenHeight()
            let axCenter = CoordinateConverter.cocoaToAX(
                CGRect(x: targetScreen.frame.midX, y: targetScreen.frame.midY, width: 1, height: 1),
                primaryScreenHeight: primaryHeight
            ).origin
            targetDisplay = DisplayProvider.display(containing: axCenter)
        } else {
            targetDisplay = nil
        }

        let hudRect = NSRect(
            x: visibleFrame.midX - Self.hudWidth / 2,
            y: visibleFrame.midY - contentHeight / 2,
            width: Self.hudWidth,
            height: contentHeight
        )

        panel.setFrame(hudRect, display: true)
        panel.orderFrontRegardless()
        scrollRowIntoView(index: selectedIndex)
    }

    func updateSelection(selectedIndex: Int) {
        for (index, row) in rowViews.enumerated() {
            row.setSelected(index == selectedIndex)
        }
        scrollRowIntoView(index: selectedIndex)
    }

    func hide() {
        guard panel.isVisible else { return }
        panel.orderOut(nil)
    }

    // MARK: - Helpers

    private func rebuildRows(entries: [LiveWindowEntry], selectedIndex: Int) {
        for view in stackView.arrangedSubviews {
            stackView.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        rowViews.removeAll()

        let rowWidth = Self.hudWidth - Self.outerPadding * 2
        for (index, entry) in entries.enumerated() {
            let row = SwitcherRowView(
                entry: entry,
                isSelected: index == selectedIndex,
                onClick: { [weak self] in
                    self?.onSelectIndex?(index)
                }
            )
            row.translatesAutoresizingMaskIntoConstraints = false
            row.widthAnchor.constraint(equalToConstant: rowWidth).isActive = true
            stackView.addArrangedSubview(row)
            rowViews.append(row)
        }
    }

    private func scrollRowIntoView(index: Int) {
        guard rowViews.indices.contains(index) else { return }
        stackView.layoutSubtreeIfNeeded()
        rowViews[index].scrollToVisible(rowViews[index].bounds)
    }

    private func screenUnderMouse() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { $0.frame.contains(mouse) }
    }
}

/// Top-down flipped document view so `NSScrollView` anchors rows at the top of the HUD.
private final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}
