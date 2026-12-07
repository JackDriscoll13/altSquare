import AltSquareCore
import AppKit

/// Protocol shared by vertical list rows and horizontal thumbnail cards for uniform selection updates.
@MainActor
private protocol SwitcherItemView: NSView {
    func setSelected(_ selected: Bool)
}

/// Clickable row used in Vertical + Preview and Compact List layouts.
@MainActor
private final class SwitcherRowView: NSView, SwitcherItemView {
    private let onClick: () -> Void
    private let onHover: () -> Void
    private let onClose: () -> Void
    private let onToggleMinimize: () -> Void

    private var isSelectedRow: Bool
    private var trackingAreaRef: NSTrackingArea?
    private let actionsStack: NSStackView

    init(
        entry: LiveWindowEntry,
        isSelected: Bool,
        workspaceZones: [WorkspaceZone],
        onClick: @escaping () -> Void,
        onHover: @escaping () -> Void,
        onClose: @escaping () -> Void,
        onToggleMinimize: @escaping () -> Void,
        onSnapGlobalZone: @escaping (Int) -> Void
    ) {
        self.onClick = onClick
        self.onHover = onHover
        self.onClose = onClose
        self.onToggleMinimize = onToggleMinimize
        self.isSelectedRow = isSelected
        self.actionsStack = NSStackView()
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

        if let slot = entry.item.slotLocation?.slot, slot.isSnappedSlot {
            let badge = makeSlotBadge(slot: slot)
            rowStack.addArrangedSubview(badge)
        }

        actionsStack.orientation = .horizontal
        actionsStack.alignment = .centerY
        actionsStack.spacing = 4
        addZonePills(to: actionsStack, workspaceZones: workspaceZones, onSnapGlobalZone: onSnapGlobalZone)
        let minimizeBtn = HoverActionButton(
            symbolName: entry.item.isMinimized ? "plus" : "minus",
            tooltip: entry.item.isMinimized ? "Restore Window" : "Minimize Window",
            hoverTint: NSColor.systemOrange.withAlphaComponent(0.85),
            onPress: onToggleMinimize
        )
        let closeBtn = HoverActionButton(
            symbolName: "xmark",
            tooltip: "Close Window",
            hoverTint: NSColor.systemRed.withAlphaComponent(0.9),
            onPress: onClose
        )
        actionsStack.addArrangedSubview(minimizeBtn)
        actionsStack.addArrangedSubview(closeBtn)
        actionsStack.isHidden = true
        rowStack.addArrangedSubview(actionsStack)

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

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        actionsStack.isHidden = false
        onHover()
    }

    override func mouseMoved(with event: NSEvent) {
        if actionsStack.isHidden {
            actionsStack.isHidden = false
        }
        onHover()
    }

    override func mouseExited(with event: NSEvent) {
        actionsStack.isHidden = true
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

/// Clickable thumbnail card used in the Horizontal Thumbnails (AltTab-style) layout.
@MainActor
private final class SwitcherThumbnailCardView: NSView, SwitcherItemView {
    private let onClick: () -> Void
    private let onHover: () -> Void
    private let onClose: () -> Void
    private let onToggleMinimize: () -> Void

    private var isSelectedCard: Bool
    private var trackingAreaRef: NSTrackingArea?
    private let thumbnailView = AspectFitImageView()
    private let fallbackIconView = NSImageView()
    private let actionsOverlay = NSStackView()
    private let zonePillsBar = NSView()

    init(
        entry: LiveWindowEntry,
        isSelected: Bool,
        workspaceZones: [WorkspaceZone],
        width: CGFloat,
        height: CGFloat,
        onClick: @escaping () -> Void,
        onHover: @escaping () -> Void,
        onClose: @escaping () -> Void,
        onToggleMinimize: @escaping () -> Void,
        onSnapGlobalZone: @escaping (Int) -> Void
    ) {
        self.onClick = onClick
        self.onHover = onHover
        self.onClose = onClose
        self.onToggleMinimize = onToggleMinimize
        self.isSelectedCard = isSelected
        super.init(frame: .zero)

        wantsLayer = true
        layer?.cornerRadius = 12
        updateSelectionStyle()

        let appIcon = entry.icon ?? NSImage(systemSymbolName: "macwindow", accessibilityDescription: nil)

        let headerIcon = NSImageView()
        headerIcon.image = appIcon
        headerIcon.imageScaling = .scaleProportionallyUpOrDown
        headerIcon.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            headerIcon.widthAnchor.constraint(equalToConstant: 18),
            headerIcon.heightAnchor.constraint(equalToConstant: 18),
        ])

        var titleText = entry.item.displayTitle
        if entry.item.isMinimized {
            titleText += " (Min)"
        } else if entry.item.isHidden {
            titleText += " (Hidden)"
        }
        let titleLabel = NSTextField(labelWithString: titleText)
        titleLabel.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        titleLabel.textColor = .labelColor
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.maximumNumberOfLines = 1
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let headerStack = NSStackView(views: [headerIcon, titleLabel])
        headerStack.orientation = .horizontal
        headerStack.alignment = .centerY
        headerStack.spacing = 6
        headerStack.translatesAutoresizingMaskIntoConstraints = false

        if let slot = entry.item.slotLocation?.slot, slot.isSnappedSlot {
            let badge = makeSlotBadge(slot: slot)
            headerStack.addArrangedSubview(badge)
        }

        let thumbContainer = NSView()
        thumbContainer.wantsLayer = true
        thumbContainer.layer?.cornerRadius = 8
        thumbContainer.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.24).cgColor
        thumbContainer.layer?.borderWidth = 1
        thumbContainer.layer?.borderColor = NSColor.white.withAlphaComponent(0.08).cgColor
        thumbContainer.layer?.masksToBounds = true
        thumbContainer.translatesAutoresizingMaskIntoConstraints = false

