import AppKit
import CoreText
import NymbraCore
import NymbraInput

/// Draws the screen model onto a character grid with CoreText, one drawn run per
/// row, plus a background rectangle wherever the cell background is not the
/// default.
///
/// Cell metrics are measured from CoreText rather than assumed, so every glyph
/// lands exactly on the grid. This renderer is deliberately simple and is the
/// piece Metal replaces in M3 — `ARCHITECTURE.md` invariant 1 keeps it a pure
/// function of the model, which is what makes that swap cheap.
final class TermView: NSView {
    var onInput: (([UInt8]) -> Void)?
    var onResize: ((GridSize) -> Void)?
    var onFindCancel: (() -> Void)?
    /// A click landed here, so this pane should take the keyboard. Altitude rather
    /// than a decision: which pane is focused is the window's to say.
    var onFocus: (() -> Void)?
    /// Opens a clicked web address. A property so the proofs do not open a browser.
    var onOpenLink: (URL) -> Void = { NSWorkspace.shared.open($0) }

    private let screen: Screen

    /// The settings in force. Held rather than read from a global, so the view
    /// stays a pure function of what it was given — which is what makes the
    /// settings window's live preview a matter of calling `apply`.
    private var configuration: Configuration
    private var theme: Theme

    private var font: CTFont
    private var boldFont: CTFont
    private var cellWidth: CGFloat
    private var cellHeight: CGFloat
    private var ascent: CGFloat
    private var descent: CGFloat
    // Room around the grid, so text does not sit against the window's edge —
    // the breathing space the concept gives the canvas.
    private let paddingX: CGFloat = 14
    private let paddingY: CGFloat = 10

    private(set) var cols: Int
    private(set) var rows: Int

    /// The grid this view currently shows, as one value. The same value the
    /// shell is told about, so the two can only ever agree.
    var grid: GridSize { GridSize(rows: rows, cols: cols) }

    /// Lines the viewport is scrolled up into scrollback. Zero is the live
    /// screen.
    private var scrollOffset = 0
    /// Trackpad scroll deltas are fractional. Carry the remainder between events
    /// so a slow scroll is not rounded away to nothing.
    private var scrollRemainder: CGFloat = 0

    /// How much of the scrollback had been appended when the view last looked.
    /// The difference is how far history moved under a viewport scrolled up
    /// into it, which is what keeps that viewport still while output arrives.
    private var seenAppendedCount = 0

    /// The vertical scrollbar that sits on the right edge of the pane.
    ///
    /// Overlay style: it floats over the terminal and takes no grid space, so
    /// showing it never resizes the shell. A bare `NSScroller` does not fade the
    /// way one inside a scroll view does, so the view decides: it shows while the
    /// viewport is up in history, flashes briefly after a scroll back to the live
    /// screen, and is otherwise hidden — so it neither covers the last column nor
    /// catches clicks meant for a selection.
    private let scroller: TerminalScroller = {
        let s = TerminalScroller()
        s.scrollerStyle = .overlay
        s.knobStyle = .default
        s.isHidden = true
        return s
    }()

    // MARK: Input method state

    /// Text being composed by the input method and not yet committed: the
    /// reading of a Japanese word, a dead key's accent. Drawn at the cursor,
    /// underlined, and never sent to the program until it is committed.
    private(set) var markedText = ""
    private var markedSelection = NSRange(location: 0, length: 0)
    /// The key press the input method is working on, so a key it hands back
    /// with no text (`doCommand`) can still be sent as itself.
    private var pendingKeyEvent: NSEvent?

    /// The longest a program may hold a frame open (DEC 2026) before the view
    /// draws anyway.
    private var syncTimeout: Timer?

    /// Whether the view is holding its last complete frame for a program that
    /// is mid-frame (DEC 2026). For the proofs.
    var isHoldingFrame: Bool { syncTimeout != nil }

    /// Cursor blink phase, and the timer that advances it.
    private var blinkOn = true
    private var blinkTimer: Timer?

    /// Whether this pane has the keyboard. Drawn, because with more than one pane
    /// on screen "where does my typing go?" has to be answerable at a glance: an
    /// unfocused pane shows its cursor as an outline.
    var isFocused = true {
        didSet {
            guard isFocused != oldValue else { return }
            // The other panes of a split recede, unless the person asked for more contrast.
            alphaValue = isFocused || NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast ? 1 : 0.65
            updateBlinkTimer()
            needsDisplay = true
        }
    }

    /// The current selection, if any. An optional rather than an empty selection,
    /// so a plain click clears the highlight instead of leaving one cell lit.
    private var selection: Selection? {
        didSet { selectionSnapshot = selectedText }
    }
    private var selectionSnapshot = ""
    var hasSelection: Bool { selection != nil }
    /// Where a drag started. Kept apart from the selection so that the highlight
    /// only appears once the pointer has actually moved.
    private var dragAnchor: Selection.Position?
    /// Whether the left button's press went to the program, so its drag and
    /// release go there too, whatever Shift or the mouse mode do meanwhile.
    private var pressWasReported = false
    /// The last cell a bare move was reported for: xterm reports cells, not pixels.
    private var lastMotionCell: Selection.Position?

    init(frame: NSRect, screen: Screen, configuration: Configuration) {
        self.screen = screen
        self.configuration = configuration
        self.theme = Theme(configuration)

        let metrics = TermView.metrics(for: configuration)
        self.font = metrics.font
        self.boldFont = metrics.boldFont
        self.ascent = metrics.ascent
        self.descent = metrics.descent
        self.cellHeight = metrics.cellHeight
        self.cellWidth = metrics.cellWidth

        let size = GridSize(
            fittingWidth: frame.width,
            height: frame.height,
            paddingX: paddingX,
            paddingY: paddingY,
            cellWidth: metrics.cellWidth,
            cellHeight: metrics.cellHeight
        )
        self.cols = size.cols
        self.rows = size.rows

        super.init(frame: frame)
        registerForDraggedTypes([.fileURL])
        screen.scrollbackLimit = configuration.behaviour.scrollbackLines
        seenAppendedCount = screen.scrollback.appendedCount

        scroller.target = self
        scroller.action = #selector(scrollerDidChange(_:))
        addSubview(scroller)
        scroller.frame = scrollerFrame()
        updateScroller()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var acceptsFirstResponder: Bool { true }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        updateGridSize()
        scroller.frame = scrollerFrame()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateBlinkTimer()
    }

