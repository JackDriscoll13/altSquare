import AltSquareCore
import AppKit

/// Clean geometric glass zone tile rendered inside the Option-drag and Window Throw preview overlay.
/// Avoids half-alpha `NSVisualEffectView` (which renders muddy on macOS) in favor of crisp tinted glass
/// borders and a centered circular zone badge (`1`, `2`, `3`, `4` or icon/label for Fullscreen).
@MainActor
private final class ZonePreviewTileView: NSView {
    private let badgeCircle = NSView()
    private let badgeLabel = NSTextField(labelWithString: "")
    private let subtitleLabel = NSTextField(labelWithString: "")

    init(badgeText: String, subtitle: String? = nil) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 16
        layer?.masksToBounds = true

        badgeCircle.wantsLayer = true
        badgeCircle.layer?.cornerRadius = 22
        badgeCircle.translatesAutoresizingMaskIntoConstraints = false

        badgeLabel.stringValue = badgeText
        badgeLabel.alignment = .center
        badgeLabel.translatesAutoresizingMaskIntoConstraints = false

        badgeCircle.addSubview(badgeLabel)

        subtitleLabel.stringValue = subtitle ?? ""
        subtitleLabel.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        subtitleLabel.alignment = .center
        subtitleLabel.isHidden = (subtitle == nil || subtitle?.isEmpty == true)
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false

        let centerStack = NSStackView(views: [badgeCircle, subtitleLabel])
        centerStack.orientation = .vertical
        centerStack.alignment = .centerX
        centerStack.spacing = 8
        centerStack.translatesAutoresizingMaskIntoConstraints = false

        addSubview(centerStack)

        NSLayoutConstraint.activate([
            badgeCircle.widthAnchor.constraint(greaterThanOrEqualToConstant: 44),
            badgeCircle.heightAnchor.constraint(equalToConstant: 44),
            badgeLabel.leadingAnchor.constraint(equalTo: badgeCircle.leadingAnchor, constant: 12),
            badgeLabel.trailingAnchor.constraint(equalTo: badgeCircle.trailingAnchor, constant: -12),
            badgeLabel.centerYAnchor.constraint(equalTo: badgeCircle.centerYAnchor),

            centerStack.centerXAnchor.constraint(equalTo: centerXAnchor),
            centerStack.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])

        setHighlighted(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    func setHighlighted(_ highlighted: Bool) {
        if highlighted {
            layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.18).cgColor
            layer?.borderWidth = 2.5
            layer?.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.95).cgColor

            badgeCircle.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.95).cgColor
            badgeCircle.layer?.borderWidth = 0
            badgeLabel.font = NSFont.systemFont(ofSize: 18, weight: .bold)
            badgeLabel.textColor = .white
            subtitleLabel.textColor = NSColor.white.withAlphaComponent(0.92)
        } else {
            layer?.backgroundColor = NSColor.black.withAlphaComponent(0.18).cgColor
            layer?.borderWidth = 1.25
            layer?.borderColor = NSColor.white.withAlphaComponent(0.24).cgColor

            badgeCircle.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.42).cgColor
            badgeCircle.layer?.borderWidth = 1
            badgeCircle.layer?.borderColor = NSColor.white.withAlphaComponent(0.22).cgColor
            badgeLabel.font = NSFont.systemFont(ofSize: 16, weight: .semibold)
            badgeLabel.textColor = NSColor.white.withAlphaComponent(0.85)
            subtitleLabel.textColor = NSColor.white.withAlphaComponent(0.55)
        }
    }
}

/// Non-activating, click-through translucent preview overlay supporting both:
/// - Single-zone preview (for Window Throw & Fullscreen)
/// - Multi-zone numbered layout canvas (for Option + Titlebar Drag)
@MainActor
final class SnapPreviewOverlay {
    private enum Mode: Equatable {
        case hidden
        case single(axFrame: CGRect, badge: String, subtitle: String?)
        case layout(displayAXFrame: CGRect, zoneNumbers: [Int], highlightedZoneID: String)
    }

    private let panel: NSPanel
    private let rootView = NSView()

    private var zoneTiles: [(zone: LayoutZone, view: ZonePreviewTileView)] = []
    private var currentMode: Mode = .hidden

    init() {
        panel = NSPanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.animationBehavior = .none

        rootView.wantsLayer = true
        rootView.layer?.backgroundColor = NSColor.clear.cgColor
        panel.contentView = rootView
    }

