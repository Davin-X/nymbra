import AppKit
import Foundation
import NymbraCore
import NymbraInput

// Headless proofs of windows, splits, tabs and the mouse.
//
// CI cannot look at a window, so correctness is demonstrated by driving the
// emulator with real bytes and printing what the screen model made of them.
// Dispatched from `main.swift` by command-line flag.

/// Close a window and get a working one back.
///
/// This is the one thing a person does without thinking, and it was completely
/// broken: the red button ended the shell, the application stayed alive with no
/// window, and a Dock click did nothing — the only way back to a terminal was to
/// quit and start again. A dead end is easy to fix and just as easy to break
/// again, so the whole round trip is asserted here rather than checked by hand.
///
/// It is a window-lifecycle question, so it needs AppKit. It is still headless:
/// nothing is shown, and the answer is one printed line.
func runWindowTest(configuration: Configuration) -> Bool { // swiftlint:disable:this function_body_length
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.prohibited)

    // Closing is not the part worth testing; getting a *live* shell back is. The
    // dialogue that guards a running command is switched off for the test,
    // because a modal question in a headless process is a hang, not a failure.
    var quiet = configuration
    quiet.behaviour.confirmBeforeClosingRunningSession = false

    let controller = AppController(configuration: quiet)
    guard let first = controller.makeWindow() else {
        print("window-test\tFAIL: no window could be made")
        return false
    }

    // The red button, as far as the application is concerned.
    first.window.performClose(nil)
    guard first.isClosed else {
        print("window-test\tFAIL: closing the window did not record it as closed")
        return false
    }

    // A Dock click, or `open` on the bundle.
    guard let second = controller.reopenWindow(), second !== first else {
        print("window-test\tFAIL: reopening produced no new window")
        return false
    }

    // The shell in the new window has to be a live process, not a corpse with a
    // prompt already drawn on it. `$((6*7))` only exists as 42 if it ran.
    let shell = second.panes[second.focusedPane]!.terminal
    shell.send("echo NYMBRA_REOPEN_$((6*7))\n")
    let deadline = Date().addingTimeInterval(5)
    var screen = ""
    while Date() < deadline {
        // The screen is only ever touched on the main queue, so the run loop has
        // to turn for the output to arrive.
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        screen = shell.screen.dump()
        if screen.contains("NYMBRA_REOPEN_42") { break }
    }

    let ran = screen.contains("NYMBRA_REOPEN_42")
    let alive = kill(shell.pid, 0) == 0

    // A floor under the window. Without one the window shrinks to nothing, the
    // shell is told it has one column, and every line it prints arrives wrapped
    // into a strip one character wide — not a small window, a broken one.
    //
    // The clamp itself is AppKit's, for the user's drag; `setContentSize` walks
    // straight past it, so asking the window to be small proves nothing. What can
    // be checked is that the floor it declares is a *usable grid*: the view is
    // shown exactly that size and asked what grid it would report. A number in a
    // window property is not a promise; a grid is.
    let declared = second.window.contentMinSize
    let view = second.focusedView!
    let saved = view.frame.size
    view.setFrameSize(declared)
    let floorGrid = view.grid
    view.setFrameSize(saved)
    let hasFloor = declared.width > 0 && declared.height > 0
        && floorGrid.rows >= 10 && floorGrid.cols >= 30

    let cancelKept = cancellingPaneCloseDoesNothing(configuration: configuration)
    let pasteKept = cancellingPasteSendsNothing(configuration: quiet)
    let quitAsks = quittingAsksOnce(configuration: configuration)
    let exitFocus = exitingPaneLeavesFocusAlone(configuration: quiet)

    let quitSaves = quittingSavesTheLastChange(configuration: quiet)

    let noticeFits = updateNoticeFitsNarrowWindow(second)

    print("window-test\tclosed=\(first.isClosed) reopened=\(second !== first) "
          + "shellAlive=\(alive) ranCommand=\(ran) minSize=\(flag(hasFloor)) cancelKept=\(flag(cancelKept)) "
          + "quitAsks=\(flag(quitAsks)) exitFocus=\(flag(exitFocus)) quitSaves=\(flag(quitSaves)) "
          + "noticeFits=\(flag(noticeFits)) pasteKept=\(flag(pasteKept)) "
          + "floor=\(Int(declared.width))x\(Int(declared.height)) grid=\(floorGrid.cols)x\(floorGrid.rows)")

    for pane in first.panes.values { pane.terminal.terminate() }
    for pane in second.panes.values { pane.terminal.terminate() }
    return ran && alive && hasFloor && cancelKept && quitAsks && exitFocus && quitSaves && noticeFits && pasteKept
}