    override func layout() {
        super.layout()
        scroller.frame = scrollerFrame()
    }

    /// The scroller's frame, pinned to the right edge of the view.
    private func scrollerFrame() -> NSRect {
        let width = NSScroller.scrollerWidth(for: .regular, scrollerStyle: scroller.scrollerStyle)
        return NSRect(x: bounds.width - width, y: 0, width: width, height: bounds.height)
    }

    /// Apply new settings. Live: the metrics are re-measured and the grid
    /// resized with no restart, which is what makes the settings window's
    /// preview work.
    func apply(_ newConfiguration: Configuration) {
        configuration = newConfiguration
        theme = Theme(newConfiguration)

        let metrics = TermView.metrics(for: newConfiguration)
        font = metrics.font
        boldFont = metrics.boldFont
        ascent = metrics.ascent
        descent = metrics.descent
        cellHeight = metrics.cellHeight
        cellWidth = metrics.cellWidth

        screen.scrollbackLimit = newConfiguration.behaviour.scrollbackLines
        updateGridSize()
        updateBlinkTimer()
        needsDisplay = true
        updateScroller()
    }

    private func updateGridSize() {
        // A view with no size is not a terminal with no cells. A view is sizeless
        // for a moment every time it is put into a window — the frame is set
        // before the container around it has been laid out — and sizing the screen
        // to fit nothing throws away everything the shell has already printed.
        // The shell never finds out, so it never redraws: the screen goes blank and
        // stays blank, with a perfectly healthy shell inside it.
        guard bounds.width > 0, bounds.height > 0 else { return }

        let size = GridSize(
            fittingWidth: bounds.width,
            height: bounds.height,
            paddingX: paddingX,
            paddingY: paddingY,
            cellWidth: cellWidth,
            cellHeight: cellHeight
        )
        guard size != grid else { return }
        cols = size.cols
        rows = size.rows
        // A resize invalidates the viewport: the grid moved under it.
        scrollOffset = 0
        scrollRemainder = 0
        onResize?(size)
        // Reflow moves text between rows: a selection or a match would now point
        // at something else.
        selection = nil
        dragAnchor = nil
        if findState != nil { findAll() }
        needsDisplay = true
        updateScroller()
    }

    // MARK: - Metrics

    private struct Metrics {
        let font: CTFont
        let boldFont: CTFont
        let ascent: CGFloat
        let descent: CGFloat
        let cellWidth: CGFloat
        let cellHeight: CGFloat
    }

    /// Measure the cell grid from the font rather than assuming it, so every
    /// glyph lands exactly on the grid.
    private static func metrics(for configuration: Configuration) -> Metrics {
        let family = configuration.appearance.fontFamily
        let size = CGFloat(configuration.appearance.fontSize)

        // A family that does not exist would otherwise be substituted silently
        // and, worse, possibly with something that is not monospaced, which
        // breaks the grid. Verify the substitution, and fall back to a font
        // whose metrics we know.
        let requested = CTFontCreateWithName(family as CFString, size, nil)
        let resolved = CTFontCopyFamilyName(requested) as String

        let font: CTFont
        if resolved.caseInsensitiveCompare(family) == .orderedSame {
            font = requested
        } else {
            FileHandle.standardError.write(
                Data("nymbra: no font family \"\(family)\"; using Menlo\n".utf8)
            )
            font = CTFontCreateWithName("Menlo" as CFString, size, nil)
        }

        let ascent = CTFontGetAscent(font)
        let descent = CTFontGetDescent(font)

        var character: UniChar = 0x4D  // 'M': the advance every mono glyph shares
        var glyph = CGGlyph()
        CTFontGetGlyphsForCharacters(font, &character, &glyph, 1)
        var advance = CGSize.zero
        CTFontGetAdvancesForGlyphs(font, .horizontal, &glyph, &advance, 1)

        return Metrics(
            font: font,
            boldFont: CTFontCreateCopyWithSymbolicTraits(font, 0, nil, .traitBold, .traitBold) ?? font,
            ascent: ascent,
            descent: descent,
            cellWidth: advance.width,
            cellHeight: (ascent + descent + CTFontGetLeading(font)).rounded()
        )
    }

    // MARK: - Cursor

    private var cursorStyle: Screen.CursorStyle {
        screen.effectiveCursorStyle(preference: configuration.behaviour.cursorShape,
                                    blinks: configuration.behaviour.cursorBlinks)
    }

