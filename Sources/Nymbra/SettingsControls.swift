import AppKit
import CoreText
import Foundation
import NymbraCore
import NymbraInput

// The settings window's own controls: switches and cards drawn to
// the interface concept rather than taken from AppKit's stock set.

/// The panel accent from the interface concept (`--accent: #a99aff`). Used
/// directly rather than `controlAccentColor`, because the system accent follows
/// the user's macOS setting and would not match the design.
let nymbraAccent = NSColor(red: 0.663, green: 0.604, blue: 1.0, alpha: 1.0)

/// A pill toggle with a sliding knob, drawn the way the interface concept shows
/// it, rather than the system checkbox that `NSButton`'s switch style produces.
final class ToggleSwitch: NSButton {
    private let knob = CALayer()

    convenience init() {
        self.init(frame: .zero)
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        commonInit()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        commonInit()
    }

    private func commonInit() {
        setButtonType(.toggle)
        isBordered = false
        title = ""
        wantsLayer = true
        layer?.cornerRadius = 9
        knob.cornerRadius = 6
        knob.backgroundColor = NSColor.white.cgColor
        layer?.addSublayer(knob)
        updateAppearance()
    }

    override var state: NSControl.StateValue {
        didSet { updateAppearance() }
    }

    override func layout() {
        super.layout()
        updateAppearance()
    }

    private func updateAppearance() {
        let on = state == .on
        layer?.backgroundColor = (on ? nymbraAccent
                                     : NSColor(red: 0.255, green: 0.278, blue: 0.345, alpha: 1.0)).cgColor
        let knobSize: CGFloat = 12
        let x = on ? max(3, bounds.width - knobSize - 3) : 3
        knob.frame = CGRect(x: x, y: (bounds.height - knobSize) / 2, width: knobSize, height: knobSize)
        knob.cornerRadius = knobSize / 2
    }
}

/// A pane's stack, flipped so its content starts at the top of the pane. A
/// non-flipped document view inside an `NSScrollView` is laid out from the
/// bottom, which would otherwise leave the empty space at the top.
final class PaneStackView: NSStackView {
    override var isFlipped: Bool { true }
}

/// A small button with custom padding (for "Default", "Validate", etc.)
final class SmallButton: NSButton {
    init(title: String, target: AnyObject?, action: Selector?) {
        super.init(frame: .zero)
        self.title = title
        self.target = target
        self.action = action
        bezelStyle = .regularSquare
        isBordered = true
        font = .systemFont(ofSize: 14)
        contentTintColor = NSColor(red: 0.796, green: 0.816, blue: 0.863, alpha: 1.0)  // #cbd0dc
        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.borderWidth = 1
        layer?.borderColor = NSColor(red: 0.231, green: 0.255, blue: 0.322, alpha: 1.0).cgColor  // #3b4152
        layer?.backgroundColor = NSColor(red: 0.141, green: 0.161, blue: 0.212, alpha: 1.0).cgColor  // #242936
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not used") }

    override var intrinsicContentSize: NSSize {
        let size = super.intrinsicContentSize
        return NSSize(width: size.width + 16, height: size.height + 8)
    }
}

/// A card that knows when the pointer is over it. The gallery cards use this to
/// lift their border and background on hover, which is what makes a row of tiles
/// feel like a control rather than a screenshot.
class HoverCardButton: NSButton {
    var isHovered = false {
        didSet {
            guard isHovered != oldValue else { return }
            hoverChanged?()
        }
    }

    var hoverChanged: (() -> Void)?
    private var trackingArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(rect: bounds,
                                  options: [.mouseEnteredAndExited, .activeInKeyWindow],
                                  owner: self)
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }

    /// The card's labels are children of the button. Without this, a click on the
    /// text lands in the label and never reaches the button's action — which
    /// makes a gallery of cards look alive only at its edges.
    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }
}

final class ShortcutCaptureButton: NSButton {}

final class ThemeCardView: HoverCardButton {
    enum SelectionState {
        case selected
        case modified
        case unselected
    }

    let preset: Configuration.Colours.Preset
    var selectionState: SelectionState = .unselected {
        didSet { needsDisplay = true }
    }

