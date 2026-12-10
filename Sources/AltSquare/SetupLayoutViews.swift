import AltSquareCore
import AppKit

/// Small views used by the Settings "Screen Layouts" tab: the setups list and the screen tiles
/// of the selected setup.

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

/// Draws one screen cut into its layout's zones, optionally numbered.
@MainActor
final class LayoutWireframeView: NSView {
    private var preset: ScreenLayoutPreset
    private var isActive = false
    private var startingZoneNumber: Int?

    init(preset: ScreenLayoutPreset) {
        self.preset = preset
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    /// Pass `startingZoneNumber: nil` to draw the zones without numbers.
    func configure(preset: ScreenLayoutPreset, isActive: Bool, startingZoneNumber: Int?) {
        self.preset = preset
        self.isActive = isActive
        self.startingZoneNumber = startingZoneNumber
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        let outerRect = bounds.insetBy(dx: 0.5, dy: 0.5)
        let corner = min(8, bounds.height * 0.12)
        NSColor.labelColor.withAlphaComponent(0.06).setFill()
        NSBezierPath(roundedRect: outerRect, xRadius: corner, yRadius: corner).fill()

        let inner = outerRect.insetBy(dx: 2.5, dy: 2.5)
        let fillColor = isActive
            ? NSColor.controlAccentColor.withAlphaComponent(0.28)
            : NSColor.labelColor.withAlphaComponent(0.10)
        let strokeColor = isActive
            ? NSColor.controlAccentColor.withAlphaComponent(0.85)
            : NSColor.secondaryLabelColor.withAlphaComponent(0.45)
        let numberColor = isActive ? NSColor.controlAccentColor : NSColor.secondaryLabelColor

        let fontSize = max(9, min(15, bounds.height * 0.16))
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: fontSize, weight: .semibold),
            .foregroundColor: numberColor,
        ]

        for zone in preset.zones {
            let rect = NSRect(
                x: inner.minX + zone.x * inner.width,
                y: inner.minY + (1.0 - zone.y - zone.height) * inner.height,
                width: zone.width * inner.width,
                height: zone.height * inner.height
            ).insetBy(dx: 1.25, dy: 1.25)

            let path = NSBezierPath(roundedRect: rect, xRadius: corner * 0.5, yRadius: corner * 0.5)
            fillColor.setFill()
            path.fill()
            strokeColor.setStroke()
            path.lineWidth = 1
            path.stroke()

            if let startingZoneNumber {
                let text = NSString(string: "\(startingZoneNumber + zone.index)")
                let size = text.size(withAttributes: attributes)
                text.draw(
                    at: NSPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2),
                    withAttributes: attributes
                )
            }
        }
    }
}

/// One row in the setups list.
@MainActor
final class SetupListRowView: ClickableView {
    init(title: String, isConnected: Bool, isSelected: Bool) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.backgroundColor = isSelected
            ? NSColor.labelColor.withAlphaComponent(0.10).cgColor
            : NSColor.clear.cgColor

        let titleLabel = NSTextField(wrappingLabelWithString: title)
        titleLabel.font = NSFont.systemFont(ofSize: 12.5, weight: isSelected ? .medium : .regular)
        titleLabel.maximumNumberOfLines = 3

        let stack = NSStackView(views: [titleLabel])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 1
        stack.translatesAutoresizingMaskIntoConstraints = false

        if isConnected {
            let connectedLabel = NSTextField(labelWithString: "Connected now")
            connectedLabel.font = NSFont.systemFont(ofSize: 10.5)
            connectedLabel.textColor = .controlAccentColor
            stack.addArrangedSubview(connectedLabel)
        }

        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }
}

/// One screen of the selected setup: a numbered wireframe drawn to scale, with the screen's name underneath.
@MainActor
final class ScreenTileView: ClickableView {
    init(screen: SetupScreen, startingZoneNumber: Int, isSelected: Bool, wireframeSize: CGSize) {
        super.init(frame: .zero)

        let wireframe = LayoutWireframeView(preset: screen.layout)
        wireframe.configure(preset: screen.layout, isActive: isSelected, startingZoneNumber: startingZoneNumber)
        wireframe.translatesAutoresizingMaskIntoConstraints = false

        let nameLabel = NSTextField(labelWithString: screen.name.isEmpty ? "Display" : screen.name)
        nameLabel.font = NSFont.systemFont(ofSize: 11.5, weight: isSelected ? .medium : .regular)
        nameLabel.textColor = isSelected ? .labelColor : .secondaryLabelColor
        nameLabel.alignment = .center
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.translatesAutoresizingMaskIntoConstraints = false

        addSubview(wireframe)
        addSubview(nameLabel)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: max(wireframeSize.width, 70)),
            wireframe.topAnchor.constraint(equalTo: topAnchor),
            wireframe.centerXAnchor.constraint(equalTo: centerXAnchor),
            wireframe.widthAnchor.constraint(equalToConstant: wireframeSize.width),
            wireframe.heightAnchor.constraint(equalToConstant: wireframeSize.height),
            nameLabel.topAnchor.constraint(equalTo: wireframe.bottomAnchor, constant: 6),
            nameLabel.leadingAnchor.constraint(equalTo: leadingAnchor),
            nameLabel.trailingAnchor.constraint(equalTo: trailingAnchor),
            nameLabel.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }
}