/// The update notice with a long path and command, at the narrowest window.
private func updateNoticeFitsNarrowWindow(_ window: TerminalWindow) -> Bool {
    let width = window.window.contentMinSize.width
    window.window.setContentSize(NSSize(width: width, height: window.window.contentMinSize.height))
    let bar = window.pathBar
    bar.showUpdate("9.9.9")
    bar.update(path: "/tmp", crumbs: ["~", "development", "a-rather-long-project-name", "Sources"],
               status: .running("terraform-provider"), shell: "zsh", paletteShortcut: "⇧⌘P")
    bar.layoutSubtreeIfNeeded()
    let frames = bar.subviews.filter { !$0.isHidden && $0.frame.height > 1 }
        .map(\.frame).sorted { $0.minX < $1.minX }
    let apart = zip(frames, frames.dropFirst()).allSatisfy { $0.maxX <= $1.minX + 0.5 }
    let path = bar.subviews.compactMap { $0 as? NSButton }.map(\.frame.width).first ?? 0
    return apart && path >= 80 && bar.frame.width <= width && (frames.last?.maxX ?? 0) <= width
}

/// A setting changed just before quitting is still waiting out its debounce.
private func quittingSavesTheLastChange(configuration: Configuration) -> Bool {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("nymbra-quit-\(UUID().uuidString)/config.json")
    let previous = ProcessInfo.processInfo.environment["NYMBRA_CONFIG"]
    setenv("NYMBRA_CONFIG", url.path, 1)
    defer {
        if let previous { setenv("NYMBRA_CONFIG", previous, 1) } else { unsetenv("NYMBRA_CONFIG") }
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
    }
    var changed = configuration
    changed.appearance.fontSize = 21
    let controller = AppController(configuration: configuration)
    controller.apply(changed)
    let delegate: NSApplicationDelegate = AppDelegate(controller: controller)
    delegate.applicationWillTerminate?(Notification(name: NSApplication.willTerminateNotification))
    return Configuration.load(from: url).configuration.appearance.fontSize == 21
}

/// ⌘W in a split with a command running, answered Cancel: one question about the
/// pane, and nothing after it. With one idle pane left it closes the tab while
/// there are others, and the window when it is the last.
private func cancellingPaneCloseDoesNothing(configuration: Configuration) -> Bool {
    var asking = configuration
    asking.behaviour.confirmBeforeClosingRunningSession = true

    var questions: [String] = []
    confirmAnswer = { questions.append($0); return false }
    defer { confirmAnswer = nil }

    let controller = AppController(configuration: asking)
    guard let window = controller.makeWindow(), window.split(.sideBySide) else { return false }
    defer { for pane in window.panes.values { pane.terminal.terminate() } }

    guard startSleep(window.panes[window.focusedPane]!.terminal) else { return false }

    controller.closePane(nil)
    let kept = questions == ["Close this pane?"] && window.layout.count == 2 && !window.isClosed

    // Accept this one, leaving a single idle pane.
    confirmAnswer = { _ in true }
    controller.closePane(nil)
    guard window.layout.count == 1, !window.isClosed else { return false }
    // The remaining shells may still be starting; nothing is in front, so no question.
    guard window.newTab() else { return false }
    controller.closePane(nil)
    guard window.tabCount == 1, !window.isClosed else { return false }
    controller.closePane(nil)
    return kept && window.isClosed
}

private func pump(until condition: () -> Bool) -> Bool {
    let deadline = Date().addingTimeInterval(10)
    while !condition() && Date() < deadline {
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    }
    return condition()
}

private func startSleep(_ terminal: Terminal) -> Bool {
    terminal.send("sleep 30\n")
    return pump { terminal.hasForegroundJob }
}

/// A paste with a line break, answered Cancel, sends nothing; answered Paste, it goes.
private func cancellingPasteSendsNothing(configuration: Configuration) -> Bool {
    var questions: [String] = []
    confirmAnswer = { questions.append($0); return false }
    defer { confirmAnswer = nil }

    let controller = AppController(configuration: configuration)
    guard let window = controller.makeWindow(), let view = window.focusedView else { return false }
    defer { for pane in window.panes.values { pane.terminal.terminate() } }

    let clipboard = NSPasteboard.general.string(forType: .string)
    defer {
        NSPasteboard.general.clearContents()
        if let clipboard { NSPasteboard.general.setString(clipboard, forType: .string) }
    }
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString("echo one\necho two", forType: .string)

    var sent: [UInt8] = []
    view.onInput = { sent += $0 }
    view.pasteFromPasteboard()
    let cancelled = sent.isEmpty && questions.count == 1
    confirmAnswer = { _ in true }
    view.pasteFromPasteboard()
    return cancelled && !sent.isEmpty
}

