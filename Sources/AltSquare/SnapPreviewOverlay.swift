import AltSquareCore
import AppKit

/// Single zone tile rendered inside the FancyZones-style multi-zone preview canvas.
@MainActor
private final class ZonePreviewTileView: NSView {
    private let effectView = NSVisualEffectView()
    private let tintView = NSView()
    private let labelField = NSTextField(labelWithString: "")

    init(title: String) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 14
        layer?.masksToBounds = true

        effectView.material = .hudWindow
        effectView.blendingMode = .behindWindow
        effectView.state = .active
        effectView.autoresizingMask = [.width, .height]

        tintView.wantsLayer = true
        tintView.autoresizingMask = [.width, .height]

        labelField.stringValue = title
        labelField.alignment = .center
        labelField.translatesAutoresizingMaskIntoConstraints = false

        addSubview(effectView)
        addSubview(tintView)
        addSubview(labelField)

        NSLayoutConstraint.activate([
            labelField.centerXAnchor.constraint(equalTo: centerXAnchor),
            labelField.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])

        setHighlighted(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    func setHighlighted(_ highlighted: Bool) {
        if highlighted {
            effectView.alphaValue = 0.92
            tintView.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.20).cgColor
            layer?.borderWidth = 2.5
            layer?.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.92).cgColor
            labelField.font = NSFont.systemFont(ofSize: 18, weight: .semibold)
            labelField.textColor = .labelColor
        } else {
            effectView.alphaValue = 0.42
            tintView.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.05).cgColor
            layer?.borderWidth = 1.5
            layer?.borderColor = NSColor.white.withAlphaComponent(0.28).cgColor
            labelField.font = NSFont.systemFont(ofSize: 14, weight: .medium)
            labelField.textColor = .secondaryLabelColor
        }
    }
}

/// Non-activating, click-through translucent preview overlay supporting both:
/// - Single-zone preview (for Window Throw & Fullscreen)
/// - FancyZones-style multi-zone layout canvas (for Option + Titlebar Drag)
@MainActor
final class SnapPreviewOverlay {
    private enum Mode: Equatable {
        case hidden
        case single(axFrame: CGRect, title: String)
        case layout(displayAXFrame: CGRect, preset: ScreenLayoutPreset, highlightedZoneID: String)
    }

    private let panel: NSPanel
    private let rootView = NSView()

    // Single-zone preview tile (reused cleanly for Window Throw / Fullscreen)
    private let singleTile = ZonePreviewTileView(title: "")

    // Multi-zone tiles keyed by LayoutZone.id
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
    func show(axFrame: CGRect, title: String) {
        let nextMode = Mode.single(axFrame: axFrame, title: title)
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

        if singleTile.superview == nil {
            singleTile.autoresizingMask = [.width, .height]
            singleTile.setHighlighted(true)
            rootView.addSubview(singleTile)
        }
        // Rebuild label text cleanly via subview lookup? Update via a fresh tile or title helper.
        singleTile.removeFromSuperview()
        let freshTile = ZonePreviewTileView(title: title)
        freshTile.setHighlighted(true)
        freshTile.frame = CGRect(origin: .zero, size: cocoaFrame.size)
        freshTile.autoresizingMask = [.width, .height]
        rootView.subviews.forEach { $0.removeFromSuperview() }
        rootView.addSubview(freshTile)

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
                context.duration = 0.10
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().setFrame(cocoaFrame, display: true)
            }
        }

        currentMode = nextMode
    }

    /// Shows FancyZones-style outlines of all zones in `layout` on `displayVisibleAXFrame`,
    /// highlighting the hovered zone (or switching to single Fullscreen preview if targeting Fullscreen).
    func showLayoutZones(
        displayVisibleAXFrame: CGRect,
        layout: ScreenLayoutPreset,
        highlightedTarget: SnapTarget
    ) {
        switch highlightedTarget {
        case .fullscreen:
            show(axFrame: displayVisibleAXFrame, title: "Fullscreen")
            return

        case let .zone(activeZone):
            let nextMode = Mode.layout(
                displayAXFrame: displayVisibleAXFrame,
                preset: layout,
                highlightedZoneID: activeZone.id
            )
            if currentMode == nextMode && panel.isVisible {
                return
            }

            // Fast path: same display & preset already visible — just flip highlight states with zero rebuild.
            if case let .layout(existingFrame, existingPreset, _) = currentMode,
               existingFrame == displayVisibleAXFrame,
               existingPreset == layout,
               panel.isVisible {
                for entry in zoneTiles {
                    entry.view.setHighlighted(entry.zone.id == activeZone.id)
                }
                currentMode = nextMode
                return
            }

            // Build all zone tiles inside a single transparent panel spanning `displayVisibleAXFrame`.
            let primaryHeight = DisplayProvider.primaryScreenHeight()
            let panelCocoaFrame = CoordinateConverter.axToCocoa(displayVisibleAXFrame, primaryScreenHeight: primaryHeight)

            clearZoneTiles()
            rootView.subviews.forEach { $0.removeFromSuperview() }
            rootView.frame = CGRect(origin: .zero, size: panelCocoaFrame.size)

            for zone in layout.zones {
                let zoneAX = zone.frame(in: displayVisibleAXFrame).insetBy(dx: 8, dy: 8)
                let zoneCocoa = CoordinateConverter.axToCocoa(zoneAX, primaryScreenHeight: primaryHeight)
                let localRect = CGRect(
                    x: zoneCocoa.origin.x - panelCocoaFrame.origin.x,
                    y: zoneCocoa.origin.y - panelCocoaFrame.origin.y,
                    width: zoneCocoa.size.width,
                    height: zoneCocoa.size.height
                )

                let title = "\(zone.index + 1) · \(zone.displayName)"
                let tile = ZonePreviewTileView(title: title)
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
