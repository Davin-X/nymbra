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
    let blinkToggle = NSButton(checkboxWithTitle: "Blink cursor", target: nil, action: nil)
    let scrollbackField = NSTextField()
    let confirmToggle = NSButton(checkboxWithTitle: "Confirm before closing", target: nil, action: nil)
    let shellIntegrationToggle = NSButton(checkboxWithTitle: "Shell integration", target: nil, action: nil)
    let updateCheckToggle = NSButton(checkboxWithTitle: "Check for updates daily", target: nil, action: nil)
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
        field.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        field.textColor = .secondaryLabelColor
        return field
    }

    /// A caption that wraps. The width cap stops it from widening the window to fit on one line.
    func note(_ text: String) -> NSTextField {
        let field = NSTextField(wrappingLabelWithString: text)
        field.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        field.textColor = .secondaryLabelColor
        field.preferredMaxLayoutWidth = 360
        return field
    }

    func heading(_ title: String) -> NSTextField {
        let field = NSTextField(labelWithString: title)
        field.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
        return field
    }

    /// A hairline as wide as `view`'s content. Add it to `view` before it is used.
    func separator(in view: NSView) -> NSBox {
        let line = NSBox()
        line.boxType = .separator
        line.translatesAutoresizingMaskIntoConstraints = false
        line.widthAnchor.constraint(equalToConstant: 660).isActive = true
        return line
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

    /// The panes' one row layout: a right-aligned "Label:" beside its control, as
    /// in the system's own settings. A row with no label sits under the controls.
    func formGrid(_ rows: [(label: String, control: NSView)]) -> NSGridView {
        let grid = NSGridView(numberOfColumns: 2, rows: 0)
        grid.rowSpacing = 10
        grid.columnSpacing = 8
        grid.rowAlignment = .firstBaseline
        for (label, control) in rows {
            var title = NSGridCell.emptyContentView
            if !label.isEmpty {
                title = NSTextField(labelWithString: label + ":")
                control.setAccessibilityTitleUIElement(title)
            }
            grid.addRow(with: [title, control])
        }
        grid.column(at: 0).xPlacement = .trailing
        // Fixed, so the controls start at the same place on every tab.
        grid.column(at: 0).width = 140
        return grid
    }
}