/// ⌘Q with a command running only in a background tab of the older of two windows:
/// it is still found, asked about once, and Cancel keeps the application. Nothing
/// running, or the setting off, asks nothing.
private func quittingAsksOnce(configuration: Configuration) -> Bool {
    var asking = configuration
    asking.behaviour.confirmBeforeClosingRunningSession = true
    var quiet = configuration
    quiet.behaviour.confirmBeforeClosingRunningSession = false

    var questions: [String] = []
    var answer = false
    confirmAnswer = { questions.append($0); return answer }
    defer { confirmAnswer = nil }

    var shells: [Terminal] = []
    defer { for shell in shells { shell.terminate() } }

    // Asked through the protocol, which is how AppKit asks.
    func quit(_ controller: AppController) -> NSApplication.TerminateReply? {
        let delegate: NSApplicationDelegate = AppDelegate(controller: controller)
        return delegate.applicationShouldTerminate?(NSApp)
    }

    let controller = AppController(configuration: asking)
    guard let first = controller.makeWindow(), let second = controller.makeWindow() else { return false }
    shells = [first, second].map { $0.panes[$0.focusedPane]!.terminal }
    let idle = quit(controller) == .terminateNow && questions.isEmpty

    guard startSleep(shells[0]), first.newTab() else { return false }
    shells.append(first.panes[first.focusedPane]!.terminal)
    let cancelled = quit(controller) == .terminateCancel && questions == ["Quit Nymbra?"]
        && !first.isClosed && !second.isClosed
    answer = true
    questions = []
    let accepted = quit(controller) == .terminateNow && questions == ["Quit Nymbra?"]

    let silent = AppController(configuration: quiet)
    guard let third = silent.makeWindow() else { return false }
    shells.append(third.panes[third.focusedPane]!.terminal)
    guard startSleep(shells[3]) else { return false }
    questions = []
    let off = quit(silent) == .terminateNow && questions.isEmpty

    return idle && cancelled && accepted && off
}

/// A shell that exits in a pane nobody is typing into must not move the keyboard,
/// in the front tab or from a tab in the back.
private func exitingPaneLeavesFocusAlone(configuration: Configuration) -> Bool {
    let controller = AppController(configuration: configuration)
    guard let window = controller.makeWindow(),
          window.split(.sideBySide), window.split(.stacked) else { return false }
    let tab = window.focusedTab
    var shells = window.panes.values.map(\.terminal)
    defer { for shell in shells { shell.terminate() } }

    func typingInto(_ pane: PaneID) -> Bool {
        window.focusedPane == pane && window.window.firstResponder === window.panes[pane]?.view
    }

    // Three panes, so the exited one's neighbour is not the focused one.
    let ids = window.layout.panes
    window.focus(ids[0])
    window.panes[ids[1]]!.terminal.send("exit\n")
    guard pump(until: { window.layout.count == 2 }) else { return false }
    let front = typingInto(ids[0])

    // The focused pane of a tab in the back exits.
    window.focus(ids[2])
    let leaving = window.panes[ids[2]]!.terminal
    guard window.newTab() else { return false }
    shells.append(window.panes[window.focusedPane]!.terminal)
    let typing = window.focusedPane
    let view = window.focusedView
    leaving.send("exit\n")
    guard pump(until: { window.panes(in: tab).count == 1 }) else { return false }
    let back = window.focusedPane == typing && window.window.firstResponder === view
    window.selectTab(tab)
    let returned = typingInto(ids[0])

    if !(front && back && returned) {
        print("window-test\texit focus: front=\(front) back=\(back) returned=\(returned)")
    }
    return front && back && returned
}

