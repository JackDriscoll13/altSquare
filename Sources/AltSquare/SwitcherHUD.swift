import AltSquareCore
import AppKit

/// Single clickable row inside the vertical switcher list (icon + title + app name + optional status badge).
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
            iconView.widthAnchor.constraint(equalToConstant: 28),
            iconView.heightAnchor.constraint(equalToConstant: 28),
        ])

        let titleField = NSTextField(labelWithString: entry.item.displayTitle)
        titleField.font = NSFont.systemFont(ofSize: 13.5, weight: .medium)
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
        subtitleField.font = NSFont.systemFont(ofSize: 11)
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
        rowStack.spacing = 10
        rowStack.edgeInsets = NSEdgeInsets(top: 7, left: 10, bottom: 7, right: 10)
        rowStack.translatesAutoresizingMaskIntoConstraints = false

        addSubview(rowStack)
        NSLayoutConstraint.activate([
            rowStack.leadingAnchor.constraint(equalTo: leadingAnchor),
            rowStack.trailingAnchor.constraint(equalTo: trailingAnchor),
            rowStack.topAnchor.constraint(equalTo: topAnchor),
            rowStack.bottomAnchor.constraint(equalTo: bottomAnchor),
            heightAnchor.constraint(equalToConstant: 48),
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

/// Non-activating floating AppKit HUD with a vertical MRU window list on the left
/// and a live `ScreenCaptureKit` preview pane on the right.
@MainActor
final class SwitcherHUD {
    private let panel: NSPanel
    private let effectView: NSVisualEffectView
    private let scrollView: NSScrollView
    private let stackView: NSStackView
    private let footerLabel: NSTextField

    // Right-side preview pane views
    private let previewContainer: NSView
    private let previewImageView: AspectFitImageView
    private let placeholderStack: NSStackView
    private let placeholderIconView: NSImageView
    private let placeholderLabel: NSTextField
    private let previewTitleLabel: NSTextField
    private let previewMetaLabel: NSTextField

    private var rowViews: [SwitcherRowView] = []
    private(set) var targetDisplay: DisplayInfo?
    var onSelectIndex: ((Int) -> Void)?

    private static let listWidth: CGFloat = 310
    private static let previewWidth: CGFloat = 340
    private static let dividerWidth: CGFloat = 1
    private static let outerPadding: CGFloat = 14
    private static let paneGap: CGFloat = 14
    private static let rowHeight: CGFloat = 48
    private static let rowSpacing: CGFloat = 4
    private static let footerHeight: CGFloat = 26
    private static let minHUDHeight: CGFloat = 290
    private static let maxVisibleRows: Int = 8

    private static var totalWidth: CGFloat {
        outerPadding * 2 + listWidth + paneGap * 2 + dividerWidth + previewWidth
    }

    init() {
        panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: Self.totalWidth, height: Self.minHUDHeight),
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

        // Left pane: vertical window list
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

        // Vertical divider
        let divider = NSView()
        divider.wantsLayer = true
        divider.layer?.backgroundColor = NSColor.separatorColor.withAlphaComponent(0.35).cgColor
        divider.translatesAutoresizingMaskIntoConstraints = false

        // Right pane: preview card + metadata
        previewContainer = NSView()
        previewContainer.wantsLayer = true
        previewContainer.layer?.cornerRadius = 12
        previewContainer.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.22).cgColor
        previewContainer.layer?.borderWidth = 1
        previewContainer.layer?.borderColor = NSColor.white.withAlphaComponent(0.08).cgColor
        previewContainer.layer?.masksToBounds = true
        previewContainer.translatesAutoresizingMaskIntoConstraints = false

        previewImageView = AspectFitImageView()
        previewImageView.translatesAutoresizingMaskIntoConstraints = false

        placeholderIconView = NSImageView()
        placeholderIconView.imageScaling = .scaleProportionallyUpOrDown
        placeholderIconView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            placeholderIconView.widthAnchor.constraint(equalToConstant: 56),
            placeholderIconView.heightAnchor.constraint(equalToConstant: 56),
        ])

        placeholderLabel = NSTextField(wrappingLabelWithString: "")
        placeholderLabel.font = NSFont.systemFont(ofSize: 12)
        placeholderLabel.textColor = .secondaryLabelColor
        placeholderLabel.alignment = .center
        placeholderLabel.maximumNumberOfLines = 2

        placeholderStack = NSStackView(views: [placeholderIconView, placeholderLabel])
        placeholderStack.orientation = .vertical
        placeholderStack.alignment = .centerX
        placeholderStack.spacing = 10
        placeholderStack.translatesAutoresizingMaskIntoConstraints = false

        previewContainer.addSubview(previewImageView)
        previewContainer.addSubview(placeholderStack)

        previewTitleLabel = NSTextField(wrappingLabelWithString: "")
        previewTitleLabel.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        previewTitleLabel.textColor = .labelColor
        previewTitleLabel.lineBreakMode = .byTruncatingTail
        previewTitleLabel.maximumNumberOfLines = 2
        previewTitleLabel.translatesAutoresizingMaskIntoConstraints = false
        previewTitleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        previewMetaLabel = NSTextField(labelWithString: "")
        previewMetaLabel.font = NSFont.systemFont(ofSize: 11.5)
        previewMetaLabel.textColor = .secondaryLabelColor
        previewMetaLabel.lineBreakMode = .byTruncatingTail
        previewMetaLabel.translatesAutoresizingMaskIntoConstraints = false
        previewMetaLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let rightPane = NSView()
        rightPane.translatesAutoresizingMaskIntoConstraints = false
        rightPane.addSubview(previewContainer)
        rightPane.addSubview(previewTitleLabel)
        rightPane.addSubview(previewMetaLabel)

        // Bottom footer bar
        footerLabel = NSTextField(labelWithString: "← Left Half   ·   → Right Half   ·   F Fullscreen   ·   ⎋ Cancel")
        footerLabel.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        footerLabel.textColor = .secondaryLabelColor
        footerLabel.alignment = .center
        footerLabel.translatesAutoresizingMaskIntoConstraints = false

        effectView.addSubview(scrollView)
        effectView.addSubview(divider)
        effectView.addSubview(rightPane)
        effectView.addSubview(footerLabel)

        NSLayoutConstraint.activate([
            // Left list scrollView
            scrollView.leadingAnchor.constraint(equalTo: effectView.leadingAnchor, constant: Self.outerPadding),
            scrollView.topAnchor.constraint(equalTo: effectView.topAnchor, constant: Self.outerPadding),
            scrollView.bottomAnchor.constraint(equalTo: footerLabel.topAnchor, constant: -10),
            scrollView.widthAnchor.constraint(equalToConstant: Self.listWidth),

            // Divider
            divider.leadingAnchor.constraint(equalTo: scrollView.trailingAnchor, constant: Self.paneGap),
            divider.topAnchor.constraint(equalTo: effectView.topAnchor, constant: Self.outerPadding),
            divider.bottomAnchor.constraint(equalTo: footerLabel.topAnchor, constant: -10),
            divider.widthAnchor.constraint(equalToConstant: Self.dividerWidth),

            // Right preview pane
            rightPane.leadingAnchor.constraint(equalTo: divider.trailingAnchor, constant: Self.paneGap),
            rightPane.trailingAnchor.constraint(equalTo: effectView.trailingAnchor, constant: -Self.outerPadding),
            rightPane.topAnchor.constraint(equalTo: effectView.topAnchor, constant: Self.outerPadding),
            rightPane.bottomAnchor.constraint(equalTo: footerLabel.topAnchor, constant: -10),

            previewContainer.leadingAnchor.constraint(equalTo: rightPane.leadingAnchor),
            previewContainer.trailingAnchor.constraint(equalTo: rightPane.trailingAnchor),
            previewContainer.topAnchor.constraint(equalTo: rightPane.topAnchor),
            previewContainer.bottomAnchor.constraint(equalTo: previewTitleLabel.topAnchor, constant: -10),

            previewImageView.leadingAnchor.constraint(equalTo: previewContainer.leadingAnchor, constant: 8),
            previewImageView.trailingAnchor.constraint(equalTo: previewContainer.trailingAnchor, constant: -8),
            previewImageView.topAnchor.constraint(equalTo: previewContainer.topAnchor, constant: 8),
            previewImageView.bottomAnchor.constraint(equalTo: previewContainer.bottomAnchor, constant: -8),

            placeholderStack.centerXAnchor.constraint(equalTo: previewContainer.centerXAnchor),
            placeholderStack.centerYAnchor.constraint(equalTo: previewContainer.centerYAnchor),
            placeholderStack.leadingAnchor.constraint(greaterThanOrEqualTo: previewContainer.leadingAnchor, constant: 20),
            placeholderStack.trailingAnchor.constraint(lessThanOrEqualTo: previewContainer.trailingAnchor, constant: -20),

            previewTitleLabel.leadingAnchor.constraint(equalTo: rightPane.leadingAnchor, constant: 2),
            previewTitleLabel.trailingAnchor.constraint(equalTo: rightPane.trailingAnchor, constant: -2),
            previewTitleLabel.bottomAnchor.constraint(equalTo: previewMetaLabel.topAnchor, constant: -3),

            previewMetaLabel.leadingAnchor.constraint(equalTo: rightPane.leadingAnchor, constant: 2),
            previewMetaLabel.trailingAnchor.constraint(equalTo: rightPane.trailingAnchor, constant: -2),
            previewMetaLabel.bottomAnchor.constraint(equalTo: rightPane.bottomAnchor),

            // Footer
            footerLabel.leadingAnchor.constraint(equalTo: effectView.leadingAnchor, constant: Self.outerPadding),
            footerLabel.trailingAnchor.constraint(equalTo: effectView.trailingAnchor, constant: -Self.outerPadding),
            footerLabel.bottomAnchor.constraint(equalTo: effectView.bottomAnchor, constant: -10),
            footerLabel.heightAnchor.constraint(equalToConstant: 16),

            // Scroll document constraints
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
        let listContentHeight =
            CGFloat(visibleRows) * Self.rowHeight
            + CGFloat(max(0, visibleRows - 1)) * Self.rowSpacing
            + Self.outerPadding * 2
            + Self.footerHeight

        let targetScreen = screenUnderMouse() ?? NSScreen.main ?? NSScreen.screens.first
        let visibleFrame = targetScreen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        let hudHeight = min(max(Self.minHUDHeight, listContentHeight), visibleFrame.height - 80)
        let hudWidth = min(Self.totalWidth, visibleFrame.width - 48)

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
            x: visibleFrame.midX - hudWidth / 2,
            y: visibleFrame.midY - hudHeight / 2,
            width: hudWidth,
            height: hudHeight
        )

        panel.minSize = hudRect.size
        panel.maxSize = hudRect.size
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

    /// Updates the right-side preview pane for the currently highlighted window.
    func updatePreview(
        for entry: LiveWindowEntry,
        image: NSImage?,
        screenRecordingGranted: Bool
    ) {
        previewTitleLabel.stringValue = entry.item.displayTitle

        var metaParts = [entry.item.appName]
        if let frame = entry.frame {
            metaParts.append("\(Int(frame.width))×\(Int(frame.height))")
        }
        if entry.item.isMinimized {
            metaParts.append("Minimized")
        } else if entry.item.isHidden {
            metaParts.append("Hidden")
        }
        previewMetaLabel.stringValue = metaParts.joined(separator: " · ")

        if let image {
            previewImageView.setImage(image)
            previewImageView.isHidden = false
            placeholderStack.isHidden = true
        } else {
            previewImageView.setImage(nil)
            previewImageView.isHidden = true
            placeholderStack.isHidden = false
            placeholderIconView.image = entry.icon ?? NSImage(systemSymbolName: "macwindow", accessibilityDescription: nil)
            if !screenRecordingGranted {
                placeholderLabel.stringValue = "Grant Screen Recording access in the menu bar for live previews"
            } else if entry.item.isMinimized {
                placeholderLabel.stringValue = "Window is minimized"
            } else if entry.item.isHidden {
                placeholderLabel.stringValue = "App is hidden"
            } else {
                placeholderLabel.stringValue = "Loading preview…"
            }
        }
    }

    func hide() {
        guard panel.isVisible else { return }
        panel.orderOut(nil)
    }

    /// Returns `true` if `axPoint` (top-left AX coordinates) lies inside the visible HUD panel.
    func contains(axPoint: CGPoint) -> Bool {
        guard panel.isVisible else { return false }
        let primaryHeight = DisplayProvider.primaryScreenHeight()
        let hudAXFrame = CoordinateConverter.cocoaToAX(panel.frame, primaryScreenHeight: primaryHeight)
        return hudAXFrame.contains(axPoint)
    }

    // MARK: - Helpers

    private func rebuildRows(entries: [LiveWindowEntry], selectedIndex: Int) {
        for view in stackView.arrangedSubviews {
            stackView.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        rowViews.removeAll()

        for (index, entry) in entries.enumerated() {
            let row = SwitcherRowView(
                entry: entry,
                isSelected: index == selectedIndex,
                onClick: { [weak self] in
                    self?.onSelectIndex?(index)
                }
            )
            row.translatesAutoresizingMaskIntoConstraints = false
            row.widthAnchor.constraint(equalToConstant: Self.listWidth).isActive = true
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

/// GPU-scaled aspect-fit image view with `noIntrinsicMetric` so screenshots never push Auto Layout to resize the HUD.
private final class AspectFitImageView: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.contentsGravity = .resizeAspect
        layer?.masksToBounds = true
        layer?.cornerRadius = 6
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: NSView.noIntrinsicMetric)
    }

    func setImage(_ image: NSImage?) {
        guard let image else {
            layer?.contents = nil
            return
        }
        var rect = CGRect(origin: .zero, size: image.size)
        layer?.contents = image.cgImage(forProposedRect: &rect, context: nil, hints: nil)
    }
}