        thumbnailView.translatesAutoresizingMaskIntoConstraints = false
        thumbnailView.isHidden = true

        fallbackIconView.image = appIcon
        fallbackIconView.imageScaling = .scaleProportionallyUpOrDown
        fallbackIconView.translatesAutoresizingMaskIntoConstraints = false

        let minimizeBtn = HoverActionButton(
            symbolName: entry.item.isMinimized ? "plus" : "minus",
            tooltip: entry.item.isMinimized ? "Restore Window" : "Minimize Window",
            hoverTint: NSColor.systemOrange.withAlphaComponent(0.85),
            onPress: onToggleMinimize
        )
        let closeBtn = HoverActionButton(
            symbolName: "xmark",
            tooltip: "Close Window",
            hoverTint: NSColor.systemRed.withAlphaComponent(0.9),
            onPress: onClose
        )
        actionsOverlay.orientation = .horizontal
        actionsOverlay.alignment = .centerY
        actionsOverlay.spacing = 4
        actionsOverlay.addArrangedSubview(minimizeBtn)
        actionsOverlay.addArrangedSubview(closeBtn)
        actionsOverlay.isHidden = true
        actionsOverlay.translatesAutoresizingMaskIntoConstraints = false

        // Bottom-center hover bar with tiny clickable numbered zone pills (1, 2, 3, 4)
        zonePillsBar.wantsLayer = true
        zonePillsBar.layer?.cornerRadius = 11
        zonePillsBar.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.62).cgColor
        zonePillsBar.layer?.borderWidth = 0.75
        zonePillsBar.layer?.borderColor = NSColor.white.withAlphaComponent(0.18).cgColor
        zonePillsBar.isHidden = true
        zonePillsBar.translatesAutoresizingMaskIntoConstraints = false

        let zonePillsStack = NSStackView()
        zonePillsStack.orientation = .horizontal
        zonePillsStack.alignment = .centerY
        zonePillsStack.spacing = 4
        zonePillsStack.translatesAutoresizingMaskIntoConstraints = false
        addZonePills(to: zonePillsStack, workspaceZones: workspaceZones, onSnapGlobalZone: onSnapGlobalZone)
        zonePillsBar.addSubview(zonePillsStack)

        thumbContainer.addSubview(thumbnailView)
        thumbContainer.addSubview(fallbackIconView)
        thumbContainer.addSubview(actionsOverlay)
        thumbContainer.addSubview(zonePillsBar)

        addSubview(headerStack)
        addSubview(thumbContainer)

        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: width),
            heightAnchor.constraint(equalToConstant: height),

            headerStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 9),
            headerStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -9),
            headerStack.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            headerStack.heightAnchor.constraint(equalToConstant: 20),

            thumbContainer.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            thumbContainer.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            thumbContainer.topAnchor.constraint(equalTo: headerStack.bottomAnchor, constant: 6),
            thumbContainer.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),

            thumbnailView.leadingAnchor.constraint(equalTo: thumbContainer.leadingAnchor, constant: 4),
            thumbnailView.trailingAnchor.constraint(equalTo: thumbContainer.trailingAnchor, constant: -4),
            thumbnailView.topAnchor.constraint(equalTo: thumbContainer.topAnchor, constant: 4),
            thumbnailView.bottomAnchor.constraint(equalTo: thumbContainer.bottomAnchor, constant: -4),

            fallbackIconView.centerXAnchor.constraint(equalTo: thumbContainer.centerXAnchor),
            fallbackIconView.centerYAnchor.constraint(equalTo: thumbContainer.centerYAnchor),
            fallbackIconView.widthAnchor.constraint(equalToConstant: 44),
            fallbackIconView.heightAnchor.constraint(equalToConstant: 44),

            actionsOverlay.topAnchor.constraint(equalTo: thumbContainer.topAnchor, constant: 6),
            actionsOverlay.trailingAnchor.constraint(equalTo: thumbContainer.trailingAnchor, constant: -6),

            zonePillsBar.centerXAnchor.constraint(equalTo: thumbContainer.centerXAnchor),
            zonePillsBar.bottomAnchor.constraint(equalTo: thumbContainer.bottomAnchor, constant: -7),

            zonePillsStack.leadingAnchor.constraint(equalTo: zonePillsBar.leadingAnchor, constant: 5),
            zonePillsStack.trailingAnchor.constraint(equalTo: zonePillsBar.trailingAnchor, constant: -5),
            zonePillsStack.topAnchor.constraint(equalTo: zonePillsBar.topAnchor, constant: 3),
            zonePillsStack.bottomAnchor.constraint(equalTo: zonePillsBar.bottomAnchor, constant: -3),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        actionsOverlay.isHidden = false
        zonePillsBar.isHidden = false
        onHover()
    }

    override func mouseMoved(with event: NSEvent) {
        if actionsOverlay.isHidden {
            actionsOverlay.isHidden = false
            zonePillsBar.isHidden = false
        }
        onHover()
    }

    override func mouseExited(with event: NSEvent) {
        actionsOverlay.isHidden = true
        zonePillsBar.isHidden = true
    }

    func setThumbnail(_ cgImage: CGImage?) {
        thumbnailView.setCGImage(cgImage)
        let hasImage = cgImage != nil
        thumbnailView.isHidden = !hasImage
        fallbackIconView.isHidden = hasImage
    }

    func setSelected(_ selected: Bool) {
        guard isSelectedCard != selected else { return }
        isSelectedCard = selected
        updateSelectionStyle()
    }

    private func updateSelectionStyle() {
        if isSelectedCard {
            layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.28).cgColor
            layer?.borderWidth = 2
            layer?.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.9).cgColor
        } else {
            layer?.backgroundColor = NSColor.white.withAlphaComponent(0.05).cgColor
            layer?.borderWidth = 1
            layer?.borderColor = NSColor.white.withAlphaComponent(0.08).cgColor
        }
    }

    override func mouseDown(with event: NSEvent) {
        onClick()
    }
}