/// Four panes, four shells, and nothing shared between them.
///
/// This is the milestone's acceptance criterion, asserted headlessly. Every part
/// of it is invisible on screen: a pane drawn at the window's size looks correct
/// until its output wraps, two panes sharing a screen model look correct until
/// both print at once, and a pane closed without handing its space back leaves a
/// seam nobody notices.
///
/// The shells are real, and each is asked a question whose answer can only be in
/// its own pane.
func runSplitTest(configuration: Configuration) -> Bool { // swiftlint:disable:this function_body_length
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.prohibited)

    // The same reasoning as `--window-test`: a modal question in a headless
    // process is a hang, not a failure.
    var quiet = configuration
    quiet.behaviour.confirmBeforeClosingRunningSession = false

    let window: TerminalWindow
    do {
        window = try TerminalWindow(configuration: quiet)
    } catch {
        print("split-test\tFAIL: no window: \(error)")
        return false
    }
    window.onSpawnFailure = { error in print("split-test\tspawn failed: \(error)") }

    let containerSize = (width: Double(window.container.bounds.width),
                         height: Double(window.container.bounds.height))

    // What one pane of this window is told before there are four of them: the
    // size every pane's size has to be smaller than, or the shells are being told
    // about the window and not about their own quarters.
    let firstID = window.focusedPane
    let wholeWindowGrid = window.panes[firstID]!.view.grid

    // The shape `PaneLayoutSuite` asserts in arithmetic: side by side, then each
    // half stacked. Split the focused pane each time, which is what ⌘D does.
    guard window.split(.sideBySide), window.split(.stacked) else {
        print("split-test\tFAIL: a split did not happen")
        return false
    }
    window.focus(firstID)
    guard window.split(.stacked) else {
        print("split-test\tFAIL: the fourth pane did not happen")
        return false
    }

    let ids = window.layout.panes
    guard ids.count == 4 else {
        print("split-test\tFAIL: expected four panes, found \(ids.count)")
        return false
    }

    // 1. The views are where the layout says they are, and every shell is told the
    //    size of its own pane.
    let placed = Dictionary(uniqueKeysWithValues:
        window.container.placedPanes.map { ($0.pane, $0.frame) })
    var placedExactly = true
    for id in ids {
        guard let pane = window.panes[id], let frame = placed[id] else {
            placedExactly = false
            continue
        }
        let expected = NSRect(x: frame.x, y: frame.y, width: frame.width, height: frame.height)
        if pane.view.frame != expected { placedExactly = false }
    }

    let grids = ids.map { window.panes[$0]!.view.grid }
    let quarterSized = grids.allSatisfy {
        $0.cols < wholeWindowGrid.cols && $0.rows < wholeWindowGrid.rows
    }
    let sameGrid = grids.dropFirst().allSatisfy { $0 == grids[0] }

    // 2. Four shells, four screen models. Each is asked to print a marker only it
    //    can produce, and each may show its own and nobody else's.
    for (index, id) in ids.enumerated() {
        window.panes[id]!.terminal.send("echo NYMBRA_PANE_\(index)_OK\n")
    }

    func ownMarkerOnly() -> Bool {
        ids.enumerated().allSatisfy { index, id in
            let dump = window.panes[id]!.terminal.screen.dump()
            // A line of its own: the typed command holds the marker before it has run.
            guard dump.split(separator: "\n").contains(where: {
                $0.trimmingCharacters(in: .whitespaces) == "NYMBRA_PANE_\(index)_OK"
            }) else { return false }
            return !ids.enumerated().contains { other, _ in
                other != index && dump.contains("NYMBRA_PANE_\(other)_OK")
            }
        }
    }

    // 3. One pane runs a program, and only that pane knows it: job control is per
    //    terminal, which a shared one could not be.
    let busy = ids[3]
    let idle = ids[0]
    window.panes[busy]!.terminal.send("sleep 30\n")

    let deadline = Date().addingTimeInterval(10)
    var independent = false
    var jobIsolated = false
    while Date() < deadline {
        // The screen is only ever touched on the main queue, so the run loop has
        // to turn for any of this to arrive.
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        independent = ownMarkerOnly()
        jobIsolated = window.panes[busy]!.terminal.hasForegroundJob
            && !window.panes[idle]!.terminal.hasForegroundJob
        if independent && jobIsolated { break }
    }
    window.panes[busy]!.terminal.send([0x03])  // Ctrl+C, so nothing is left running

    // 4. A divider drag reaches the shells: a pane that changed width is a pane
    //    whose shell was told about it.
    let left = ids[0]
    let right = ids[2]
    var dragReachedTheShells = false
    if let divider = window.layout.divider(nearX: containerSize.width / 2, y: 40,
                                           in: containerSize) {
        let leftBefore = window.panes[left]!.view.grid.cols
        let rightBefore = window.panes[right]!.view.grid.cols
        window.moveDivider(divider, to: 200)
        let leftAfter = window.panes[left]!.view.grid.cols
        let rightAfter = window.panes[right]!.view.grid.cols
        dragReachedTheShells = leftAfter < leftBefore && rightAfter > rightBefore
    }

    // 5. Closing one pane leaves the others exactly as they were: the same
    //    shells, still holding their own output. A window that lost a pane must
    //    not have disturbed the sessions in it.
    let closing = ids[3]
    let sibling = ids[2]
    let survivors = ids.filter { $0 != closing }
    let pidsBefore = survivors.map { window.panes[$0]!.terminal.pid }
    let siblingHeightBefore = window.panes[sibling]!.view.frame.height

    window.focus(closing)
    let closed = window.close(closing)

    let remaining = window.layout.panes
    let closedIndependently = closed && remaining.count == 3 && !remaining.contains(closing)
    let sameShells = remaining.map { window.panes[$0]!.terminal.pid } == pidsBefore
    let spaceReturned = window.panes[sibling]!.view.frame.height > siblingHeightBefore
    let markersHeld = ids.enumerated().allSatisfy { index, id in
        !remaining.contains(id)
            || window.panes[id]!.terminal.screen.dump().contains("NYMBRA_PANE_\(index)_OK")
    }

    print("split-test\tpanes=\(ids.count) placed=\(placedExactly ? 1 : 0) "
          + "quarterGrids=\(quarterSized && sameGrid ? 1 : 0) "
          + "independent=\(independent ? 1 : 0) jobControl=\(jobIsolated ? 1 : 0) "
          + "divider=\(dragReachedTheShells ? 1 : 0) closed=\(remaining.count) "
          + "sameShells=\(sameShells ? 1 : 0) spaceReturned=\(spaceReturned ? 1 : 0) "
          + "markersHeld=\(markersHeld ? 1 : 0)")

    // Left to the process exiting, but terminated explicitly so a failure below
    // does not leave four shells behind on a test runner.
    for pane in window.panes.values { pane.terminal.terminate() }
    return placedExactly && quarterSized && sameGrid && independent && jobIsolated
        && dragReachedTheShells && closedIndependently && sameShells && spaceReturned
        && markersHeld
}