    init(preset: Configuration.Colours.Preset, target: AnyObject?, action: Selector?) {
        self.preset = preset
        super.init(frame: .zero)
        self.target = target
        self.action = action
        title = ""
        isBordered = false
        setButtonType(.momentaryPushIn)
        setAccessibilityLabel("\(preset.rawValue) theme")
        toolTip = "Use the \(preset.rawValue) theme"
        wantsLayer = true
        layer?.cornerRadius = 10
        translatesAutoresizingMaskIntoConstraints = false
        hoverChanged = { [weak self] in self?.needsDisplay = true }
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 96),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// The tiles draw from the top down so the swatch strip sits above the name,
    /// as the concept shows, rather than depending on the button's flipped state.
    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let palette = Palette(preset: preset, overrides: [:])
        let cardRect = bounds.insetBy(dx: 1.5, dy: 1.5)
        let card = NSBezierPath(roundedRect: cardRect, xRadius: 10, yRadius: 10)
        Self.nsColor(palette.background).setFill()
        card.fill()

        if selectionState == .selected {
            nymbraAccent.withAlphaComponent(0.10).setFill()
            card.fill()
        } else if isHovered {
            NSColor(white: 1.0, alpha: 0.045).setFill()
            card.fill()
        }

        let border: NSColor
        switch selectionState {
        case .selected:
            border = nymbraAccent
        case .modified:
            border = .systemOrange
        case .unselected:
            border = isHovered
                ? NSColor(red: 0.408, green: 0.376, blue: 0.514, alpha: 1.0)  // #686083
                : NSColor(white: 1.0, alpha: 0.12)
        }
        border.setStroke()
        card.lineWidth = selectionState == .unselected ? 1 : 2
        card.stroke()

        // The swatch strip: a framed patch of the palette rather than four loose
        // lozenges, so the tile reads as a theme at a glance.
        let strip = NSRect(x: cardRect.minX + 9,
                           y: cardRect.minY + 9,
                           width: cardRect.width - 18,
                           height: 42)
        let stripPath = NSBezierPath(roundedRect: strip, xRadius: 6, yRadius: 6)
        Self.nsColor(Palette.blend(palette.background, with: palette.foreground, amount: 0.045)).setFill()
        stripPath.fill()
        NSColor(white: 1.0, alpha: 0.09).setStroke()
        stripPath.lineWidth = 1
        stripPath.stroke()

        for (index, name) in ["red", "green", "yellow", "blue"].enumerated() {
            guard let colour = palette.colour(named: name) else { continue }
            let swatch = NSBezierPath(roundedRect: NSRect(
                x: strip.minX + 7 + CGFloat(index) * 16,
                y: strip.maxY - 7 - 12,
                width: 12,
                height: 12
            ), xRadius: 3.5, yRadius: 3.5)
            Self.nsColor(colour).setFill()
            swatch.fill()
        }

        let title = (preset == .highContrast ? "High contrast" : preset.rawValue.capitalized) as NSString
        let titleAttributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 14, weight: .semibold),
            .foregroundColor: Self.nsColor(palette.foreground),
        ]
        title.draw(in: NSRect(x: cardRect.minX + 10,
                              y: strip.maxY + 8,
                              width: cardRect.width - 20,
                              height: 15),
                   withAttributes: titleAttributes)

        let badge: String?
        let badgeColor: NSColor
        switch selectionState {
        case .selected:
            badge = "✓"
            badgeColor = nymbraAccent
        case .modified:
            badge = "Modified"
            badgeColor = .systemOrange
        case .unselected:
            badge = nil
            badgeColor = .clear
        }
        if let badge {
            let text = badge as NSString
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 14, weight: .medium),
                .foregroundColor: badgeColor,
            ]
            let width = text.size(withAttributes: attributes).width
            text.draw(at: NSPoint(x: cardRect.maxX - 10 - width, y: strip.maxY + 10),
                      withAttributes: attributes)
        }
    }

    private static func nsColor(_ rgb: Palette.RGB) -> NSColor {
        NSColor(srgbRed: CGFloat(rgb.red) / 255,
                green: CGFloat(rgb.green) / 255,
                blue: CGFloat(rgb.blue) / 255,
                alpha: 1)
    }
}

// MARK: - Small helpers

extension Array {
    /// A subscript that answers with nothing rather than trapping. Used for
    /// mapping a popup's index back to a value, where a stale index is a state
    /// the user can reach and a crash is not an acceptable answer.
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