/// Non-activating floating AppKit HUD supporting 3 layouts:
/// - `verticalWithPreview`: vertical list on the left + single live preview pane on the right
/// - `horizontalThumbnails`: classic AltTab-style wrapping thumbnail card grid
/// - `compactList`: clean vertical list with no preview pane
@MainActor
final class SwitcherHUD {
    private let panel: NSPanel
    private let effectView: NSVisualEffectView
    private let headerLabel: NSTextField
    private let bodyContainer = NSView()
    private let footerLabel: NSTextField
    private var bodyTopToEffectConstraint: NSLayoutConstraint!
    private var bodyTopToHeaderConstraint: NSLayoutConstraint!

    // Shared vertical list scrollView (reused in Vertical + Preview and Compact List)
    private let listScrollView = NSScrollView()
    private let listDocumentView = FlippedView()
    private let listStackView = NSStackView()

    // Right-side preview pane (used in Vertical + Preview)
    private let dividerView = NSView()
    private let rightPane = NSView()
    private let previewContainer = NSView()
    private let previewImageView = AspectFitImageView()
    private let placeholderStack = NSStackView()
    private let placeholderIconView = NSImageView()
    private let placeholderLabel = NSTextField(wrappingLabelWithString: "")
    private let previewTitleLabel = NSTextField(wrappingLabelWithString: "")
    private let previewMetaLabel = NSTextField(labelWithString: "")

    // Horizontal thumbnail grid scrollView (used in Horizontal Thumbnails)
    private let gridScrollView = NSScrollView()
    private let gridDocumentView = FlippedView()
    private let gridRowsStack = NSStackView()

    private var activeLayoutConstraints: [NSLayoutConstraint] = []
    private var itemViews: [SwitcherItemView] = []
    private var cardsByEntryID: [String: SwitcherThumbnailCardView] = [:]
    private var currentLayout: SwitcherLayout = .horizontalThumbnails
    private var hoverGate = HoverActivationGate()

    private(set) var targetDisplay: DisplayInfo?
    var onSelectIndex: ((Int) -> Void)?
    var onHoverIndex: ((Int) -> Void)?
    var onCloseIndex: ((Int) -> Void)?
    var onToggleMinimizeIndex: ((Int) -> Void)?
    var onSnapZoneIndex: ((Int, Int) -> Void)?

    // Layout constants
    private static let verticalListWidth: CGFloat = 310
    private static let compactListWidth: CGFloat = 440
    private static let previewPaneWidth: CGFloat = 340
    private static let dividerWidth: CGFloat = 1
    private static let outerPadding: CGFloat = 14
    private static let paneGap: CGFloat = 14
    private static let rowHeight: CGFloat = 48
    private static let rowSpacing: CGFloat = 4
    private static let footerHeight: CGFloat = 26
    private static let minVerticalPreviewHeight: CGFloat = 290
    private static let maxVisibleListRows: Int = 8

    // Horizontal thumbnail grid constants
    private static let cardWidth: CGFloat = 208
    private static let cardHeight: CGFloat = 166
    private static let cardSpacing: CGFloat = 10

    init() {
        panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 690, height: 320),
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

        bodyContainer.translatesAutoresizingMaskIntoConstraints = false

        headerLabel = NSTextField(labelWithString: "")
        headerLabel.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        headerLabel.textColor = .controlAccentColor
        headerLabel.alignment = .left
        headerLabel.isHidden = true
        headerLabel.translatesAutoresizingMaskIntoConstraints = false

        footerLabel = NSTextField(labelWithString: "← Left   ·   → Right   ·   F Full   ·   S Slot Stack   ·   ⎋ Cancel")
        footerLabel.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        footerLabel.textColor = .secondaryLabelColor
        footerLabel.alignment = .center
        footerLabel.translatesAutoresizingMaskIntoConstraints = false