/// Tabs, the way they are actually used: a strip that is there to be seen and
/// clicked, a `+` that makes a tab, and a shell in each that no other tab can
/// disturb.
///
/// Nothing here is visible from outside the process, which is the point. A tab
/// strip that draws nothing is indistinguishable from no tabs at all until ⌘T is
/// pressed; a "new tab" that merely swaps the view reads as the window reloading;
/// and a title that belongs to whichever tab printed last is wrong in a way that
/// no screenshot of the front tab will ever show. Three shells really run.
func runTabsTest(configuration: Configuration) -> Bool { // swiftlint:disable:this function_body_length
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.prohibited)

    // The dialogue that guards a running command is switched off: a modal question
    // in a headless process is a hang, not a failure.
    var quiet = configuration
    quiet.behaviour.confirmBeforeClosingRunningSession = false

    let window: TerminalWindow
    do {
        window = try TerminalWindow(configuration: quiet)
    } catch {
        print("tabs-test\tFAIL: no window: \(error)")
        return false
    }
    window.onSpawnFailure = { error in print("tabs-test\tspawn failed: \(error)") }

    // The screen is only ever touched on the main queue, so the run loop has to
    // turn for anything a shell produces to arrive.
    func pump(_ seconds: Double) {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
    }

    // 1. A strip that is there, and that gives the terminal the rest of the window.
    //    The strip takes the top edge, and the view the tabs share reaches the left,
    //    right and bottom edges — so a terminal fills the window rather than sitting
    //    in a frame drawn around it. Those are four edges and four assertions,
    //    because a strip that is drawn but overlapped by the content is a strip a
    //    person cannot click.
    //    The content runs under a transparent title bar, so "the top edge" is the
    //    bottom of the title bar (`contentLayoutRect`), and the path bar sits
    //    between the strip and the terminal: strip, path bar, terminal, flush.
    let bar = window.tabBar
    let path = window.pathBar.frame
    let content = window.window.contentView?.bounds ?? .zero
    let usable = window.window.contentLayoutRect
    let host = window.paneHostFrame
    let stripVisible = bar.frame.height > 0
        && bar.frame.width == content.width
        && bar.frame.maxY == usable.maxY
        && path.width == content.width && path.maxY == bar.frame.minY
        && host.minX == 0 && host.width == content.width
        && host.minY == 0 && host.maxY == path.minY

    //    And the tabs are laid out from the left, in order, with the `+` after the
    //    last of them rather than floating in the middle of the strip: the stock
    //    strip centres its items, which is the whole reason this one is drawn by
    //    hand. Read off the frames, so what is asserted is where they are drawn.
    let oneChip = bar.chipFrames.count == 1 && bar.chipFrames[0].minX <= 12
        && bar.chipFrames[0].maxX < bar.plusFrame.minX
        && bar.plusFrame.maxX <= bar.bounds.width

    //    And it is the *only* strip. macOS window tabbing would draw a second one
    //    above it, for a tab group AppKit maintains, holding none of Nymbra's tabs
    //    — no `+`, no title, no unread dot, and panes belonging to a different
    //    window — which is why it is off for the application and why this window
    //    would refuse to join a group even if it were not. Also assert the tab group
    //    is actually nil (not just disallowed): a window that somehow joined a group
    //    would have a non-nil tabGroup even if tabbing is disallowed.
    let onlyStrip = !NSWindow.allowsAutomaticWindowTabbing
        && window.window.tabbingMode == .disallowed
        && window.window.tabGroup == nil

    //    Double-click zooms from the title bar, the strip and the path bar, but
    //    not from a pane or a button.
    window.window.contentView?.layoutSubtreeIfNeeded()
    let middle = content.width / 2
    let zoomButton = window.window.standardWindowButton(.zoomButton)!
    let onButton = zoomButton.convert(
        NSPoint(x: zoomButton.bounds.midX, y: zoomButton.bounds.midY), to: nil)
    let barsZoom = window.window.contentLayoutRect.maxY < window.window.frame.height
        && [(window.window.frame.height + usable.maxY) / 2, bar.frame.midY, path.midY].allSatisfy {
            window.zoomsOnDoubleClick(at: NSPoint(x: middle, y: $0))
        }
        && !window.zoomsOnDoubleClick(at: NSPoint(x: middle, y: host.midY))
        && !window.zoomsOnDoubleClick(at: onButton)

    // 2. The `+`: a control in the strip that is not a tab. It is not counted as a
    //    tab, and it is last, so the tabs read in the order they were opened and
    //    the thing that makes another one is at the end of them.
    let plusIsNotTab = window.tabCount == bar.tabs.count

    // 3. Making tabs. Each one is a fresh full-window shell, and the selection
    //    follows the one that was just made rather than staying where it was.
    let madeFirst = window.newTab()
    let madeSecond = window.newTab()
    let ids = bar.tabs.map(\.identifier)
    let created = madeFirst && madeSecond && ids.count == 3

    //    Moving one changes the order and nothing else: the tab in front is still
    //    the tab that was in front.
    window.reorderTab(ids[0], to: 2)
    let reorderedIDs = bar.tabs.map(\.identifier)
    let reorderWorked = reorderedIDs == [ids[1], ids[2], ids[0]]
        && window.focusedTab == ids[2]
    window.reorderTab(ids[0], to: 0)

    //    Three chips, in a row from the left, in order, with the `+` after the last
    //    of them — a strip that centred its tabs would put the first one wherever
    //    there was room, which is what the stock strip does.
    bar.layoutSubtreeIfNeeded()
    let chipsInOrder = bar.chipFrames.count == 3
        && zip(bar.chipFrames, bar.chipFrames.dropFirst()).allSatisfy { $0.maxX <= $1.minX }
        && (bar.chipFrames.last?.maxX ?? .infinity) <= bar.plusFrame.minX

    //    And the `+` is pressed rather than called, so the strip's own button is
    //    what makes the tab.
    let madeByPlus = { bar.pressPlus(); return window.tabCount == 4 }()
    if let extra = bar.tabs.last?.identifier, extra != ids.last { window.closeTab(extra) }
    let closedTheNewOne = window.tabCount == 3

    //    A strip with more tabs than room for them, built on its own so that
    //    proving it costs no shells: they shrink to a floor, stay in order and do
    //    not overlap each other — and the `+` stays inside the strip. A `+` pushed
    //    off the edge is a strip that cannot make a tab any more.
    let crowded = TabBarView()
    crowded.frame = NSRect(x: 0, y: 0, width: 420, height: 30)
    for index in 0..<40 {
        crowded.insert(TabBarView.Tab(identifier: TabID(900 + index),
                                      label: "tab \(index)",
                                      content: NSView()), at: index)
    }
    crowded.layoutSubtreeIfNeeded()
    let crowdedFrames = crowded.chipFrames
    let crowdedOK = crowdedFrames.count == 40
        && zip(crowdedFrames, crowdedFrames.dropFirst()).allSatisfy { $0.maxX <= $1.minX }
        && crowdedFrames.allSatisfy { $0.width >= TabBarView.chipMinimumWidth - 0.01 }
        && crowded.bounds.contains(crowded.plusFrame)

    // Each tab has exactly one pane and its own shell, and no two are the same
    // process — which is the property a window with one shared shell could not
    // have.
    let shells = ids.map { window.panes(in: $0).values.first?.terminal }
    let ownShells = shells.allSatisfy { $0 != nil }
        && Set(shells.compactMap { $0?.pid }).count == ids.count
        && ids.allSatisfy { window.panes(in: $0).count == 1 }

    // Each tab is asked for a marker only it can produce, and each may show its
    // own and nobody else's. Evaluated, so the PTY's echo of the command cannot
    // satisfy the check — it contains `%s` where the marker has a digit.
    for (index, id) in ids.enumerated() {
        window.panes(in: id).values.first!.terminal.send("printf 'NYMBRA_TAB_%s\\n' \(index)_OK\n")
    }
    pump(1.0)
    func ownMarkerOnly() -> Bool {
        ids.enumerated().allSatisfy { index, id in
            let dump = window.panes(in: id).values.first!.terminal.screen.dump()
            guard dump.contains("NYMBRA_TAB_\(index)_OK") else { return false }
            return !ids.enumerated().contains { other, _ in
                other != index && dump.contains("NYMBRA_TAB_\(other)_OK")
            }
        }
    }
    let independent = ownMarkerOnly()

    // 4. Switching. The tab in front changes, and what is on screen changes with
    //    it: a switch that moved the focus and left the old view up is a switch
    //    that shows two terminals at once.
    let showingFirst = window.container
    window.selectTab(ids[1])
    let movedForward = window.focusedTab == ids[1] && window.container !== showingFirst
    window.selectTab(ids[2])
    window.selectTab(ids[1])
    let movedBack = window.focusedTab == ids[1] && window.container !== showingFirst

    // 5. The title belongs to the tab in front. Each tab names itself, and the
    //    window carries the name of whichever one is showing — so a title is a
    //    claim about what the person is looking at, and it is checked by switching.
    for (index, id) in ids.enumerated() {
        window.panes(in: id).values.first!.terminal.send("printf '\\033]0;NYMBRA_TITLE_\(index)\\007'\n")
    }
    pump(1.0)

    var titleFollows = true
    for index in ids.indices {
        window.selectTab(ids[index])
        pump(0.4)
        if window.window.title != "NYMBRA_TITLE_\(index)" { titleFollows = false }
    }

    // And a tab that is not in front must not move it: the title is the window's,
    // not whichever shell happened to print last.
    let front = ids[0]
    let background = ids[2]
    window.selectTab(front)
    pump(0.4)
    let titleInFront = window.window.title
    window.panes(in: background).values.first!.terminal.send("printf '\\033]0;NYMBRA_IN_THE_BACK\\007'\n")
    pump(0.6)
    let backgroundIsQuiet = window.window.title == titleInFront

    // 6. The unread badge. A tab that printed while it was in the back is marked;
    //    the one in front is not, because output you are watching is not news;
    //    and looking at a marked tab clears it. The mark is read off the strip's
    //    own label, so what is asserted is the thing drawn rather than a flag
    //    beside it — a dot that is set but never painted would pass the wrong
    //    test.
    func stripLabel(_ id: TabID) -> String {
        bar.tab(id)?.label ?? ""
    }
    let backWasMarked = window.isUnread(background) && stripLabel(background).contains("•")
    let frontWasClean = !window.isUnread(front) && !stripLabel(front).contains("•")
    window.selectTab(background)
    let readingClearsIt = !window.isUnread(background) && !stripLabel(background).contains("•")
    window.selectTab(front)

    // 7. Closing one tab leaves the others exactly as they were: the same shells,
    //    still holding their own output. A tab closed must not have disturbed the
    //    sessions beside it.
    let survivors = ids.filter { $0 != ids[1] }
    let survivorPids = survivors.map { window.panes(in: $0).values.first!.terminal.pid }
    let outputBefore = window.panes(in: front).values.first!.terminal.screen.dump()

    //    Closed by the `×` on its own chip — the control a person actually uses,
    //    and one the stock strip does not have. It closes *that* tab: a close
    //    button that closed a different tab, or that moved the person into the tab
    //    it is closing, would pass every other assertion here.
    window.selectTab(front)
    bar.pressClose(of: ids[1])

    let remaining = Set(bar.tabs.map(\.identifier))
    let closedCleanly = remaining.count == 2 && remaining == Set(survivors)
    let closedByItsOwnButton = window.focusedTab == front
    let sameShells = survivors.map { window.panes(in: $0).values.first!.terminal.pid } == survivorPids
    let stillAlive = survivorPids.allSatisfy { kill($0, 0) == 0 }
    let outputHeld = window.panes(in: front).values.first!.terminal.screen.dump() == outputBefore

    // The last tab closes the window, which is what a person expects of a strip
    // with one thing left in it.
    window.closeFocusedTab()
    window.closeFocusedTab()
    let windowClosed = window.isClosed

    print("tabs-test\tstrip=\(stripVisible && oneChip ? 1 : 0) "
        + "plus=\(plusIsNotTab && chipsInOrder && madeByPlus && closedTheNewOne ? 1 : 0) "
        + "created=\(created ? 1 : 0) ownShells=\(ownShells ? 1 : 0) "
        + "independent=\(independent ? 1 : 0) switched=\(movedForward && movedBack ? 1 : 0) "
        + "title=\(titleFollows && backgroundIsQuiet ? 1 : 0) "
        + "unread=\(backWasMarked && frontWasClean && readingClearsIt ? 1 : 0) closed=\(remaining.count) "
        + "closeButton=\(closedByItsOwnButton ? 1 : 0) crowded=\(crowdedOK ? 1 : 0) "
        + "sameShells=\(sameShells && stillAlive && outputHeld ? 1 : 0) "
        + "lastTabClosesWindow=\(windowClosed ? 1 : 0) onlyStrip=\(onlyStrip ? 1 : 0) barsZoom=\(barsZoom ? 1 : 0) "
        + "reordered=\(reorderWorked ? 1 : 0)")

    // Left to the process exiting, but terminated explicitly so a failure does not
    // leave shells behind on a test runner.
    for tab in ids {
        for pane in window.panes(in: tab).values { pane.terminal.terminate() }
    }
    return stripVisible && oneChip && onlyStrip && barsZoom && plusIsNotTab && chipsInOrder && madeByPlus
        && closedTheNewOne && created && reorderWorked && ownShells && crowdedOK
        && independent && movedForward && movedBack && titleFollows && backgroundIsQuiet
        && closedCleanly && closedByItsOwnButton && sameShells && stillAlive && outputHeld
        && windowClosed
}

