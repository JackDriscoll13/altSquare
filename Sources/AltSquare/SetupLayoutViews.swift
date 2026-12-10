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
    private let preset: ScreenLayoutPreset
    private let startingZoneNumber: Int

    init(preset: ScreenLayoutPreset, startingZoneNumber: Int) {
        self.preset = preset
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
        for zone in preset.zones {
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
        for zone in preset.zones {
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

/// One screen of a setup: its outline drawn to scale, its name, and a menu to choose its layout.
@MainActor
final class ScreenTileView: NSView {
    private let onSelectLayout: (ScreenLayoutPreset) -> Void

    init(
        screen: SetupScreen,
        startingZoneNumber: Int,
        wireframeSize: CGSize,
        onSelectLayout: @escaping (ScreenLayoutPreset) -> Void
    ) {
        self.onSelectLayout = onSelectLayout
        super.init(frame: .zero)

        let wireframe = LayoutWireframeView(preset: screen.layout, startingZoneNumber: startingZoneNumber)
        wireframe.translatesAutoresizingMaskIntoConstraints = false

        let nameLabel = NSTextField(labelWithString: screen.name.isEmpty ? "Display" : screen.name)
        nameLabel.font = NSFont.systemFont(ofSize: 12)
        nameLabel.alignment = .center
        nameLabel.lineBreakMode = .byTruncatingMiddle
        nameLabel.translatesAutoresizingMaskIntoConstraints = false

        let layoutMenu = NSPopUpButton(frame: .zero, pullsDown: false)
        layoutMenu.controlSize = .small
        layoutMenu.font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        layoutMenu.addItems(withTitles: ScreenLayoutPreset.allCases.map(\.displayName))
        if let index = ScreenLayoutPreset.allCases.firstIndex(of: screen.layout) {
            layoutMenu.selectItem(at: index)
        }
        layoutMenu.target = self
        layoutMenu.action = #selector(layoutMenuChanged(_:))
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
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    @objc private func layoutMenuChanged(_ sender: NSPopUpButton) {
        let presets = ScreenLayoutPreset.allCases
        guard presets.indices.contains(sender.indexOfSelectedItem) else { return }
        onSelectLayout(presets[sender.indexOfSelectedItem])
    }
}