        effectView.addSubview(headerLabel)
        effectView.addSubview(bodyContainer)
        effectView.addSubview(footerLabel)

        bodyTopToEffectConstraint = bodyContainer.topAnchor.constraint(
            equalTo: effectView.topAnchor,
            constant: Self.outerPadding
        )
        bodyTopToHeaderConstraint = bodyContainer.topAnchor.constraint(
            equalTo: headerLabel.bottomAnchor,
            constant: 8
        )

        NSLayoutConstraint.activate([
            headerLabel.leadingAnchor.constraint(equalTo: effectView.leadingAnchor, constant: Self.outerPadding + 2),
            headerLabel.trailingAnchor.constraint(equalTo: effectView.trailingAnchor, constant: -Self.outerPadding),
            headerLabel.topAnchor.constraint(equalTo: effectView.topAnchor, constant: Self.outerPadding - 2),
            headerLabel.heightAnchor.constraint(equalToConstant: 18),

            bodyContainer.leadingAnchor.constraint(equalTo: effectView.leadingAnchor, constant: Self.outerPadding),
            bodyContainer.trailingAnchor.constraint(equalTo: effectView.trailingAnchor, constant: -Self.outerPadding),
            bodyTopToEffectConstraint,
            bodyContainer.bottomAnchor.constraint(equalTo: footerLabel.topAnchor, constant: -10),

            footerLabel.leadingAnchor.constraint(equalTo: effectView.leadingAnchor, constant: Self.outerPadding),
            footerLabel.trailingAnchor.constraint(equalTo: effectView.trailingAnchor, constant: -Self.outerPadding),
            footerLabel.bottomAnchor.constraint(equalTo: effectView.bottomAnchor, constant: -10),
            footerLabel.heightAnchor.constraint(equalToConstant: 16),
        ])

        configureListSubviews()
        configurePreviewSubviews()
        configureGridSubviews()