// Mouse reporting, asserted without a window: an NSEvent is AppKit, but the
// bytes it becomes are not, so the encoding is a pure function of the screen's
// mode and encoding and the event's parameters.
func runMouseTest() -> Bool {
    var failures = 0
    func expect(_ condition: Bool, _ what: String) {
        if !condition { failures += 1; print("mouse-test\tFAIL: \(what)") }
    }

    // Off reports nothing, whatever the event.
    expect(Screen.mouseReport(mode: .off, encoding: .sgr, button: 0, col: 0, row: 0) == nil,
           "an off terminal reports no mouse bytes")

    // Click mode, left press at (3, 4): SGR.
    let leftPress = Screen.mouseReport(mode: .click, encoding: .sgr, button: 0, col: 3, row: 4)
    expect(leftPress == [0x1B, 0x5B, 0x3C] + Array("0;4;5".utf8) + [0x4D],
           "a left press in SGR is ESC [ < 0 ; col+1 ; row+1 M")

    // Release uses the lowercase marker.
    let leftRelease = Screen.mouseReport(mode: .click, encoding: .sgr, button: 0, col: 3, row: 4, isRelease: true)
    expect(leftRelease == [0x1B, 0x5B, 0x3C] + Array("0;4;5".utf8) + [0x6D],
           "and a release is the same thing with a lowercase m")

    // The legacy encoding cannot say which button was let go: a release is 3.
    expect(Screen.mouseReport(mode: .click, encoding: .x10, button: 0, col: 3, row: 4, isRelease: true)
           == [0x1B, 0x5B, 0x4D, 0x23, 0x24, 0x25],
           "a legacy release is button 3")

    // Modifiers are OR'd into the button byte: shift 4, option 8, control 16.
    let modified = Screen.mouseReport(mode: .click, encoding: .sgr, button: 0, col: 0, row: 0,
                                     shift: true, option: true, control: true)
    expect(modified == [0x1B, 0x5B, 0x3C] + Array("28;1;1".utf8) + [0x4D],
           "shift, option and control are OR'd into the button byte")

    // Motion in click mode is suppressed.
    expect(Screen.mouseReport(mode: .click, encoding: .sgr, button: 0, col: 0, row: 0, isMotion: true) == nil,
           "click mode reports no motion")

    // Motion in motion mode, no button: the motion bit (32) is set.
    let motion = Screen.mouseReport(mode: .motion, encoding: .sgr, button: 3, col: 1, row: 2, isMotion: true)
    expect(motion == [0x1B, 0x5B, 0x3C] + Array("35;2;3".utf8) + [0x4D],
           "a bare move in any-event mode carries the motion bit and an uppercase M")

    // Wheel: 64 up and 65 down, always a press.
    for (delta, code) in [(1.0, "64;1;1"), (-1.0, "65;1;1")] {
        let wheel = Screen.mouseReport(mode: .click, encoding: .sgr, button: 0, col: 0, row: 0,
                                       isScrollWheel: true, scrollDeltaY: delta)
        expect(wheel == [0x1B, 0x5B, 0x3C] + Array(code.utf8) + [0x4D],
               "a positive delta is wheel up, 64, and a negative one is 65")
    }

    // A cell that does not fit in a byte is not reported, rather than crashing.
    expect(Screen.mouseReport(mode: .click, encoding: .x10, button: 0, col: 222, row: 0)?[4] == 255,
           "column 223 is the last the legacy encoding can say")
    expect(Screen.mouseReport(mode: .click, encoding: .x10, button: 0, col: 223, row: 0) == nil,
           "and past it there is no report")

    // X10 press encoding.
    let x10 = Screen.mouseReport(mode: .click, encoding: .x10, button: 0, col: 1, row: 2)
    expect(x10 == [0x1B, 0x5B, 0x4D, 0x20, 0x22, 0x23],
           "X10 is ESC [ M followed by three bytes offset by 32")

    print("mouse-test\t" + (failures == 0 ? "ok" : "FAIL"))
    return failures == 0
}