    /// Shows a single highlighted translucent preview frame (used for Window Throw and Fullscreen).
    func show(axFrame: CGRect, title: String, badge: String? = nil) {
        let resolvedBadge = badge ?? title
        let resolvedSubtitle = (badge != nil) ? title : nil
        let nextMode = Mode.single(axFrame: axFrame, badge: resolvedBadge, subtitle: resolvedSubtitle)
        if currentMode == nextMode && panel.isVisible {
            return
        }

        clearZoneTiles()

        let insetAX = axFrame.insetBy(dx: 8, dy: 8)
        let primaryHeight = DisplayProvider.primaryScreenHeight()
        let cocoaFrame = CoordinateConverter.axToCocoa(insetAX, primaryScreenHeight: primaryHeight)

        let wasSingleVisible: Bool
        if case .single = currentMode, panel.isVisible {
            wasSingleVisible = true
        } else {
            wasSingleVisible = false
        }

        let tile = ZonePreviewTileView(badgeText: resolvedBadge, subtitle: resolvedSubtitle)
        tile.setHighlighted(true)
        tile.frame = CGRect(origin: .zero, size: cocoaFrame.size)
        tile.autoresizingMask = [.width, .height]
        rootView.subviews.forEach { $0.removeFromSuperview() }
        rootView.addSubview(tile)

        if !wasSingleVisible {
            panel.setFrame(cocoaFrame, display: true)
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.08
                panel.animator().alphaValue = 1
            }
        } else {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.09
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().setFrame(cocoaFrame, display: true)
            }
        }

        currentMode = nextMode
    }

    /// Shows clean globally numbered outlines (e.g. `1` on laptop, `2` & `3` on 27" monitor)
    /// for a display's zones, lighting up the hovered zone (or Fullscreen if targeting Fullscreen).
    func showLayoutZones(
        displayVisibleAXFrame: CGRect,
        workspaceZonesOnDisplay: [WorkspaceZone],
        highlightedTarget: SnapTarget
    ) {
        switch highlightedTarget {
        case .fullscreen:
            show(axFrame: displayVisibleAXFrame, title: "Fullscreen", badge: "F")
            return

        case let .zone(activeZone):
            let numbers = workspaceZonesOnDisplay.map(\.globalNumber)
            let nextMode = Mode.layout(
                displayAXFrame: displayVisibleAXFrame,
                zoneNumbers: numbers,
                highlightedZoneID: activeZone.id
            )
            if currentMode == nextMode && panel.isVisible {
                return
            }

            if case let .layout(existingFrame, existingNumbers, _) = currentMode,
               existingFrame == displayVisibleAXFrame,
               existingNumbers == numbers,
               panel.isVisible {
                for entry in zoneTiles {
                    entry.view.setHighlighted(entry.zone.id == activeZone.id)
                }
                currentMode = nextMode
                return
            }

            let primaryHeight = DisplayProvider.primaryScreenHeight()
            let panelCocoaFrame = CoordinateConverter.axToCocoa(displayVisibleAXFrame, primaryScreenHeight: primaryHeight)

            clearZoneTiles()
            rootView.subviews.forEach { $0.removeFromSuperview() }
            rootView.frame = CGRect(origin: .zero, size: panelCocoaFrame.size)

            for wsZone in workspaceZonesOnDisplay {
                let zone = wsZone.zone
                let zoneAX = zone.frame(in: displayVisibleAXFrame).insetBy(dx: 7, dy: 7)
                let zoneCocoa = CoordinateConverter.axToCocoa(zoneAX, primaryScreenHeight: primaryHeight)
                let localRect = CGRect(
                    x: zoneCocoa.origin.x - panelCocoaFrame.origin.x,
                    y: zoneCocoa.origin.y - panelCocoaFrame.origin.y,
                    width: zoneCocoa.size.width,
                    height: zoneCocoa.size.height
                )

                let tile = ZonePreviewTileView(badgeText: "\(wsZone.globalNumber)")
                tile.frame = localRect
                tile.setHighlighted(zone.id == activeZone.id)
                rootView.addSubview(tile)
                zoneTiles.append((zone: zone, view: tile))
            }

            panel.setFrame(panelCocoaFrame, display: true)
            if !panel.isVisible {
                panel.alphaValue = 0
                panel.orderFrontRegardless()
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.08
                    panel.animator().alphaValue = 1
                }
            } else {
                panel.alphaValue = 1
                panel.orderFrontRegardless()
            }

            currentMode = nextMode
        }
    }

    func hide() {
        currentMode = .hidden
        clearZoneTiles()
        guard panel.isVisible else { return }
        panel.orderOut(nil)
    }

    private func clearZoneTiles() {
        for entry in zoneTiles {
            entry.view.removeFromSuperview()
        }
        zoneTiles.removeAll()
    }
}
