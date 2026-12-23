import AppKit
import NymbraCore

final class TerminalTab {
    let container: PaneContainerView
    private(set) var panes: [PaneID: Pane] = [:]
    private(set) var layout: PaneLayout
    private(set) var focusedPane: PaneID
    private var configuration: Configuration
    private var nextPaneID: Int
    var focusedView: TermView? { panes[focusedPane]?.view }

    /// The strip's chip for this tab, so it can name itself.
    ///
    /// Set in `attach`, once. A tab that never got attached (a spawn that failed
    /// before the view existed) has none, and then it is simply silent.
    weak var stripItem: TabBarView.Tab?

    /// A name the person gave this tab, which is what the strip and the window
    /// then call it. `nil` means "whatever the shell says it is".
    var customTitle: String? {
        // The window paints the strip, because a tab's label carries more than
        // its name — a dot when it has output the person has not looked at — and
        // only the window knows which tab is in front.
        didSet { host?.refreshTitle() }
    }

    /// What is known about the focused pane's shell: what it is running,
    /// where, and what anything has asked to call it. See `TerminalTitle`.
    var titleFacts: TerminalTitle.Facts {
        let pane = panes[focusedPane]
        return TerminalTitle.Facts(customTitle: customTitle,
                                   programTitle: pane?.title ?? "",
                                   foregroundProgram: pane?.terminal.foregroundProgram,
                                   directory: pane?.terminal.currentDirectory,
                                   shellPath: pane?.terminal.shellPath)
    }

    /// The name this tab is known by, in the strip and anywhere else: the
    /// folder or the running program, never the application's name.
    var displayName: String { TerminalTitle.tabName(titleFacts) }

    /// Where the focused pane's shell is, for a new tab or split to start in.
    var currentDirectory: String? { panes[focusedPane]?.terminal.currentDirectory }

    /// A restored tab nobody has typed in yet. All it can print is its shells'
    /// first prompts, which are not news.
    private var isUntouched: Bool

    /// What a relaunch needs to make this tab again.
    var session: Session.Tab {
        var directories: [Int: String] = [:]
        for (id, pane) in panes { directories[id.raw] = pane.terminal.currentDirectory }
        return Session.Tab(title: customTitle, root: layout.root,
                           focused: focusedPane, directories: directories)
    }

    /// A tab with one shell in `workingDirectory` (`nil` is the default folder),
    /// or the panes and folders of a `saved` one.
    init(configuration: Configuration, workingDirectory: String? = nil,
         restoring saved: Session.Tab? = nil) throws {
        self.configuration = configuration
        let layout = saved?.layout ?? PaneLayout(PaneID(0))
        let ids = layout.panes
        self.layout = layout
        self.focusedPane = ids.first { $0 == saved?.focused } ?? ids[0]
        self.nextPaneID = (ids.map(\.raw).max() ?? 0) + 1
        self.isUntouched = saved != nil
        self.customTitle = saved?.title
        let frame = NSRect(x: 0, y: 0, width: 1000, height: 640)
        self.container = PaneContainerView(frame: frame)
        container.dividerColour = Theme(configuration).divider
        container.onDividerMoved = { [weak self] divider, position in
            self?.moveDivider(divider, to: position)
        }
        do {
            for id in ids {
                panes[id] = try makePane(id: id, workingDirectory: saved?.directories[id.raw]
                    ?? workingDirectory)
            }
        } catch {
            for pane in panes.values { pane.terminal.terminate() }
            throw error
        }
        applyLayout()
        for pane in panes.values {
            pane.terminal.resize(pane.view.grid)
            pane.terminal.start()
        }
        if ids.count > 1 { focus(focusedPane) }
        updateTitle()
    }