/// Knowing where you are: the tab, the window and the path bar follow the
/// shell's folder and the program in front, with shell integration *off*, so
/// what is proved is the kernel lookup rather than the shell's cooperation.
func runLocationTest(configuration: Configuration) -> Bool { // swiftlint:disable:this function_body_length
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.prohibited)

    var quiet = configuration
    quiet.behaviour.confirmBeforeClosingRunningSession = false
    quiet.behaviour.shellIntegration = false

    let window: TerminalWindow
    do {
        window = try TerminalWindow(configuration: quiet)
    } catch {
        print("location-test\tFAIL: no window: \(error)")
        return false
    }

    func waitUntil(_ seconds: Double = 5, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            window.refreshTitle()
            if condition() { return true }
        }
        return false
    }

    // A folder of our own, with a space in its name, resolved the way the
    // kernel reports it (`/tmp` is `/private/tmp`).
    let base = URL(fileURLWithPath: NSTemporaryDirectory()).resolvingSymlinksInPath()
    let folder = base.appendingPathComponent("nymbra location \(getpid())")
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let name = folder.lastPathComponent

    guard let shell = window.focusedView.flatMap({ _ in window.panes[window.focusedPane]?.terminal }) else {
        print("location-test\tFAIL: no shell")
        return false
    }
    _ = waitUntil(3) { !shell.screen.dump().trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    // The person cds: the tab is named after the folder, the window says where.
    shell.send("cd '\(folder.path)'\n")
    let tabNamed = waitUntil { window.tabLabel(window.focusedTab) == name }
    let windowSays = window.window.title.hasPrefix(name)
    let pathShown = window.pathBar.pathText.hasSuffix(name)
    let idle = window.pathBar.statusText == "shell running"

    // A program that prints nothing still shows: the tab and the bar name it.
    shell.send("sleep 4\n")
    let programNamed = waitUntil { window.tabLabel(window.focusedTab) == "sleep" }
    let busy = window.pathBar.statusText == "running sleep"
    shell.send("\u{03}")
    let backToFolder = waitUntil { window.tabLabel(window.focusedTab) == name }

    // A new tab opens where the person is.
    let opened = window.newTab()
    let newTabThere = opened && waitUntil {
        // Compared through `realpath`: Foundation writes `/var/…` where the
        // kernel reports `/private/var/…`, and both are the same folder.
        window.panes[window.focusedPane]?.terminal.currentDirectory.map(realPath) == realPath(folder.path)
    }
    window.closeFocusedTab()

    let ok = tabNamed && windowSays && pathShown && idle && programNamed && busy
        && backToFolder && newTabThere
    print("location-test\ttab=\(flag(tabNamed)) window=\(flag(windowSays)) path=\(flag(pathShown)) "
          + "idle=\(flag(idle)) program=\(flag(programNamed)) busy=\(flag(busy)) "
          + "back=\(flag(backToFolder)) newTabHere=\(flag(newTabThere))")
    for pane in window.panes.values { pane.terminal.terminate() }
    return ok
}

private func realPath(_ path: String) -> String {
    guard let resolved = realpath(path, nil) else { return path }
    defer { free(resolved) }
    return String(cString: resolved)
}