    /// Blink only when the shape asks for it, the setting allows it, and this pane
    /// has the keyboard: a blinking cursor in a pane nobody is typing into is noise.
    private func updateBlinkTimer() {
        blinkTimer?.invalidate()
        blinkTimer = nil
        blinkOn = true

        guard isFocused, window != nil, cursorStyle.blinks, configuration.behaviour.cursorBlinks else { return }
        blinkTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            guard let self, self.window?.isKeyWindow == true else { return }
            self.blinkOn.toggle()
            self.needsDisplay = true
        }
    }

    /// Typing shows the cursor immediately rather than waiting for the next
    /// tick, so a keystroke never feels unacknowledged.
    private func restartBlink() {
        guard blinkTimer != nil else { return }
        blinkOn = true
    }

    // MARK: - Drawing

    private func cellOrigin(col: Int, row: Int) -> CGPoint {
        CGPoint(x: paddingX + CGFloat(col) * cellWidth,
                y: bounds.height - paddingY - CGFloat(row + 1) * cellHeight)
    }

    private func baseline(row: Int) -> CGFloat {
        bounds.height - paddingY - CGFloat(row + 1) * cellHeight + descent
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.setFillColor(theme.background)
        ctx.fill(bounds)

        // One path for history and live output: ask the model for the rows at
        // the current scroll position, and draw them.
        let lines = screen.displayRows(scrollOffset: scrollOffset)

        // The selection goes under the text, so the text keeps its own colours.
        drawSelection(ctx)
        if let state = findState, !state.query.isEmpty {
            drawFindMatches(state, ctx: ctx)
        }
        for (row, line) in lines.enumerated() { drawRow(line, row: row, ctx: ctx) }

        // The cursor belongs to the live screen, so it is not drawn while the
        // viewport sits up in scrollback. Text being composed sits where the
        // cursor is, in its place.
        if scrollOffset == 0 {
            if markedText.isEmpty { drawCursor(ctx) } else { drawMarkedText(ctx) }
        }

    }

    private func drawRow(_ line: [Cell], row: Int, ctx: CGContext) {
        // What each cell of this row is drawn in. A cell inside a find match is
        // drawn in the highlight's ink rather than in its own colour, because the
        // block behind it is not the background that colour was chosen against.
        let inks = findInks(row: row, columns: line.count)

        var col = 0
        while col < line.count {
            let attributes = line[col].attributes
            let ink = inks.isEmpty ? Ink.own : inks[col]
            var end = col
            var text = ""
            while end < line.count, line[end].attributes == attributes,
                  (inks.isEmpty ? Ink.own : inks[end]) == ink {
                if !line[end].isWideContinuation { text += line[end].text }
                end += 1
            }
            drawRun(text, col: col, width: end - col, row: row, attributes: attributes,
                    ink: inkColour(ink), ctx: ctx)
            col = end
        }
    }

    /// Which ink a cell is drawn in: its own, or one of the find highlight's.
    private enum Ink: Equatable {
        case own
        case match
        case current
    }

    private func inkColour(_ ink: Ink) -> CGColor? {
        switch ink {
        case .own: return nil
        case .match: return theme.findMatch.ink
        case .current: return theme.findCurrent.ink
        }
    }

    /// The ink for every cell of this viewport row, from the matches on it. A match
    /// is recorded against an absolute row, scrollback included, so the viewport is
    /// moved under it the same way the text is.
    private func findInks(row: Int, columns: Int) -> [Ink] {
        guard let state = findState, !state.query.isEmpty, !state.matches.isEmpty else {
            return []
        }
        let absoluteRow = screen.viewportFirstRow(scrollOffset: scrollOffset) + row
        var inks = [Ink](repeating: .own, count: columns)
        for (index, match) in state.matches.enumerated() where match.row == absoluteRow {
            let ink: Ink = index == state.currentIndex ? .current : .match
            // A match can be older than the grid: narrower now than where it was.
            let lower = min(max(match.column, 0), columns)
            for column in lower..<max(lower, min(match.column + match.columns, columns)) {
                inks[column] = ink
            }
        }
        return inks
    }

    private func drawRun(
        _ text: String,
        col: Int,
        width: Int,
        row: Int,
        attributes: Attributes,
        ink: CGColor?,
        ctx: CGContext
    ) {
        let (resolved, background) = theme.resolve(attributes, reversed: screen.reverseVideo)
        let foreground = ink ?? resolved
        let hasInk = text.contains { $0 != " " }
        if !hasInk && background == nil { return }

        let origin = cellOrigin(col: col, row: row)
        if let background {
            ctx.setFillColor(background)
            ctx.fill(CGRect(x: origin.x, y: origin.y,
                            width: CGFloat(width) * cellWidth, height: cellHeight))
        }
        guard hasInk else { return }

        if attributes.underline != .none {
            ctx.setFillColor(foreground)
            ctx.fill(CGRect(x: origin.x, y: origin.y + 1,
                            width: CGFloat(width) * cellWidth, height: 1))
        }

        let font = attributes.bold ? boldFont : self.font
        let line = CTLineCreateWithAttributedString(NSAttributedString(
            string: text,
            attributes: [
                .init(kCTFontAttributeName as String): font,
                .init(kCTForegroundColorAttributeName as String): foreground,
            ]
        ))
        ctx.textPosition = CGPoint(x: origin.x, y: baseline(row: row))
        CTLineDraw(line, ctx)
    }

    /// One rectangle per selected run of cells, rather than one per cell: a
    /// screenful of selections is otherwise hundreds of fills.
    private func drawSelection(_ ctx: CGContext) {
        guard let selection, !selection.isEmpty else { return }
        let (start, end) = selection.ordered
        ctx.setFillColor(theme.selection)

        for row in start.row...max(start.row, end.row) {
            guard row >= 0, row < rows else { continue }
            let first = row == start.row ? start.col : 0
            let last = row == end.row ? end.col : cols - 1
            guard first <= last else { continue }
            let origin = cellOrigin(col: first, row: row)
            ctx.fill(CGRect(x: origin.x, y: origin.y,
                            width: CGFloat(last - first + 1) * cellWidth,
                            height: cellHeight))
        }
    }

    private func drawCursor(_ ctx: CGContext) {
        guard screen.cursor.visible else { return }

        // The user's preference applies until a program asks for a shape of its
        // own with DECSCUSR; after that the program wins, which is what `vim`
        // and `fish` expect.
        let style = cursorStyle
        if style.blinks, !blinkOn { return }

        guard isFocused else {
            drawUnfocusedCursor(ctx, style: style)
            return
        }

        let cursor = screen.cursor
        let origin = cellOrigin(col: cursor.col, row: cursor.row)

        switch style {
        case .bar, .barBlink:
            ctx.setFillColor(theme.cursor)
            ctx.fill(CGRect(x: origin.x, y: origin.y, width: 2, height: cellHeight))
        case .underline, .underlineBlink:
            ctx.setFillColor(theme.cursor)
            ctx.fill(CGRect(x: origin.x, y: origin.y, width: cellWidth, height: 2))
        case .block, .blockBlink:
            let cell = screen.cell(row: cursor.row, col: cursor.col)
            ctx.setFillColor(theme.cursor)
            ctx.fill(CGRect(x: origin.x, y: origin.y, width: cellWidth, height: cellHeight))
            guard !cell.isBlank, !cell.isWideContinuation else { return }
            // The glyph under a block cursor is drawn in the background colour,
            // so it stays readable rather than becoming a silhouette.
            let line = CTLineCreateWithAttributedString(NSAttributedString(
                string: cell.text,
                attributes: [
                    .init(kCTFontAttributeName as String): font,
                    .init(kCTForegroundColorAttributeName as String): theme.background,
                ]
            ))
            ctx.textPosition = CGPoint(x: origin.x, y: baseline(row: cursor.row))
            CTLineDraw(line, ctx)
        }
    }

    /// The cursor of a pane that does not have the keyboard: the same shape, drawn
    /// as an outline. Visible enough to say "there is a cursor here", not filled
    /// enough to claim that typing lands here.
    private func drawUnfocusedCursor(_ ctx: CGContext, style: Screen.CursorStyle) {
        let cursor = screen.cursor
        let origin = cellOrigin(col: cursor.col, row: cursor.row)
        ctx.setStrokeColor(theme.cursor)
        ctx.setLineWidth(1)

        let rect: CGRect
        switch style {
        case .bar, .barBlink:
            rect = CGRect(x: origin.x + 0.5, y: origin.y, width: 1, height: cellHeight - 1)
        case .underline, .underlineBlink:
            rect = CGRect(x: origin.x, y: origin.y + cellHeight - 1.5, width: cellWidth - 1, height: 1)
        case .block, .blockBlink:
            rect = CGRect(x: origin.x + 0.5, y: origin.y + 0.5,
                          width: cellWidth - 1, height: cellHeight - 1)
        }
        ctx.stroke(rect)
    }


    /// Highlight the matches: a solid block behind each one, and a ring around the
    /// one the person is *on*.
    ///
    /// This is drawn before the text, and the text of a matched cell is then drawn
    /// in the highlight's ink instead (`drawRow`), which is where the contrast
    /// comes from. A wash under text that keeps its own colour is the other way to
    /// do this, and it is the wrong way: the text was coloured to be read on the
    /// terminal's background, and a tint of the same brightness behind it spends the
    /// readability the theme promised in order to say "found". A block gives the
    /// text a new background *and* a new colour, so being found never makes anything
    /// harder to read.
    ///
    /// The block is inset by a point and rounded, so two matches side by side stay
    /// two matches, and so that a highlight is not mistaken for a selection, which
    /// is the other thing that paints rectangles over this grid.
    private func drawFindMatches(_ state: FindState, ctx: CGContext) {
        guard !state.matches.isEmpty else { return }

        for (index, match) in state.matches.enumerated() {
            // A match is recorded as an absolute row — scrollback included — and
            // has to be moved into the viewport the same way the text is, or the
            // highlight lands a screenful away from what it is highlighting.
            let viewportRow = match.row - screen.viewportFirstRow(scrollOffset: scrollOffset)
            guard viewportRow >= 0, viewportRow < screen.rows else { continue }

            let origin = cellOrigin(col: match.column, row: viewportRow)
            let box = CGRect(x: origin.x + 1, y: origin.y + 1,
                             width: max(CGFloat(match.columns) * cellWidth - 2, 2),
                             height: max(cellHeight - 2, 2))
            let path = CGPath(roundedRect: box, cornerWidth: 2, cornerHeight: 2,
                              transform: nil)
            let highlight = index == state.currentIndex ? theme.findCurrent : theme.findMatch

            ctx.setFillColor(highlight.fill)
            ctx.addPath(path)
            ctx.fillPath()

            if index == state.currentIndex {
                ctx.setStrokeColor(highlight.ink)
                ctx.setLineWidth(1)
                ctx.addPath(path)
                ctx.strokePath()
            }
        }
    }

    // MARK: - Input

    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

        // Command chords belong to the application, and the menu bar handles
        // them: its key equivalents come from the same command list the settings
        // window shows. There is nothing here to send to the program.
        if flags.contains(.command) { return }

        // Escape closes the find overlay.
        if findState != nil, event.keyCode == 53 { // Escape
            if let onFindCancel {
                onFindCancel()
            } else {
                endFind()
            }
            return
        }

        // Typing returns to the live screen, the way every terminal behaves: you
        // cannot type into history.
        returnToLiveScreen()
        restartBlink()

        // Text goes through the input method, so composing (Japanese, dead keys,
        // press-and-hold accents, the emoji picker) works; keys that are not
        // text go straight to the table. The rule is `NymbraInput`'s.
        if Keyboard.routesThroughInputMethod(keyCode: event.keyCode,
                                             modifiers: Self.modifiers(from: flags),
                                             isComposing: hasMarkedText()) {
            pendingKeyEvent = event
            defer { pendingKeyEvent = nil }
            interpretKeyEvents([event])
            return
        }
        sendKey(event)
    }

    /// The key table: an event in, xterm's bytes out.
    private func sendKey(_ event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        // The mapping itself lives in NymbraInput, where it is asserted without
        // a window. This method is only the AppKit boundary.
        let bytes = Keyboard.bytes(
            keyCode: event.keyCode,
            characters: event.characters,
            charactersIgnoringModifiers: event.charactersIgnoringModifiers,
            modifiers: Self.modifiers(from: flags),
            applicationCursorKeys: screen.applicationCursorKeys
        )
        if !bytes.isEmpty { onInput?(bytes) }
    }

    private static func modifiers(from flags: NSEvent.ModifierFlags) -> Keyboard.Modifiers {
        var modifiers: Keyboard.Modifiers = []
        if flags.contains(.shift) { modifiers.insert(.shift) }
        if flags.contains(.control) { modifiers.insert(.control) }
        if flags.contains(.option) { modifiers.insert(.option) }
        if flags.contains(.command) { modifiers.insert(.command) }
        return modifiers
    }

    // MARK: - Scrollback

    /// Wheel and trackpad scrolling moves the viewport through scrollback rather
    /// than going to the program, which is what a user expects. Mouse reporting
    /// takes precedence over this once it lands.
    override func scrollWheel(with event: NSEvent) {
        // Mouse reporting takes precedence over scrollback scrolling: a program
        // that asked for mouse events gets scroll-up/down buttons instead.
        if screen.mouseMode != .off {
            // A trackpad sends many small deltas; a program gets one report a line.
            let reports = event.hasPreciseScrollingDeltas ? abs(wholeLines(scrolledBy: event)) : 1
            for _ in 0..<reports { sendMouseReport(for: event) }
            return
        }
        // The alternate screen has no history of its own: a full-screen program
        // owns the whole view, and showing the shell's scrollback above it would
        // mix two unrelated screens.
        guard !screen.scrollback.isEmpty, !screen.altScreenActive else { return }
        if event.hasPreciseScrollingDeltas {
            scroll(by: wholeLines(scrolledBy: event))
        } else {
            scroll(by: Int(event.scrollingDeltaY))
        }
    }

    /// The whole lines a precise delta completes; the rest is carried over.
    private func wholeLines(scrolledBy event: NSEvent) -> Int {
        scrollRemainder += event.scrollingDeltaY
        let lines = (scrollRemainder / cellHeight).rounded(.towardZero)
        scrollRemainder -= lines * cellHeight
        return Int(lines)
    }

    /// Move the viewport or the history under it, keeping the selection on the
    /// text it was made on: it is held in viewport rows.
    private func moveViewport(_ change: () -> Void) {
        let top = seenAppendedCount &- scrollOffset
        let snapshot = selectionSnapshot
        change()
        let moved = top &- (seenAppendedCount &- scrollOffset)
        if moved != 0 {
            if var shifted = selection {
                shifted.anchor.row += moved
                shifted.head.row += moved
                selection = shifted
            }
            dragAnchor?.row += moved
        }
        // Moving is not reselecting: compare with the text first selected.
        selectionSnapshot = snapshot
        dropStaleSelection()
    }

    /// Positive moves the viewport up into history, the direction a scroll-up
    /// gesture produces. Clamped by the model, so the oldest line is the floor.
    private func scroll(by lines: Int) {
        guard lines != 0 else { return }
        let updated = min(max(0, scrollOffset + lines), screen.scrollback.count)
        guard updated != scrollOffset else { return }
        moveViewport { scrollOffset = updated }
        needsDisplay = true
        flashScroller()
    }

    private func returnToLiveScreen() {
        guard scrollOffset != 0 else { return }
        moveViewport { scrollOffset = 0 }
        scrollRemainder = 0
        needsDisplay = true
        updateScroller()
    }

    /// The screen changed underneath the view: redraw, and keep a viewport that
    /// is up in history looking at the same lines.
    ///
    /// `scrollOffset` counts up from the live screen, so without this every line
    /// of new output would slide the history being read up by one. The shift is
    /// the number of lines appended since the last look — whether the history
    /// grew or, once full, dropped its oldest line to make room, the line being
    /// read moved by exactly that much.
    func screenDidUpdate() {
        moveViewport {
            let appended = screen.scrollback.appendedCount
            let moved = appended &- seenAppendedCount
            seenAppendedCount = appended
            scrollOffset = Screen.pinnedScrollOffset(scrollOffset, linesAppended: moved,
                                                     historyCount: screen.scrollback.count)
        }
        scheduleFindRefresh()
        // Mid-frame (DEC 2026): hold the last complete picture. A program that
        // never ends its frame is not allowed to freeze the view — after a short
        // wait the screen is drawn as it stands, which is what xterm and kitty do.
        if screen.synchronizedOutput {
            if syncTimeout == nil {
                syncTimeout = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: false) { [weak self] _ in
                    self?.syncTimeout = nil
                    self?.needsDisplay = true
                }
            }
            updateScroller()
            return
        }
        syncTimeout?.invalidate()
        syncTimeout = nil
        needsDisplay = true
        updateScroller()
    }

    /// A selection is a place in the viewport. Once other text is there, it
    /// would copy something the person never selected.
    private func dropStaleSelection() {
        // Mid-frame the text is half redrawn; the end of the frame checks again.
        guard selection != nil, !screen.synchronizedOutput,
              selectedText != selectionSnapshot else { return }
        selection = nil
        needsDisplay = true
    }

    // MARK: - Scroller

    /// Whether the scroller is in its short after-scroll flash.
    private var scrollerFlashing = false
    private var scrollerFlashTimer: Timer?

    /// Show the scroller for a moment, the way a system scroll view does after
    /// a scroll, so a person scrolling back to the bottom sees where they landed.
    private func flashScroller() {
        scrollerFlashing = true
        scrollerFlashTimer?.invalidate()
        scrollerFlashTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: false) { [weak self] _ in
            self?.scrollerFlashing = false
            self?.updateScroller()
        }
        updateScroller()
    }

    /// Whether the scrollbar should be on screen at all. See `scroller`.
    var scrollerIsVisible: Bool { !scroller.isHidden }

    /// The viewport's distance up into history, for the window tests.
    var currentScrollOffset: Int { scrollOffset }

    /// Refresh the scrollbar to match the current scrollback and viewport.
    /// Call whenever scrollOffset, rows, or scrollback changes.
    private func updateScroller() {
        let scrollbackCount = screen.scrollback.count
        let visible = scrollbackCount > 0
            && !screen.altScreenActive
            && (scrollOffset > 0 || scrollerFlashing)
        if scroller.isHidden == visible { scroller.isHidden = !visible }
        guard visible else { return }
        let total = Double(scrollbackCount + rows)
        scroller.knobProportion = total > 0 ? Double(rows) / total : 1.0
        // floatValue is a 0–1 fraction: 0 = oldest scrollback (top), 1 = live screen (bottom).
        scroller.floatValue = Float(1.0 - Double(scrollOffset) / Double(scrollbackCount))
    }

    @objc private func scrollerDidChange(_ sender: NSScroller) {
        let scrollbackCount = screen.scrollback.count
        guard scrollbackCount > 0 else { return }
        // A page is a screenful less one line, so the line at the edge stays in
        // view as context — what `less` and every scroll view do.
        let page = max(1, rows - 1)
        switch sender.hitPart {
        case .decrementPage:
            scroll(by: page)
        case .incrementPage:
            scroll(by: -page)
        case .knob, .knobSlot:
            let fraction = Double(sender.floatValue)
            let newOffset = Int(((1.0 - fraction) * Double(scrollbackCount)).rounded())
            scroll(by: min(max(0, newOffset), scrollbackCount) - scrollOffset)
            scrollRemainder = 0
        default:
            break
        }
    }

    @objc func copySelection(_ sender: Any?) {
        _ = copySelectionToPasteboard()
    }

    @objc func selectAllText(_ sender: Any?) {
        selectEverything()
    }

    /// Cmd+V and the menu's Paste.
    @objc func paste(_ sender: Any?) {
        pasteFromPasteboard()
    }

    // MARK: - Mouse reporting

    /// Convert an NSEvent into mouse-report bytes, or nil when the event is not
    /// a mouse report (or mouse reporting is off). The encoding is
    /// `Screen.mouseReport`.
    private func mouseReportBytes(for event: NSEvent) -> [UInt8]? {
        guard screen.mouseMode != .off else { return nil }

        let location = convert(event.locationInWindow, from: nil)
        guard let position = cellPosition(at: location) else { return nil }

        var button = 0
        var isRelease = false
        var isMotion = false
        switch event.type {
        case .leftMouseDown:      button = 0
        case .leftMouseUp:        button = 0; isRelease = true
        case .rightMouseDown:     button = 2
        case .rightMouseUp:       button = 2; isRelease = true
        case .otherMouseDown:     button = 1
        case .otherMouseUp:       button = 1; isRelease = true
        case .leftMouseDragged:   button = 0; isMotion = true
        case .rightMouseDragged:  button = 2; isMotion = true
        case .otherMouseDragged:  button = 1; isMotion = true
        case .mouseMoved:         button = 3; isMotion = true
        case .scrollWheel:        break
        default: return nil
        }
        let isScroll = event.type == .scrollWheel
        return Screen.mouseReport(
            mode: screen.mouseMode, encoding: screen.mouseEncoding,
            button: button, col: position.col, row: position.row,
            shift: event.modifierFlags.contains(.shift),
            option: event.modifierFlags.contains(.option),
            control: event.modifierFlags.contains(.control),
            isMotion: isMotion, isRelease: isRelease,
            isScrollWheel: isScroll, scrollDeltaY: isScroll ? Double(event.scrollingDeltaY) : 0)
    }

    /// Send a mouse report to the PTY if mouse reporting is enabled.
    /// `isMotion` suppresses the report in `.click` mode, which has no motion.
    private func sendMouseReport(for event: NSEvent) {
        guard let bytes = mouseReportBytes(for: event) else { return }
        onInput?(bytes)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero,
                                       options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect],
                                       owner: self))
    }

    override func mouseMoved(with event: NSEvent) {
        // Mode 1003 (any-event tracking) reports motion without a button. The
        // other modes ignore a bare move.
        guard screen.mouseMode == .motion,
              let cell = cellPosition(at: convert(event.locationInWindow, from: nil)),
              cell != lastMotionCell else { return }
        lastMotionCell = cell
        sendMouseReport(for: event)
    }

    // MARK: - Selection

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        // Told, not asked: the window decides which pane has the keyboard, and it
        // is the one that has to draw the change.
        onFocus?()
        // Even when a program has the mouse: it could never be told about ⌘.
        if event.modifierFlags.contains(.command),
           let cell = cellPosition(at: convert(event.locationInWindow, from: nil)),
           let link = screen.link(row: cell.row, col: cell.col, scrollOffset: scrollOffset) {
            pressWasReported = false
            dragAnchor = nil
            onOpenLink(link)
            return
        }
        // Mouse reporting takes precedence over selection: when a program has
        // asked for mouse events, they go to the PTY, not to the highlight.
        // Shift is the person's way past it.
        pressWasReported = screen.mouseMode != .off && !event.modifierFlags.contains(.shift)
        if pressWasReported {
            sendMouseReport(for: event)
            return
        }
        let point = convert(event.locationInWindow, from: nil)
        guard let position = cellPosition(at: point) else { return }

        if event.clickCount == 2 {
            selection = Selection.word(in: screen, row: position.row, col: position.col,
                                       scrollOffset: scrollOffset)
            dragAnchor = nil
        } else if event.clickCount >= 3 {
            selection = Selection.line(in: screen, row: position.row, scrollOffset: scrollOffset)
            dragAnchor = nil
        } else if event.modifierFlags.contains(.shift), let existing = selection {
            // Shift-click extends what is already selected rather than starting
            // again.
            selection = Selection(anchor: existing.anchor, head: position)
            dragAnchor = nil
        } else {
            selection = nil
            dragAnchor = position
        }
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        // A drag after a double-click keeps the word selected; only a plain drag
        // starts a new selection. Mouse reporting takes precedence.
        if pressWasReported {
            sendMouseReport(for: event)
            return
        }
        guard let anchor = dragAnchor else { return }
        let point = convert(event.locationInWindow, from: nil)
        guard let position = cellPosition(at: point) else { return }
        selection = Selection(anchor: anchor, head: position)
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        // Mouse reporting takes precedence over selection.
        if pressWasReported {
            sendMouseReport(for: event)
            return
        }
        dragAnchor = nil
    }

    override func rightMouseDown(with event: NSEvent) {
        if screen.mouseMode != .off {
            sendMouseReport(for: event)
            return
        }
        // A right-click that no program claimed belongs to the person: show the
        // clipboard menu rather than swallowing the click.
        if let menu = self.menu(for: event) {
            NSMenu.popUpContextMenu(menu, with: event, for: self)
        }
    }

    override func rightMouseUp(with event: NSEvent) {
        if screen.mouseMode != .off {
            sendMouseReport(for: event)
            return
        }
    }

    override func rightMouseDragged(with event: NSEvent) {
        if screen.mouseMode != .off {
            sendMouseReport(for: event)
            return
        }
    }

    override func otherMouseDown(with event: NSEvent) {
        if screen.mouseMode != .off {
            sendMouseReport(for: event)
            return
        }
    }

    override func otherMouseUp(with event: NSEvent) {
        if screen.mouseMode != .off {
            sendMouseReport(for: event)
            return
        }
    }

    override func otherMouseDragged(with event: NSEvent) {
        if screen.mouseMode != .off {
            sendMouseReport(for: event)
            return
        }
    }

    /// The cell under a point, in viewport coordinates. Points outside the grid
    /// clamp to the nearest cell, so dragging off the edge selects to the edge
    /// rather than stopping dead.
    private func cellPosition(at point: CGPoint) -> Selection.Position? {
        let relative = bounds.height - paddingY - point.y
        let row = Int((relative / cellHeight).rounded(.up)) - 1
        let col = Int((point.x - paddingX) / cellWidth)
        return Selection.Position(row: min(max(row, 0), max(0, rows - 1)),
                                  col: min(max(col, 0), max(0, cols - 1)))
    }

    // MARK: - Clipboard

    /// The selected text, or nothing. For copying, and for the proofs.
    var selectedText: String { selection?.text(in: screen, scrollOffset: scrollOffset) ?? "" }

    /// Copy the selection. Returns whether anything was copied, so the caller can
    /// tell "nothing selected" from "copied".
    @discardableResult
    func copySelectionToPasteboard() -> Bool {
        let text = selectedText
        guard !text.isEmpty else { return false }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        return true
    }

    /// Paste, wrapped in the bracketed-paste guards when the program asked for
    /// them, so a paste is not read as typing. Newlines become carriage returns,
    /// which is what a line editor expects from a paste.
    override func menu(for event: NSEvent) -> NSMenu? {
        // A program that asked for the mouse keeps right-click for itself. When
        // nobody asked, the click belongs to the person, and a small menu is the
        // least a terminal can offer.
        guard screen.mouseMode == .off else { return nil }
        let menu = NSMenu()
        let copyItem = NSMenuItem(title: "Copy", action: #selector(copySelection(_:)), keyEquivalent: "")
        copyItem.target = self
        copyItem.isEnabled = selection != nil
        menu.addItem(copyItem)
        let pasteItem = NSMenuItem(title: "Paste", action: #selector(paste(_:)), keyEquivalent: "")
        pasteItem.target = self
        menu.addItem(pasteItem)
        let selectAllItem = NSMenuItem(title: "Select All", action: #selector(selectAllText(_:)), keyEquivalent: "")
        selectAllItem.target = self
        menu.addItem(selectAllItem)
        let controller = (NSApp.delegate as? AppDelegate)?.controller
        if let controller {
            let clearItem = NSMenuItem(title: "Clear", action: #selector(AppController.clearBuffer(_:)), keyEquivalent: "")
            clearItem.target = controller
            menu.addItem(clearItem)
            menu.addItem(NSMenuItem.separator())
            let newTabItem = NSMenuItem(title: "New Tab", action: #selector(AppController.newTab(_:)), keyEquivalent: "")
            newTabItem.target = controller
            menu.addItem(newTabItem)
            let splitRightItem = NSMenuItem(title: "Split Right", action: #selector(AppController.splitRight(_:)), keyEquivalent: "")
            splitRightItem.target = controller
            menu.addItem(splitRightItem)
            let splitDownItem = NSMenuItem(title: "Split Down", action: #selector(AppController.splitDown(_:)), keyEquivalent: "")
            splitDownItem.target = controller
            menu.addItem(splitDownItem)
        }
        return menu
    }

    func pasteFromPasteboard() {
        guard let text = NSPasteboard.general.string(forType: .string) else { return }
        if let preview = screen.pastePreview(text),  // asks even when bracketed, to show what is coming
           !confirm(what: "Paste text with line breaks?", detail: preview, action: "Paste") { return }
        onInput?(screen.pasteBytes(text))
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { .copy }

    /// Files dropped here are typed as paths, to the pane they were dropped on.
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        insertFiles(from: sender.draggingPasteboard)
    }

    func insertFiles(from pasteboard: NSPasteboard) -> Bool {
        let urls = pasteboard.readObjects(
            forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        guard let words = Screen.shellWords(urls.map(\.path)) else {
            NSSound.beep()
            return false
        }
        window?.makeFirstResponder(self)
        onFocus?()
        insertCommand(words)
        return true
    }

    /// Type a line from the command history at the prompt, without running it.
    func insertCommand(_ command: String) {
        guard let text = CommandTimeline.insertable(command, bracketed: screen.bracketedPaste) else {
            NSSound.beep()
            return
        }
        returnToLiveScreen()
        onInput?(screen.pasteBytes(text))
    }

    func selectEverything() {
        guard scrollOffset == 0 else {
            // Selecting while scrolled back would select history the user cannot
            // see the end of, so return to the live screen first.
            returnToLiveScreen()
            return
        }
        selection = Selection.all(of: screen)
        needsDisplay = true
    }

    /// Clear the screen and the saved lines, keeping the line being typed.
    func clearBuffer() {
        selection = nil
        screen.clearBuffer()
        returnToLiveScreen()
        refreshFind()
        needsDisplay = true
    }

    // MARK: - Find

    /// State for the find overlay.
    private struct FindState {
        var query: String = ""
        var options = FindOptions.standard
        var matches: [FindMatch] = []
        var currentIndex: Int = -1
        /// The query was a regular expression that did not compile. Kept apart
        /// from "no matches", because they are two different things to be told.
        var invalidPattern = false
    }

    private var findState: FindState?
    private var findRefresh: Timer?
    private var findCost: TimeInterval = 0
    /// The matches were looked for again, so their count may have changed.
    var onFindRefresh: (() -> Void)?
    var findHasMatches: Bool { findState?.matches.isEmpty == false }
    var findStatus: String {
        guard let state = findState, !state.query.isEmpty else { return "0 matches" }
        if state.invalidPattern { return "Invalid regex" }
        guard !state.matches.isEmpty else { return "No matches" }
        return "\(state.currentIndex + 1) of \(state.matches.count)"
    }

    /// Open the find overlay with the given query (empty to start fresh).
    func startFind(query: String = "", options: FindOptions = .standard) {
        findState = FindState(query: query, options: options)
        findAll()
        needsDisplay = true
    }

    func updateFind(query: String, options: FindOptions) {
        startFind(query: query, options: options)
    }

    func endFind() {
        findState = nil
        needsDisplay = true
    }

    func findNext() {
        guard var state = findState, !state.matches.isEmpty else { return }
        state.currentIndex = (state.currentIndex + 1) % state.matches.count
        findState = state
        scrollToMatch(state.matches[state.currentIndex])
    }

    func findPrevious() {
        guard var state = findState, !state.matches.isEmpty else { return }
        state.currentIndex = (state.currentIndex - 1 + state.matches.count) % state.matches.count
        findState = state
        scrollToMatch(state.matches[state.currentIndex])
    }

    /// Output moves and changes the matched text. At most one search per
    /// interval, so a flood cannot postpone it for ever or run it per chunk.
    private func scheduleFindRefresh() {
        guard findState?.query.isEmpty == false, findRefresh == nil else { return }
        // A search of a huge history takes seconds: leave nine tenths of the time free.
        findRefresh = Timer.scheduledTimer(withTimeInterval: max(0.2, 10 * findCost),
                                           repeats: false) { [weak self] _ in
            self?.findRefresh = nil
            self?.refreshFind()
        }
    }

    private func refreshFind() {
        guard findState != nil else { return }
        findAll(keepingPlace: true)
        needsDisplay = true
        onFindRefresh?()
    }

    /// `keepingPlace` leaves the viewport and the current match where they are.
    private func findAll(keepingPlace: Bool = false) {
        guard var state = findState else { return }
        // The matching itself is the model's, so it is asserted there: what this
        // method owns is turning a result into what the overlay draws and which
        // match is current.
        let started = Date()
        let result = Find.matches(in: screen, query: state.query, options: state.options)
        findCost = -started.timeIntervalSinceNow
        switch result {
        case .invalidPattern:
            state.matches = []
            state.invalidPattern = true
            state.currentIndex = -1
        case .matches(let matches):
            state.matches = matches
            state.invalidPattern = false
            let wanted = keepingPlace ? max(state.currentIndex, 0) : 0
            state.currentIndex = min(wanted, matches.count - 1)
        }
        findState = state
        if !keepingPlace, state.currentIndex >= 0 {
            scrollToMatch(state.matches[state.currentIndex])
        }
    }

    private func scrollToMatch(_ match: FindMatch) {
        let history = screen.scrollback.count
        // `match.row` is absolute (history first), and `scrollOffset` counts up
        // from the live screen, so convert: put the match in the middle of the
        // viewport where there is room, then clamp to what exists.
        let firstRow = match.row - rows / 2
        let offset = max(0, min(history - firstRow, history))
        guard offset != scrollOffset else { return }
        moveViewport { scrollOffset = offset }
        scrollRemainder = 0
        needsDisplay = true
        flashScroller()
    }

    override func doCommand(by selector: Selector) {
        // The input method passed on a key it had no text for. Send it as the
        // key it was, rather than beeping: the key table knows what it means.
        if let event = pendingKeyEvent {
            sendKey(event)
            return
        }
        // Swallow the system beep for keys we do not handle.
        if selector == #selector(NSResponder.insertNewline(_:)) { return }
        super.doCommand(by: selector)
    }
}

// MARK: - Input methods

extension TermView: NSTextInputClient {

    /// Committed text: send it to the program.
    func insertText(_ string: Any, replacementRange: NSRange) {
        let text = (string as? NSAttributedString)?.string ?? (string as? String) ?? ""
        let hadMarked = !markedText.isEmpty
        markedText = ""
        markedSelection = NSRange(location: 0, length: 0)
        if hadMarked { needsDisplay = true }
        guard !text.isEmpty else { return }
        // A plain key that the input method handed straight back is sent through
        // the key table, so its encoding is exactly what it was before input
        // methods were involved. Composed text is sent as the text it is.
        if !hadMarked, let event = pendingKeyEvent, event.characters == text {
            sendKey(event)
            return
        }
        onInput?(Array(text.utf8))
    }

    func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        markedText = (string as? NSAttributedString)?.string ?? (string as? String) ?? ""
        markedSelection = selectedRange
        needsDisplay = true
    }

    func unmarkText() {
        guard !markedText.isEmpty else { return }
        markedText = ""
        needsDisplay = true
    }

    func hasMarkedText() -> Bool { !markedText.isEmpty }

    func markedRange() -> NSRange {
        markedText.isEmpty
            ? NSRange(location: NSNotFound, length: 0)
            : NSRange(location: 0, length: (markedText as NSString).length)
    }

    func selectedRange() -> NSRange {
        markedText.isEmpty ? NSRange(location: 0, length: 0) : markedSelection
    }

    func validAttributesForMarkedText() -> [NSAttributedString.Key] { [] }

    func attributedSubstring(forProposedRange range: NSRange,
                             actualRange: NSRangePointer?) -> NSAttributedString? { nil }

    func characterIndex(for point: NSPoint) -> Int { NSNotFound }

    /// Where the cursor is on screen, so the candidate window and the accent
    /// picker open beside the text rather than in a corner of the display.
    func firstRect(forCharacterRange range: NSRange, actualRange: NSRangePointer?) -> NSRect {
        let cursor = screen.cursor
        let origin = cellOrigin(col: cursor.col, row: cursor.row)
        let rect = NSRect(x: origin.x, y: origin.y, width: cellWidth, height: cellHeight)
        guard let window else { return rect }
        return window.convertToScreen(convert(rect, to: nil))
    }

    /// The composition, drawn over the cursor's cell onward: on the terminal's
    /// own background, in its own ink, underlined the way the system marks
    /// unfinished text.
    fileprivate func drawMarkedText(_ ctx: CGContext) {
        let cursor = screen.cursor
        let origin = cellOrigin(col: cursor.col, row: cursor.row)
        let line = CTLineCreateWithAttributedString(NSAttributedString(
            string: markedText,
            attributes: [
                .init(kCTFontAttributeName as String): font,
                .init(kCTForegroundColorAttributeName as String): theme.foreground,
            ]
        ))
        let width = max(cellWidth, ceil(CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))))
        ctx.setFillColor(theme.background)
        ctx.fill(CGRect(x: origin.x, y: origin.y, width: width, height: cellHeight))
        ctx.textPosition = CGPoint(x: origin.x, y: baseline(row: cursor.row))
        CTLineDraw(line, ctx)
        ctx.setFillColor(theme.foreground)
        ctx.fill(CGRect(x: origin.x, y: origin.y + 1, width: width, height: 1))
        // A thin bar where the input method's insertion point is.
        let caret = CTLineGetOffsetForStringIndex(line, markedSelection.location, nil)
        ctx.setFillColor(theme.cursor)
        ctx.fill(CGRect(x: origin.x + caret, y: origin.y, width: 2, height: cellHeight))
    }
}

/// The pane's scrollbar. A wheel over it scrolls the terminal, which owns the
/// viewport, rather than the scroller on its own.
private final class TerminalScroller: NSScroller {
    override func scrollWheel(with event: NSEvent) {
        superview?.scrollWheel(with: event)
    }
}