    private func makePane(id: PaneID, workingDirectory: String? = nil) throws -> Pane {
        // The integration is asked for here, once per shell, rather than held
        // on the tab: it is the environment the shell is born with, and a shell
        // already running cannot be given a new one. A settings change therefore
        // reaches panes and tabs opened after it.
        let terminal = try Terminal(size: GridSize(rows: 24, cols: 80),
                                    shell: configuration.shell.path,
                                    integration: configuration.shellIntegration(),
                                    workingDirectory: workingDirectory)
        let view = TermView(frame: container.bounds,
                            screen: terminal.screen,
                            configuration: configuration)
        let pane = Pane(id: id, terminal: terminal, view: view)
        view.onInput = { [weak self, weak terminal] bytes in
            self?.isUntouched = false
            terminal?.send(bytes)
        }
        view.onResize = { [weak terminal] size in terminal?.resize(size) }
        view.onFocus = { [weak self] in self?.focus(id) }
        view.onFindCancel = { [weak self, weak view] in
            guard let self, let host = self.host else {
                view?.endFind()
                return
            }
            host.cancelFind()
        }
        // The shell's own account of what it was asked to run and how it went.
        // It is the only way to know when a command *started* and stopped, which
        // is what a duration is: a prompt and a command's output are the same
        // bytes otherwise. A shell that has not been taught to report sends
        // nothing here, and then nothing happens.
        terminal.onShellMark = { [weak self, weak pane] mark in
            guard let self, let pane, let tab = self.stripItem?.identifier else { return }
            guard let finished = pane.commands.note(
                mark, directory: pane.terminal.currentDirectory) else { return }
            self.host?.commandFinished(in: tab, finished)
        }
        terminal.onUpdate = { [weak self, weak view] in
            guard let view else { return }
            view.screenDidUpdate()
            self?.updateTitle()
            self?.noteOutput()
        }
        view.onFindRefresh = { [weak self] in self?.host?.updateFindCount() }
        terminal.onBell = { NSSound.beep() }
        terminal.onExit = { [weak self] in self?.paneExited(id) }
        return pane
    }

    private func applyLayout() {
        container.setPanes(panes.mapValues { $0.view }, arrangement: layout)
        container.layoutSubtreeIfNeeded()
    }

    @discardableResult
    func split(_ axis: PaneLayout.Axis) -> Bool {
        let id = PaneID(nextPaneID)
        nextPaneID += 1
        let pane: Pane
        do {
            // A split starts where the pane it splits is, the way a new tab does.
            pane = try makePane(id: id, workingDirectory: currentDirectory)
        } catch {
            host?.onSpawnFailure?(error)
            return false
        }
        guard layout.split(focusedPane, axis: axis, adding: id) else {
            pane.terminal.terminate()
            return false
        }
        panes[id] = pane
        applyLayout()
        pane.terminal.resize(pane.view.grid)
        pane.terminal.start()
        focus(id)
        return true
    }

    // MARK: - Focus

    func focus(_ pane: PaneID) {
        guard let target = panes[pane] else { return }
        focusedPane = pane
        for (id, candidate) in panes {
            candidate.view.isFocused = (id == pane)
        }
        container.needsDisplay = true
        // A tab in the back must not take the keyboard from the one in front.
        if let host, host.focusedTab == stripItem?.identifier {
            host.window.makeFirstResponder(target.view)
            host.focusedPaneDidChange()
        }
        updateTitle()
    }

    func focusNextPane() {
        if let next = layout.next(after: focusedPane) { focus(next) }
    }

    func focusPreviousPane() {
        if let previous = layout.previous(before: focusedPane) { focus(previous) }
    }

    func focusPane(towards direction: PaneLayout.Direction) {
        let size = (width: Double(container.bounds.width), height: Double(container.bounds.height))
        if let next = layout.neighbour(of: focusedPane, towards: direction, in: size) {
            focus(next)
        }
    }

    // MARK: - Closing

    @discardableResult
    func closeFocusedPane() -> Bool {
        close(focusedPane)
    }

