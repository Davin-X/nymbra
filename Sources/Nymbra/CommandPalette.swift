import AppKit
import NymbraCore
import NymbraInput

/// A searchable list of the commands Nymbra can perform.
///
/// The command history is the same panel over different rows: it overrides
/// `rows(matching:)` and `activate(_:)`.
class CommandPaletteController: NSWindowController, NSTextFieldDelegate, NSWindowDelegate {
    private let commands: [Command]
    private let onSelect: (Command) -> Void
    private let searchField = NSTextField()
    private let results = PaneStackView()
    private let hint = NSTextField(labelWithString: "")
    private(set) var configuration: Configuration
    private var visibleCommands: [Command] = []
    private var visibleRowData: [Row] = []
    private var selectedIndex = 0
    private weak var parentWindow: NSWindow?
    private var listHeight: NSLayoutConstraint?

    struct Row {
        let title: String
        let tooltip: String
    }

    var panelTitle: String { "Command Palette" }
    var searchPlaceholder: String { "Search commands…" }
    var keyHint: String { "↑ ↓ to navigate  ·  Return to run  ·  Esc to close" }
    var emptyTitle: String { "No matching commands" }
    var emptyHint: String { "Try another command name" }

    init(commands: [Command], configuration: Configuration, onSelect: @escaping (Command) -> Void) {
        self.commands = commands
        self.configuration = configuration
        self.onSelect = onSelect

        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 390),
            styleMask: [.titled, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = true
        panel.isReleasedWhenClosed = false
        panel.level = .floating
        super.init(window: panel)
        panel.title = panelTitle
        panel.delegate = self

        buildContent(in: panel)
        reload(configuration: configuration)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private func buildContent(in panel: NSPanel) {
        searchField.placeholderString = searchPlaceholder
        searchField.font = .systemFont(ofSize: 16)
        searchField.focusRingType = .default
        searchField.delegate = self

        results.orientation = .vertical
        results.alignment = .leading
        results.spacing = 2
        results.translatesAutoresizingMaskIntoConstraints = false

        let scroll = NSScrollView()
        scroll.documentView = results
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.translatesAutoresizingMaskIntoConstraints = false

        hint.stringValue = keyHint
        hint.font = .systemFont(ofSize: 11)
        hint.textColor = .secondaryLabelColor

        let content = NSStackView(views: [searchField, scroll, hint])
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 12
        content.edgeInsets = NSEdgeInsets(top: 18, left: 18, bottom: 14, right: 18)
        content.translatesAutoresizingMaskIntoConstraints = false
        panel.contentView = NSView()
        panel.contentView?.addSubview(content)
        let listHeight = scroll.heightAnchor.constraint(equalToConstant: 34)
        self.listHeight = listHeight
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: panel.contentView!.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: panel.contentView!.trailingAnchor),
            content.topAnchor.constraint(equalTo: panel.contentView!.topAnchor),
            content.bottomAnchor.constraint(equalTo: panel.contentView!.bottomAnchor),
            searchField.widthAnchor.constraint(equalTo: content.widthAnchor, constant: -36),
            scroll.widthAnchor.constraint(equalTo: content.widthAnchor, constant: -36),
            listHeight,
            results.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
        ])
    }

    func reload(configuration: Configuration) {
        self.configuration = configuration
        renderResults(matching: searchField.stringValue)
    }

    func show(over parent: NSWindow?) {
        parentWindow = parent
        if let parent {
            let frame = parent.frame
            window?.setFrameOrigin(NSPoint(
                x: frame.midX - (window?.frame.width ?? 0) / 2,
                y: frame.midY - (window?.frame.height ?? 0) / 2
            ))
        } else {
            window?.center()
        }
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        window?.makeFirstResponder(searchField)
        searchField.selectText(nil)
    }

    func controlTextDidChange(_ notification: Notification) {
        updateQuery(searchField.stringValue)
    }

    /// Show a query. Typing and a programmatic change both come through here, so
    /// there is one place that knows how a query becomes a list.
    func updateQuery(_ query: String) {
        searchField.stringValue = query
        // A new shortlist starts at its first row. Keeping the old index would
        // point the highlight at whatever slot happened to survive the filter.
        selectedIndex = 0
        renderResults(matching: query)
    }

    /// Arrows, Return and Escape arrive *here*, not in a text field's own
    /// `keyDown` — while a field is being edited the first responder is the
    /// field's editor, an `NSTextView`, and the control itself never sees the
    /// key. That is measured rather than assumed: a key event sent the way the
    /// application sends one reaches this method with `moveUp:`, `moveDown:`,
    /// `insertNewline:` and `cancelOperation:`, and never reaches a `keyDown`
    /// override on the field.
    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        switch commandSelector {
        case #selector(NSResponder.moveUp(_:)):
            moveSelection(by: -1)
            return true
        case #selector(NSResponder.moveDown(_:)):
            moveSelection(by: 1)
            return true
        case #selector(NSResponder.insertNewline(_:)):
            chooseSelection()
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            dismiss()
            return true
        default:
            return false
        }
    }

    /// The rows a query leaves, in draw order.
    func rows(matching query: String) -> [Row] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        visibleCommands = commands.filter { command in
            needle.isEmpty
                || command.title.localizedCaseInsensitiveContains(needle)
                || command.explanation.localizedCaseInsensitiveContains(needle)
        }
        return visibleCommands.map { Row(title: rowTitle(for: $0), tooltip: $0.explanation) }
    }

    /// Run the row at `index` of the last `rows(matching:)`.
    func activate(_ index: Int) {
        guard visibleCommands.indices.contains(index) else { return }
        onSelect(visibleCommands[index])
    }

    private func renderResults(matching query: String) {
        for view in results.arrangedSubviews {
            results.removeArrangedSubview(view)
            view.removeFromSuperview()
        }

        visibleRowData = rows(matching: query)
        defer { fitPanel() }
        selectedIndex = min(selectedIndex, max(visibleRowData.count - 1, 0))

        guard !visibleRowData.isEmpty else {
            let empty = NSTextField(wrappingLabelWithString: emptyTitle)
            empty.textColor = .secondaryLabelColor
            results.addArrangedSubview(empty)
            empty.widthAnchor.constraint(equalTo: results.widthAnchor).isActive = true
            hint.stringValue = emptyHint
            return
        }

        hint.stringValue = keyHint
        for (index, row) in visibleRowData.enumerated() {
            let button = rowButton(row, index: index)
            results.addArrangedSubview(button)
            // A row spans the list, so its highlight is a full-width bar and the
            // whole row is a click target. The constraint is made *here*, after
            // the button has a superview: between views with no common ancestor —
            // which is what a button and the stack are until it joins it — an
            // activated constraint throws, and the palette is built before it is
            // ever shown, so it would throw on the keystroke that opens it.
            button.widthAnchor.constraint(equalTo: results.widthAnchor).isActive = true
        }
        updateSelection()
    }

    /// The list is as tall as its rows, up to eight; the panel keeps its top edge.
    private func fitPanel() {
        guard let window, let content = window.contentView?.subviews.first else { return }
        listHeight?.constant = CGFloat(min(max(visibleRowData.count, 1), 8)) * 36 - 2
        let top = NSPoint(x: window.frame.minX, y: window.frame.maxY)
        window.setContentSize(NSSize(width: 520, height: content.fittingSize.height))
        window.setFrameTopLeftPoint(top)
    }

    /// Another window took the keyboard. Not `dismiss()`, which would take it back.
    func windowDidResignKey(_ notification: Notification) {
        window?.orderOut(nil)
    }

    /// The text of a row: the command's name, and the shortcut it answers to now.
    private func rowTitle(for command: Command) -> String {
        let shortcut = Command.shortcut(for: command, overrides: configuration.keyboard.overrides)
            .map { "  \($0.display)" } ?? ""
        return "\(command.title)\(shortcut)"
    }

    private func rowButton(_ row: Row, index: Int) -> NSButton {
        let button = NSButton(title: "\u{2003}\(row.title)", target: self, action: #selector(rowClicked(_:)))
        button.tag = index
        button.alignment = .left
        button.isBordered = false
        button.wantsLayer = true
        button.layer?.cornerRadius = 6
        button.setButtonType(.momentaryPushIn)
        button.toolTip = row.tooltip
        button.lineBreakMode = .byTruncatingTail
        button.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        button.translatesAutoresizingMaskIntoConstraints = false
        button.heightAnchor.constraint(equalToConstant: 34).isActive = true
        return button
    }

    @objc private func rowClicked(_ sender: NSButton) {
        choose(sender.tag)
    }

    private func moveSelection(by offset: Int) {
        guard !visibleRowData.isEmpty else { return }
        selectedIndex = (selectedIndex + offset + visibleRowData.count) % visibleRowData.count
        updateSelection()
    }

    private func updateSelection() {
        for (index, view) in results.arrangedSubviews.enumerated() {
            guard let button = view as? NSButton else { continue }
            let selected = index == selectedIndex
            button.layer?.backgroundColor = selected ? NSColor.selectedContentBackgroundColor.cgColor : nil
            button.contentTintColor = selected ? .alternateSelectedControlTextColor : .labelColor
            button.setAccessibilitySelected(selected)
            if selected { button.scrollToVisible(button.bounds) }
        }
    }

    private func chooseSelection() {
        guard visibleRowData.indices.contains(selectedIndex) else { return }
        choose(selectedIndex)
    }

    private func choose(_ index: Int) {
        dismiss()
        activate(index)
    }

    private func dismiss() {
        window?.orderOut(nil)
        parentWindow?.makeKeyAndOrderFront(nil)
    }

    // MARK: - Reading the palette back
    //
    // `--palette-test` drives the palette with real key events and prints what
    // came back. These are the facts it needs to see, and they are the same
    // values the palette draws — so a query that filters nothing, or a highlight
    // that does not move, is visible rather than merely invisible.

    /// The rows on screen, with their shortcut labels, in draw order.
    var visibleRows: [String] { visibleRowData.map(\.title) }

    /// What Return would run.
    var selectedCommand: Command? {
        visibleCommands.indices.contains(selectedIndex) ? visibleCommands[selectedIndex] : nil
    }

    /// Whether the panel is on screen. Escape has to be able to make this false.
    var isShowing: Bool { window?.isVisible == true }

    /// The query the search field is holding.
    var query: String { searchField.stringValue }
}