        panel.contentView = effectView
    }

    func show(
        entries: [LiveWindowEntry],
        selectedIndex: Int,
        layout: SwitcherLayout,
        workspaceZones: [WorkspaceZone],
        headerText: String? = nil,
        resetHoverGate: Bool = true
    ) {
        currentLayout = layout
        if resetHoverGate {
            hoverGate.reset(anchor: NSEvent.mouseLocation)
        }

        let cappedCount = min(workspaceZones.count, 9)
        let rangeText = cappedCount <= 1 ? "1" : "1–\(cappedCount)"
        footerLabel.stringValue = "\(rangeText) Place in Zone   ·   F Fullscreen   ·   S Slot Stack   ·   ⎋ Cancel"

        let hasHeader = (headerText != nil && !(headerText?.isEmpty ?? true))
        headerLabel.stringValue = headerText ?? ""
        headerLabel.isHidden = !hasHeader
        bodyTopToEffectConstraint.isActive = !hasHeader
        bodyTopToHeaderConstraint.isActive = hasHeader
        let extraHeaderHeight: CGFloat = hasHeader ? 24 : 0

        let targetScreen = screenUnderMouse() ?? NSScreen.main ?? NSScreen.screens.first
        let visibleFrame = targetScreen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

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

        let hudSize: NSSize
        switch layout {
        case .verticalWithPreview:
            installVerticalWithPreviewHierarchy()
            rebuildListRows(entries: entries, selectedIndex: selectedIndex, workspaceZones: workspaceZones, rowWidth: Self.verticalListWidth)
            let visibleRows = min(entries.count, Self.maxVisibleListRows)
            let listHeight =
                CGFloat(visibleRows) * Self.rowHeight
                + CGFloat(max(0, visibleRows - 1)) * Self.rowSpacing
                + Self.outerPadding * 2
                + Self.footerHeight
                + extraHeaderHeight
            let totalWidth = Self.outerPadding * 2 + Self.verticalListWidth + Self.paneGap * 2 + Self.dividerWidth + Self.previewPaneWidth
            hudSize = NSSize(
                width: min(totalWidth, visibleFrame.width - 48),
                height: min(max(Self.minVerticalPreviewHeight, listHeight), visibleFrame.height - 80)
            )

        case .compactList:
            installCompactListHierarchy()
            let listWidth = min(Self.compactListWidth, visibleFrame.width - 48 - Self.outerPadding * 2)
            rebuildListRows(entries: entries, selectedIndex: selectedIndex, workspaceZones: workspaceZones, rowWidth: listWidth)
            let visibleRows = min(entries.count, Self.maxVisibleListRows)
            let listHeight =
                CGFloat(visibleRows) * Self.rowHeight
                + CGFloat(max(0, visibleRows - 1)) * Self.rowSpacing
                + Self.outerPadding * 2
                + Self.footerHeight
                + extraHeaderHeight
            hudSize = NSSize(
                width: listWidth + Self.outerPadding * 2,
                height: min(max(120, listHeight), visibleFrame.height - 80)
            )

        case .horizontalThumbnails:
            installHorizontalGridHierarchy()
            let maxHUDWidth = min(visibleFrame.width - 64, 1340)
            let metrics = SwitcherGridMetrics.compute(
                itemCount: entries.count,
                maxAvailableWidth: maxHUDWidth,
                cardWidth: Self.cardWidth,
                spacing: Self.cardSpacing,
                outerPadding: Self.outerPadding
            )
            rebuildGridCards(entries: entries, selectedIndex: selectedIndex, workspaceZones: workspaceZones, columns: metrics.columns)

            let gridWidth =
                CGFloat(metrics.columns) * Self.cardWidth
                + CGFloat(max(0, metrics.columns - 1)) * Self.cardSpacing
                + Self.outerPadding * 2
            let gridHeight =
                CGFloat(metrics.visibleRows) * Self.cardHeight
                + CGFloat(max(0, metrics.visibleRows - 1)) * Self.cardSpacing
                + Self.outerPadding * 2
                + Self.footerHeight
                + extraHeaderHeight
            hudSize = NSSize(
                width: min(gridWidth, visibleFrame.width - 48),
                height: min(gridHeight, visibleFrame.height - 80)
            )
        }

        let hudRect = NSRect(
            x: visibleFrame.midX - hudSize.width / 2,
            y: visibleFrame.midY - hudSize.height / 2,
            width: hudSize.width,
            height: hudSize.height
        )

        panel.minSize = hudRect.size
        panel.maxSize = hudRect.size
        panel.setFrame(hudRect, display: true)
        panel.orderFrontRegardless()
        scrollItemIntoView(index: selectedIndex)
    }

    func updateSelection(selectedIndex: Int, fromKeyboard: Bool = true) {
        if fromKeyboard {
            // Re-anchor hover gate so a stationary cursor doesn't immediately override keyboard navigation.
            hoverGate.reset(anchor: NSEvent.mouseLocation)
        }
        for (index, itemView) in itemViews.enumerated() {
            itemView.setSelected(index == selectedIndex)
        }
        if fromKeyboard {
            scrollItemIntoView(index: selectedIndex)
        }
    }

    private func handleItemHover(index: Int) {
        guard hoverGate.checkActivation(at: NSEvent.mouseLocation) else { return }
        onHoverIndex?(index)
    }

    /// Updates the right-side preview pane (used in `verticalWithPreview` mode).
    func updateSidePreview(
        for entry: LiveWindowEntry,
        cgImage: CGImage?,
        screenRecordingGranted: Bool
    ) {
        guard currentLayout == .verticalWithPreview else { return }

        previewTitleLabel.stringValue = entry.item.displayTitle

        var metaParts = [entry.item.appName]
        if let slot = entry.item.slotLocation?.slot, slot.isSnappedSlot {
            metaParts.append(slot.displayName)
        }
        if let frame = entry.frame {
            metaParts.append("\(Int(frame.width))×\(Int(frame.height))")
        }
        if entry.item.isMinimized {
            metaParts.append("Minimized")
        } else if entry.item.isHidden {
            metaParts.append("Hidden")
        }
        previewMetaLabel.stringValue = metaParts.joined(separator: " · ")

        if let cgImage {
            previewImageView.setCGImage(cgImage)
            previewImageView.isHidden = false
            placeholderStack.isHidden = true
        } else {
            previewImageView.setCGImage(nil)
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

    /// Updates a single card's live thumbnail (used in `horizontalThumbnails` mode).
    func updateGridThumbnail(forEntryID entryID: String, cgImage: CGImage?) {
        guard currentLayout == .horizontalThumbnails else { return }
        cardsByEntryID[entryID]?.setThumbnail(cgImage)
    }

    func hide() {
        guard panel.isVisible else { return }
        panel.orderOut(nil)
    }

    /// Returns the HUD's current frame in AX top-left coordinates when visible, or `nil` when hidden.
    var currentAXFrame: CGRect? {
        guard panel.isVisible else { return nil }
        let primaryHeight = DisplayProvider.primaryScreenHeight()
        return CoordinateConverter.cocoaToAX(panel.frame, primaryScreenHeight: primaryHeight)
    }

    /// Returns `true` if `axPoint` (top-left AX coordinates) lies inside the visible HUD panel.
    func contains(axPoint: CGPoint) -> Bool {
        guard let hudAXFrame = currentAXFrame else { return false }
        return hudAXFrame.contains(axPoint)
    }

    // MARK: - Subview Configuration

    private func configureListSubviews() {
        listStackView.orientation = .vertical
        listStackView.alignment = .leading
        listStackView.spacing = Self.rowSpacing
        listStackView.translatesAutoresizingMaskIntoConstraints = false

        listDocumentView.translatesAutoresizingMaskIntoConstraints = false
        listDocumentView.addSubview(listStackView)

        listScrollView.drawsBackground = false
        listScrollView.borderType = .noBorder
        listScrollView.hasVerticalScroller = true
        listScrollView.autohidesScrollers = true
        listScrollView.documentView = listDocumentView
        listScrollView.translatesAutoresizingMaskIntoConstraints = false

        NSLayoutConstraint.activate([
            listStackView.leadingAnchor.constraint(equalTo: listDocumentView.leadingAnchor),
            listStackView.trailingAnchor.constraint(equalTo: listDocumentView.trailingAnchor),
            listStackView.topAnchor.constraint(equalTo: listDocumentView.topAnchor),
            listStackView.bottomAnchor.constraint(equalTo: listDocumentView.bottomAnchor),
            listDocumentView.widthAnchor.constraint(equalTo: listScrollView.contentView.widthAnchor),
        ])
    }

    private func configurePreviewSubviews() {
        dividerView.wantsLayer = true
        dividerView.layer?.backgroundColor = NSColor.separatorColor.withAlphaComponent(0.35).cgColor
        dividerView.translatesAutoresizingMaskIntoConstraints = false

        previewContainer.wantsLayer = true
        previewContainer.layer?.cornerRadius = 12
        previewContainer.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.22).cgColor
        previewContainer.layer?.borderWidth = 1
        previewContainer.layer?.borderColor = NSColor.white.withAlphaComponent(0.08).cgColor
        previewContainer.layer?.masksToBounds = true
        previewContainer.translatesAutoresizingMaskIntoConstraints = false

        previewImageView.translatesAutoresizingMaskIntoConstraints = false

        placeholderIconView.imageScaling = .scaleProportionallyUpOrDown
        placeholderIconView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            placeholderIconView.widthAnchor.constraint(equalToConstant: 56),
            placeholderIconView.heightAnchor.constraint(equalToConstant: 56),
        ])

        placeholderLabel.font = NSFont.systemFont(ofSize: 12)
        placeholderLabel.textColor = .secondaryLabelColor
        placeholderLabel.alignment = .center
        placeholderLabel.maximumNumberOfLines = 2

        placeholderStack.orientation = .vertical
        placeholderStack.alignment = .centerX
        placeholderStack.spacing = 10
        placeholderStack.translatesAutoresizingMaskIntoConstraints = false
        placeholderStack.addArrangedSubview(placeholderIconView)
        placeholderStack.addArrangedSubview(placeholderLabel)

        previewContainer.addSubview(previewImageView)
        previewContainer.addSubview(placeholderStack)

        previewTitleLabel.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        previewTitleLabel.textColor = .labelColor
        previewTitleLabel.lineBreakMode = .byTruncatingTail
        previewTitleLabel.maximumNumberOfLines = 2
        previewTitleLabel.translatesAutoresizingMaskIntoConstraints = false
        previewTitleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        previewMetaLabel.font = NSFont.systemFont(ofSize: 11.5)
        previewMetaLabel.textColor = .secondaryLabelColor
        previewMetaLabel.lineBreakMode = .byTruncatingTail
        previewMetaLabel.translatesAutoresizingMaskIntoConstraints = false
        previewMetaLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        rightPane.translatesAutoresizingMaskIntoConstraints = false
        rightPane.addSubview(previewContainer)
        rightPane.addSubview(previewTitleLabel)
        rightPane.addSubview(previewMetaLabel)

        NSLayoutConstraint.activate([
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
        ])
    }

    private func configureGridSubviews() {
        gridRowsStack.orientation = .vertical
        gridRowsStack.alignment = .leading
        gridRowsStack.spacing = Self.cardSpacing
        gridRowsStack.translatesAutoresizingMaskIntoConstraints = false

        gridDocumentView.translatesAutoresizingMaskIntoConstraints = false
        gridDocumentView.addSubview(gridRowsStack)

        gridScrollView.drawsBackground = false
        gridScrollView.borderType = .noBorder
        gridScrollView.hasVerticalScroller = true
        gridScrollView.autohidesScrollers = true
        gridScrollView.documentView = gridDocumentView
        gridScrollView.translatesAutoresizingMaskIntoConstraints = false

        NSLayoutConstraint.activate([
            gridRowsStack.leadingAnchor.constraint(equalTo: gridDocumentView.leadingAnchor),
            gridRowsStack.trailingAnchor.constraint(equalTo: gridDocumentView.trailingAnchor),
            gridRowsStack.topAnchor.constraint(equalTo: gridDocumentView.topAnchor),
            gridRowsStack.bottomAnchor.constraint(equalTo: gridDocumentView.bottomAnchor),
            gridDocumentView.widthAnchor.constraint(equalTo: gridScrollView.contentView.widthAnchor),
        ])
    }

    // MARK: - Layout Hierarchy Switching

    private func clearBodyHierarchy() {
        NSLayoutConstraint.deactivate(activeLayoutConstraints)
        activeLayoutConstraints.removeAll()
        for subview in bodyContainer.subviews {
            subview.removeFromSuperview()
        }
    }

    private func installVerticalWithPreviewHierarchy() {
        clearBodyHierarchy()
        bodyContainer.addSubview(listScrollView)
        bodyContainer.addSubview(dividerView)
        bodyContainer.addSubview(rightPane)

        activeLayoutConstraints = [
            listScrollView.leadingAnchor.constraint(equalTo: bodyContainer.leadingAnchor),
            listScrollView.topAnchor.constraint(equalTo: bodyContainer.topAnchor),
            listScrollView.bottomAnchor.constraint(equalTo: bodyContainer.bottomAnchor),
            listScrollView.widthAnchor.constraint(equalToConstant: Self.verticalListWidth),

            dividerView.leadingAnchor.constraint(equalTo: listScrollView.trailingAnchor, constant: Self.paneGap),
            dividerView.topAnchor.constraint(equalTo: bodyContainer.topAnchor),
            dividerView.bottomAnchor.constraint(equalTo: bodyContainer.bottomAnchor),
            dividerView.widthAnchor.constraint(equalToConstant: Self.dividerWidth),

            rightPane.leadingAnchor.constraint(equalTo: dividerView.trailingAnchor, constant: Self.paneGap),
            rightPane.trailingAnchor.constraint(equalTo: bodyContainer.trailingAnchor),
            rightPane.topAnchor.constraint(equalTo: bodyContainer.topAnchor),
            rightPane.bottomAnchor.constraint(equalTo: bodyContainer.bottomAnchor),
        ]
        NSLayoutConstraint.activate(activeLayoutConstraints)
    }

    private func installCompactListHierarchy() {
        clearBodyHierarchy()
        bodyContainer.addSubview(listScrollView)

        activeLayoutConstraints = [
            listScrollView.leadingAnchor.constraint(equalTo: bodyContainer.leadingAnchor),
            listScrollView.trailingAnchor.constraint(equalTo: bodyContainer.trailingAnchor),
            listScrollView.topAnchor.constraint(equalTo: bodyContainer.topAnchor),
            listScrollView.bottomAnchor.constraint(equalTo: bodyContainer.bottomAnchor),
        ]
        NSLayoutConstraint.activate(activeLayoutConstraints)
    }

    private func installHorizontalGridHierarchy() {
        clearBodyHierarchy()
        bodyContainer.addSubview(gridScrollView)

        activeLayoutConstraints = [
            gridScrollView.leadingAnchor.constraint(equalTo: bodyContainer.leadingAnchor),
            gridScrollView.trailingAnchor.constraint(equalTo: bodyContainer.trailingAnchor),
            gridScrollView.topAnchor.constraint(equalTo: bodyContainer.topAnchor),
            gridScrollView.bottomAnchor.constraint(equalTo: bodyContainer.bottomAnchor),
        ]
        NSLayoutConstraint.activate(activeLayoutConstraints)
    }

    // MARK: - Populating Items

    private func rebuildListRows(entries: [LiveWindowEntry], selectedIndex: Int, workspaceZones: [WorkspaceZone], rowWidth: CGFloat) {
        for view in listStackView.arrangedSubviews {
            listStackView.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        itemViews.removeAll()
        cardsByEntryID.removeAll()

        for (index, entry) in entries.enumerated() {
            let row = SwitcherRowView(
                entry: entry,
                isSelected: index == selectedIndex,
                workspaceZones: workspaceZones,
                onClick: { [weak self] in
                    self?.onSelectIndex?(index)
                },
                onHover: { [weak self] in
                    self?.handleItemHover(index: index)
                },
                onClose: { [weak self] in
                    self?.onCloseIndex?(index)
                },
                onToggleMinimize: { [weak self] in
                    self?.onToggleMinimizeIndex?(index)
                },
                onSnapGlobalZone: { [weak self] globalNumber in
                    self?.onSnapZoneIndex?(index, globalNumber)
                }
            )
            row.translatesAutoresizingMaskIntoConstraints = false
            row.widthAnchor.constraint(equalToConstant: rowWidth).isActive = true
            listStackView.addArrangedSubview(row)
            itemViews.append(row)
        }
    }

    private func rebuildGridCards(entries: [LiveWindowEntry], selectedIndex: Int, workspaceZones: [WorkspaceZone], columns: Int) {
        for view in gridRowsStack.arrangedSubviews {
            gridRowsStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        itemViews.removeAll()
        cardsByEntryID.removeAll()

        var index = 0
        while index < entries.count {
            let rowStack = NSStackView()
            rowStack.orientation = .horizontal
            rowStack.alignment = .top
            rowStack.spacing = Self.cardSpacing
            rowStack.translatesAutoresizingMaskIntoConstraints = false

            let rowEnd = min(index + columns, entries.count)
            for cardIndex in index..<rowEnd {
                let entry = entries[cardIndex]
                let card = SwitcherThumbnailCardView(
                    entry: entry,
                    isSelected: cardIndex == selectedIndex,
                    workspaceZones: workspaceZones,
                    width: Self.cardWidth,
                    height: Self.cardHeight,
                    onClick: { [weak self] in
                        self?.onSelectIndex?(cardIndex)
                    },
                    onHover: { [weak self] in
                        self?.handleItemHover(index: cardIndex)
                    },
                    onClose: { [weak self] in
                        self?.onCloseIndex?(cardIndex)
                    },
                    onToggleMinimize: { [weak self] in
                        self?.onToggleMinimizeIndex?(cardIndex)
                    },
                    onSnapGlobalZone: { [weak self] globalNumber in
                        self?.onSnapZoneIndex?(cardIndex, globalNumber)
                    }
                )
                card.translatesAutoresizingMaskIntoConstraints = false
                rowStack.addArrangedSubview(card)
                itemViews.append(card)
                cardsByEntryID[entry.item.id] = card
            }

            gridRowsStack.addArrangedSubview(rowStack)
            index = rowEnd
        }
    }

    private func scrollItemIntoView(index: Int) {
        guard itemViews.indices.contains(index) else { return }
        switch currentLayout {
        case .verticalWithPreview, .compactList:
            listStackView.layoutSubtreeIfNeeded()
        case .horizontalThumbnails:
            gridRowsStack.layoutSubtreeIfNeeded()
        }
        itemViews[index].scrollToVisible(itemViews[index].bounds)
    }

    private func screenUnderMouse() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { $0.frame.contains(mouse) }
    }
}