    @discardableResult
    func close(_ pane: PaneID) -> Bool {
        guard layout.count > 1, let closing = panes[pane] else { return false }
        guard confirmClosing(pane: pane) else { return false }
        let next = layout.next(after: pane) ?? layout.previous(before: pane)
        guard layout.close(pane) else { return false }
        panes.removeValue(forKey: pane)
        if closing.view === host?.window.firstResponder { host?.window.makeFirstResponder(nil) }
        closing.terminal.terminate()
        applyLayout()
        if let next, panes[next] != nil { focus(next) }
        return true
    }

    private func paneExited(_ pane: PaneID) {
        guard layout.count > 1 else {
            host?.refreshTitle()
            return
        }
        let next = layout.next(after: pane) ?? layout.previous(before: pane)
        guard layout.close(pane) else { return }
        panes.removeValue(forKey: pane)
        applyLayout()
        if pane == focusedPane, let next, panes[next] != nil { focus(next) }
        updateTitle()
    }

    func moveDivider(_ divider: PaneLayout.Divider, to position: Double) {
        let size = (width: Double(container.bounds.width), height: Double(container.bounds.height))
        layout.move(divider, to: position, in: size)
        applyLayout()
    }

    func apply(_ configuration: Configuration) {
        self.configuration = configuration
        container.dividerColour = Theme(configuration).divider
        for pane in panes.values { pane.view.apply(configuration) }
    }

    /// Ask the window for its title.
    ///
    /// Called on every screen update, by any tab, whether or not it is the one
    /// showing. Whose title the window carries is the window's business, not
    /// this tab's: a background tab printing a new one must not move the window's
    /// out from under the person reading the tab they chose.
    private func updateTitle() {
        host?.refreshTitle()
    }

    /// This tab printed something.
    ///
    /// Whether that makes the tab *unread* is not decided here. A tab is unread
    /// only relative to the one the person is looking at, and that is the
    /// window's to know — the same reason the window, not the tab, owns the
    /// window's title.
    private func noteOutput() {
        guard !isUntouched, let id = stripItem?.identifier else { return }
        host?.tabDidReceiveOutput(id)
    }

    /// The commands still in the foreground here, which is what closing ends.
    ///
    /// The shell is the session leader and its own process group, and a child job
    /// takes the foreground group, so this is only ever non-empty where job
    /// control works. A shell without it answers empty, which is the honest
    /// answer rather than a bug — and it is why the confirmation is a courtesy
    /// rather than a guarantee.
    var runningJobs: [PaneID] {
        panes.values
            .filter { $0.terminal.isRunning && $0.terminal.hasForegroundJob }
            .map(\.id)
    }

    /// What to say about them. One command and three are different sentences.
    var closeDetail: String {
        switch runningJobs.count {
        case 0:
            return ""
        case 1:
            return "A command is still running here. Closing ends it."
        default:
            return "\(runningJobs.count) commands are still running here. Closing ends them."
        }
    }

    /// Ask before ending what is still running here.
    ///
    /// `false` means the person said no, and nothing is closed — not the tab, not
    /// the pane. When the setting is off, or nothing is running, the answer is yes
    /// without a word, because a question nobody can answer is a hang.
    func confirmClose(what: String) -> Bool {
        guard configuration.behaviour.confirmBeforeClosingRunningSession,
              !runningJobs.isEmpty else { return true }
        return confirm(what: what, detail: closeDetail)
    }

    private func confirmClosing(pane: PaneID) -> Bool {
        guard configuration.behaviour.confirmBeforeClosingRunningSession,
              runningJobs.contains(pane) else { return true }
        return confirm(what: "Close this pane?",
                       detail: "A command is still running here. Closing the pane ends it.")
    }

    /// The window this tab is in: who it asks for a title, and who asks it for one.
    /// A tab has no title of its own — the window's title is the window's business,
    /// and this is the reference that lets it be.
    weak var host: TerminalWindow?
}

/// One tab's identity inside a window.
public struct TabID: Hashable, Sendable, CustomStringConvertible {
    public let raw: Int
    public init(_ raw: Int) { self.raw = raw }
    public var description: String { "tab-\(raw)" }
}