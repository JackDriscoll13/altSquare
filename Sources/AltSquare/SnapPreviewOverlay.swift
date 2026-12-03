import AltSquareCore
import AppKit

/// Non-activating, click-through translucent preview overlay showing where a snapped/thrown window will land.
@MainActor
final class SnapPreviewOverlay {
    private let panel: NSPanel
    private let visualEffectView: NSVisualEffectView
    private let tintOverlayView: NSView
    private let labelField: NSTextField

    private var currentAXFrame: CGRect?
    private var currentAction: SnapAction?

    init() {
        panel = NSPanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.animationBehavior = .none

        visualEffectView = NSVisualEffectView()
        visualEffectView.material = .hudWindow
        visualEffectView.blendingMode = .behindWindow
        visualEffectView.state = .active
        visualEffectView.wantsLayer = true
        visualEffectView.layer?.cornerRadius = 14
        visualEffectView.layer?.masksToBounds = true
        visualEffectView.layer?.borderWidth = 2
        visualEffectView.layer?.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.85).cgColor

        tintOverlayView = NSView()
        tintOverlayView.wantsLayer = true
        tintOverlayView.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.14).cgColor
        tintOverlayView.translatesAutoresizingMaskIntoConstraints = false

        labelField = NSTextField(labelWithString: "")
        labelField.font = NSFont.systemFont(ofSize: 18, weight: .semibold)
        labelField.textColor = .labelColor
        labelField.alignment = .center
        labelField.translatesAutoresizingMaskIntoConstraints = false

        visualEffectView.addSubview(tintOverlayView)
        visualEffectView.addSubview(labelField)

        NSLayoutConstraint.activate([
            tintOverlayView.leadingAnchor.constraint(equalTo: visualEffectView.leadingAnchor),
            tintOverlayView.trailingAnchor.constraint(equalTo: visualEffectView.trailingAnchor),
            tintOverlayView.topAnchor.constraint(equalTo: visualEffectView.topAnchor),
            tintOverlayView.bottomAnchor.constraint(equalTo: visualEffectView.bottomAnchor),
            labelField.centerXAnchor.constraint(equalTo: visualEffectView.centerXAnchor),
            labelField.centerYAnchor.constraint(equalTo: visualEffectView.centerYAnchor),
        ])

        panel.contentView = visualEffectView
    }

    /// Shows or smoothly moves the translucent preview to `axFrame` (in AX top-left coordinates).
    func show(axFrame: CGRect, action: SnapAction) {
        if currentAXFrame == axFrame && currentAction == action && panel.isVisible {
            return
        }

        let insetAX = axFrame.insetBy(dx: 8, dy: 8)
        let primaryHeight = DisplayProvider.primaryScreenHeight()
        let cocoaFrame = CoordinateConverter.axToCocoa(insetAX, primaryScreenHeight: primaryHeight)

        labelField.stringValue = action.displayName

        if !panel.isVisible {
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

        currentAXFrame = axFrame
        currentAction = action
    }

    func hide() {
        currentAXFrame = nil
        currentAction = nil
        guard panel.isVisible else { return }
        panel.orderOut(nil)
    }
}