/// Populates numbered zone pills (`1`, `2`, `3`, …) with subtle vertical separators between monitors.
@MainActor
private func addZonePills(
    to stack: NSStackView,
    workspaceZones: [WorkspaceZone],
    onSnapGlobalZone: @escaping (Int) -> Void
) {
    let visibleZones = Array(workspaceZones.prefix(9))
    var lastDisplayID: String?
    for wsZone in visibleZones {
        if let prev = lastDisplayID, prev != wsZone.display.id {
            let sep = NSView()
            sep.wantsLayer = true
            sep.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.28).cgColor
            sep.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                sep.widthAnchor.constraint(equalToConstant: 1),
                sep.heightAnchor.constraint(equalToConstant: 12),
            ])
            stack.addArrangedSubview(sep)
        }
        lastDisplayID = wsZone.display.id
        let number = wsZone.globalNumber
        let pill = HoverZonePillButton(
            number: number,
            tooltip: wsZone.tooltip,
            onPress: { onSnapGlobalZone(number) }
        )
        stack.addArrangedSubview(pill)
    }
}

/// Tiny clickable numbered pill (`1`, `2`, `3`, …) shown on hover to place a window straight into a layout zone.
@MainActor
private final class HoverZonePillButton: NSView {
    private let onPress: () -> Void
    private var trackingAreaRef: NSTrackingArea?

