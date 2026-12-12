import AppKit
import CoreText
import Foundation
import NymbraCore
import NymbraInput

///
/// Every control writes one field of `Configuration` and hands the whole thing
/// back, which the application applies to the open terminals and then saves.
/// There is no state here that is not in the configuration — which is what stops
/// the window and the file from disagreeing, and what makes the preview real
/// rather than a mock-up.
final class SettingsWindowController: NSWindowController, NSTextFieldDelegate, NSSearchFieldDelegate,
    NSWindowDelegate {

    var configuration: Configuration
    let onChange: (Configuration) -> Void

    let pageOrder = ["Appearance", "Keyboard", "Shell", "Behavior", "Advanced"]
    let tabs = NSTabViewController()
    var keyboardRows: [Command: NSView] = [:]
    let preview = PreviewView()
    let fontPopup = NSPopUpButton()
    let fontSizeField = NSTextField()
    let fontSizeStepper = NSStepper()
    let cursorSegments = NSSegmentedControl(labels: ["Block", "Bar", "Underline"],
                                                    trackingMode: .selectOne,
                                                    target: nil,
                                                    action: nil)
    let shortcutFilter = NSSearchField()
    let shortcutFilterEmpty = NSTextField(labelWithString: "No matching commands.")
    let blinkToggle = ToggleSwitch()
    let scrollbackField = NSTextField()
    let confirmToggle = ToggleSwitch()
    let shellIntegrationToggle = ToggleSwitch()
    let shellPopup = NSPopUpButton()
    let shellPathField = NSTextField()
    let shellNote = NSTextField(labelWithString: "")
    let contrastLabel = NSTextField(labelWithString: "")
    // The gallery lives beside the colour controls rather than replacing them:
    // pick a preset with one click, then adjust individual colours freely.
    // A preset that arrives while overrides exist is "Modified" rather than
    // selected — the overrides are what the terminal actually shows.
    var gallery: [ThemeCardView] = []
    let galleryModifiedNote = NSTextField(labelWithString: "Modified — Revert to preset")
    let galleryRevertButton = NSButton(title: "Revert", target: nil, action: nil)
    var colourWells: [String: NSColorWell] = [:]
    var promptStyleCards: [String: NSButton] = [:]
    let promptApplyToggle = NSButton(checkboxWithTitle: "Apply in zsh tabs",
                                             target: nil,
                                             action: nil)
    var shortcutFields: [Command: ShortcutCaptureButton] = [:]
    let shortcutWarning = NSTextField(labelWithString: "")
    var shortcutMonitor: Any?

    /// The command whose shortcut is being recorded, if one is.
    var recordingShortcut: Command?

    init(configuration: Configuration, onChange: @escaping (Configuration) -> Void) {
        self.configuration = configuration
        self.onChange = onChange

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 700, height: 600),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.toolbarStyle = .preference
        // The panel is painted dark, so system text and controls must be dark-style in light mode too.
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = NSColor(red: 0.094, green: 0.106, blue: 0.141, alpha: 1.0)  // #181b24
        super.init(window: window)
        window.delegate = self

        makeTabs()
        window.contentViewController = tabs
        // Sized here, not by a preferredContentSize on the pages: that would lock the window.
        window.setContentSize(NSSize(width: 700, height: 600))
        window.contentMinSize = NSSize(width: 700, height: 600)
        // Named after the selected tab; assigning a content view controller does not do this by itself.
        window.bind(.title, to: tabs, withKeyPath: "title", options: nil)
        reload(from: configuration)
        window.center()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    // MARK: - Layout

    /// One toolbar tab per page. The panes are all built here, so every control
    /// exists as soon as the window does, shown or not.
    func makeTabs() {
        let panes = [appearancePane(), keyboardPane(), shellPane(), behaviourPane(), advancedPane()]
        tabs.tabStyle = .toolbar
        for (title, pane) in zip(pageOrder, panes) {
            let page = NSViewController()
            page.title = title
            page.view = scrollable(pane)
            if title == "Appearance" { page.view = pinned(previewHeader(), above: page.view) }
            let item = NSTabViewItem(viewController: page)
            item.image = NSImage(systemSymbolName: Self.pageIcon(title), accessibilityDescription: nil)
            tabs.addTabViewItem(item)
        }
    }

    func controlTextDidChange(_ notification: Notification) {
        guard let field = notification.object as? NSSearchField, field === shortcutFilter else { return }
        let query = shortcutFilter.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        var visibleCount = 0
        for (command, row) in keyboardRows {
            let isVisible = query.isEmpty
                || command.title.localizedCaseInsensitiveContains(query)
                || command.explanation.localizedCaseInsensitiveContains(query)
            row.isHidden = !isVisible
            if isVisible { visibleCount += 1 }
        }
        shortcutFilterEmpty.isHidden = visibleCount > 0
    }

    func selectPage(_ title: String) {
        tabs.selectedTabViewItemIndex = pageOrder.firstIndex(of: title) ?? 0
    }

    static func pageIcon(_ title: String) -> String {
        switch title {
        case "Appearance": return "textformat"
        case "Keyboard": return "keyboard"
        case "Shell": return "terminal"
        case "Behavior": return "slider.horizontal.3"
        case "Advanced": return "paintpalette"
        default: return "circle"
        }
    }

    /// A pane wrapped so a small window scrolls instead of clipping, and a
    /// large window gives the extra space to the content.
    func scrollable(_ pane: NSView) -> NSView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.drawsBackground = false
        scroll.documentView = pane
        // The pane stack is flipped, so it is laid out from the top down. It keeps
        // its own (intrinsic) height and simply scrolls when that is taller than
        // the clip view; it is deliberately *not* stretched to the clip view's
        // height, because stretching would spread the rows apart in a tall window.
        pane.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            pane.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            pane.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            pane.trailingAnchor.constraint(equalTo: scroll.contentView.trailingAnchor),
            pane.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
        ])
        return scroll
    }

    func pinned(_ header: NSView, above body: NSView) -> NSView {
        let view = NSView()
        body.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(header)
        view.addSubview(body)
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: view.topAnchor),
            header.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            body.topAnchor.constraint(equalTo: header.bottomAnchor),
            body.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            body.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            body.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        return view
    }

    func paneStack() -> NSStackView {
        let stack = PaneStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.distribution = .fill
        stack.spacing = 16
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
        stack.translatesAutoresizingMaskIntoConstraints = false
        return stack
    }

    func caption(_ text: String) -> NSTextField {
        let field = NSTextField(labelWithString: text)
        field.font = .systemFont(ofSize: 14)
        field.textColor = NSColor(red: 0.639, green: 0.671, blue: 0.741, alpha: 1.0)  // #a3acc0
        return field
    }

    // A section heading with title and optional subtle description
    func sectionHeading(_ title: String, description: String? = nil) -> NSView {
        let titleLabel = NSTextField(labelWithString: title)
        titleLabel.font = .systemFont(ofSize: 14, weight: .semibold)
        titleLabel.textColor = NSColor(red: 0.875, green: 0.890, blue: 0.929, alpha: 1.0)  // #dfe3ed
        if let description {
            let descLabel = NSTextField(labelWithString: description)
            descLabel.font = .systemFont(ofSize: 12, weight: .regular)
            descLabel.textColor = NSColor(red: 0.639, green: 0.671, blue: 0.741, alpha: 1.0)  // #a3acc0
            let spacer = NSView()
            spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
            let stack = NSStackView(views: [titleLabel, spacer, descLabel])
            stack.orientation = .horizontal
            stack.alignment = .centerY
            stack.distribution = .fill
            stack.spacing = 8
            return stack
        }
        return titleLabel
    }

    // A card container with border and background (like .preview-card in concept)
    func cardView() -> NSView {
        let view = NSView()
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor(red: 0.043, green: 0.055, blue: 0.094, alpha: 1.0).cgColor  // #0b0e18
        view.layer?.borderWidth = 1
        view.layer?.borderColor = NSColor(red: 0.208, green: 0.231, blue: 0.294, alpha: 1.0).cgColor  // #353b4b
        view.layer?.cornerRadius = 9
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }

    /// A grid whose columns share the available width equally. `NSGridView` sizes
    /// its columns to the widest cell, which left the tiles huddled at the left
    /// with a gap at the right once the window was resized; equal-width rows fill
    /// the pane and stay aligned at every width.
    func equalWidthGrid(rows: [[NSView]], columns: Int, spacing: CGFloat = 10) -> NSStackView {
        let grid = NSStackView()
        grid.orientation = .vertical
        grid.alignment = .width
        grid.distribution = .fill
        grid.spacing = spacing
        grid.translatesAutoresizingMaskIntoConstraints = false

        for cells in rows {
            var padded = cells
            while padded.count < columns { padded.append(NSView()) }
            let row = NSStackView(views: padded)
            row.orientation = .horizontal
            row.alignment = .centerY
            row.distribution = .fillEqually
            row.spacing = spacing
            row.translatesAutoresizingMaskIntoConstraints = false
            grid.addArrangedSubview(row)
            // A vertical stack does not stretch its rows on its own; the row is
            // anchored to the grid so every column shares the same width.
            row.widthAnchor.constraint(equalTo: grid.widthAnchor).isActive = true
        }
        return grid
    }

    // An inline row with label + control, bottom border (like .inline-row in concept)
    func inlineRow(title: String, help: String? = nil, control: NSView) -> NSView {
        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false

        let labelStack = NSStackView()
        labelStack.orientation = .vertical
        labelStack.alignment = .leading
        labelStack.spacing = 3
        labelStack.translatesAutoresizingMaskIntoConstraints = false

        let titleLabel = NSTextField(labelWithString: title)
        titleLabel.font = .systemFont(ofSize: 14, weight: .medium)
        titleLabel.textColor = NSColor(red: 0.847, green: 0.863, blue: 0.902, alpha: 1.0)  // #d8dce6
        labelStack.addArrangedSubview(titleLabel)

        if let help {
            let helpLabel = NSTextField(labelWithString: help)
            helpLabel.font = .systemFont(ofSize: 14)
            helpLabel.textColor = NSColor(red: 0.682, green: 0.706, blue: 0.761, alpha: 1.0)  // #aeb4c2
            helpLabel.lineBreakMode = .byWordWrapping
            helpLabel.maximumNumberOfLines = 2
            helpLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            labelStack.addArrangedSubview(helpLabel)
        }

        // The label takes whatever the control does not: it must not be pinned to
        // a fixed width, or a longer help line is truncated mid-word.
        labelStack.setContentHuggingPriority(.defaultLow, for: .horizontal)
        labelStack.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        container.addSubview(labelStack)
        // The control is placed by the row's constraints, so its autoresizing mask
        // must not also dictate a position (which would leave a segmented control
        // sitting under its own label instead of at the trailing edge).
        control.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(control)

        NSLayoutConstraint.activate([
            labelStack.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            labelStack.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            labelStack.topAnchor.constraint(greaterThanOrEqualTo: container.topAnchor, constant: 6),
            labelStack.bottomAnchor.constraint(lessThanOrEqualTo: container.bottomAnchor, constant: -6),
            labelStack.widthAnchor.constraint(greaterThanOrEqualToConstant: 120),

            control.leadingAnchor.constraint(greaterThanOrEqualTo: labelStack.trailingAnchor, constant: 12),
            control.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            control.centerYAnchor.constraint(equalTo: container.centerYAnchor),

            container.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
        ])

        // Bottom border
        let border = NSBox()
        border.boxType = .separator
        border.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(border, positioned: .below, relativeTo: nil)
        NSLayoutConstraint.activate([
            border.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            border.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            border.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            border.heightAnchor.constraint(equalToConstant: 1),
        ])

        return container
    }
}