    init(number: Int, tooltip: String, onPress: @escaping () -> Void) {
        self.onPress = onPress
        super.init(frame: .zero)

        toolTip = tooltip
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.backgroundColor = NSColor.white.withAlphaComponent(0.14).cgColor
        translatesAutoresizingMaskIntoConstraints = false

        let label = NSTextField(labelWithString: "\(number)")
        label.font = NSFont.systemFont(ofSize: 10.5, weight: .bold)
        label.textColor = .white
        label.alignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false

        addSubview(label)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 20),
            heightAnchor.constraint(equalToConstant: 18),
            label.centerXAnchor.constraint(equalTo: centerXAnchor),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.95).cgColor
    }

    override func mouseExited(with event: NSEvent) {
        layer?.backgroundColor = NSColor.white.withAlphaComponent(0.14).cgColor
    }

    override func mouseDown(with event: NSEvent) {
        onPress()
    }
}

/// Subtle circular icon button shown on card/row hover for Close (`×`) and Minimize (`−`).
@MainActor
private final class HoverActionButton: NSView {
    private let hoverTint: NSColor
    private let onPress: () -> Void
    private var trackingAreaRef: NSTrackingArea?
    private var isHovered = false

    init(symbolName: String, tooltip: String, hoverTint: NSColor, onPress: @escaping () -> Void) {
        self.hoverTint = hoverTint
        self.onPress = onPress
        super.init(frame: .zero)

        toolTip = tooltip
        wantsLayer = true
        layer?.cornerRadius = 9
        layer?.backgroundColor = NSColor.black.withAlphaComponent(0.55).cgColor
        layer?.borderWidth = 0.75
        layer?.borderColor = NSColor.white.withAlphaComponent(0.18).cgColor
        translatesAutoresizingMaskIntoConstraints = false

        let icon = NSImageView()
        let config = NSImage.SymbolConfiguration(pointSize: 9.5, weight: .bold)
        icon.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: tooltip)?
            .withSymbolConfiguration(config)
        icon.contentTintColor = .white
        icon.translatesAutoresizingMaskIntoConstraints = false

        addSubview(icon)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 18),
            heightAnchor.constraint(equalToConstant: 18),
            icon.centerXAnchor.constraint(equalTo: centerXAnchor),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        layer?.backgroundColor = hoverTint.cgColor
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        layer?.backgroundColor = NSColor.black.withAlphaComponent(0.55).cgColor
    }

    override func mouseDown(with event: NSEvent) {
        // Consume the click so the parent card/row doesn't switch to the window.
        onPress()
    }
}

/// Compact icon-only badge showing a window's snapped slot (Left Half, Right Half, Fullscreen).
@MainActor
private func makeSlotBadge(slot: WindowSlot) -> NSView {
    let iconView = NSImageView()
    let config = NSImage.SymbolConfiguration(pointSize: 11, weight: .medium)
    if let symbolName = slot.symbolName,
       let image = NSImage(systemSymbolName: symbolName, accessibilityDescription: slot.displayName)?
        .withSymbolConfiguration(config) {
        iconView.image = image
    }
    iconView.contentTintColor = .secondaryLabelColor
    iconView.toolTip = slot.displayName
    iconView.translatesAutoresizingMaskIntoConstraints = false
    iconView.setContentHuggingPriority(.required, for: .horizontal)
    iconView.setContentCompressionResistancePriority(.required, for: .horizontal)

    NSLayoutConstraint.activate([
        iconView.widthAnchor.constraint(equalToConstant: 15),
        iconView.heightAnchor.constraint(equalToConstant: 13),
    ])
    return iconView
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

    func setCGImage(_ cgImage: CGImage?) {
        layer?.contents = cgImage
    }
}
