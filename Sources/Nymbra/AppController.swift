import AppKit
import Foundation
import NymbraCore
import NymbraInput
import UserNotifications

/// The application's spine: the windows, the settings, and the commands that
/// both the menu bar and the settings window are built from.
///
/// Keeping this in one object is what makes "the theme in the menu" and "the
/// theme in the settings window" and "the theme being drawn" the same value
/// rather than three that agree by luck.
final class AppController: NSObject {
    private(set) var configuration: Configuration

    private var windows: [TerminalWindow] = []
    private var settingsController: SettingsWindowController?
    private var commandPaletteController: CommandPaletteController?
    private(set) var commandHistoryController: CommandHistoryController?
    private var pendingSave: DispatchWorkItem?

    private var automaticUpdates = false
    private var updateTimer: Timer?
    private var lastUpdateCheck: Date?
    /// A newer release, while there is one to point at.
    private var availableUpdate: Release? {
        didSet { windows.forEach(showUpdate(in:)) }
    }
    /// Holds the last reply; its modification date is the last time GitHub was asked.
    private var updateStamp: URL {
        Configuration.supportDirectory.appendingPathComponent("update-check.json")
    }
    /// Ephemeral, so the check leaves no cookies or cache behind.
    private let updateSession = URLSession(configuration: .ephemeral)

    /// What the notification system talks to when a finished command has been
    /// announced and somebody clicks it.
    ///
    /// Owned here because the notification centre holds its delegate *weakly*: a
    /// router nothing else refers to is released as soon as this line returns, and
    /// the click that arrives a minute later has nowhere to go.
    private lazy var notifications = NotificationRouter()

    /// The local record of what ran, shared by every window so the history is
    /// one list rather than one per window.
    let timeline: CommandTimeline

    init(configuration: Configuration) {
        self.configuration = configuration
        self.timeline = CommandTimeline.load()
        super.init()
    }

    /// Where the open tabs are remembered. `nil` in the proofs, which must not
    /// open or overwrite the real ones.
    private var sessionURL: URL?
    private var savedSession: Session?

    /// Install the menu bar and put the first window up, or the windows that were
    /// open last time when given the file that remembers them.
    ///
    /// Returns the window, because the caller that has just installed a menu bar
    /// has nothing else to reach for, and a test wants to click about in it.
    @discardableResult
    func start(session url: URL? = nil) -> TerminalWindow? {
        AppMenu.install(controller: self, configuration: configuration)
        installNotifications()
        guard let url else { return makeWindow() }
        let saved = Session.take(from: url) ?? Session(windows: [])
        for window in saved.windows { makeWindow(restoring: window) }
        // A shell that would not start left tabs out. Put the whole list back for
        // the next launch, and save nothing over it in this one.
        guard windows.map(\.tabCount) == saved.windows.map(\.tabs.count) else {
            write(saved, to: url)
            return windows.last ?? makeWindow()
        }
        sessionURL = url
        // Quitting saves too; this is for a crash, which gives no notice.
        // shortcut: a crash loses up to 10 s of changes, or the whole session just after launch; save on change if that bites.
        Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            self?.saveSession()
        }
        return windows.last ?? makeWindow()
    }

    /// Remember the open windows, if they changed since the last time.
    func saveSession() {
        guard let sessionURL else { return }
        let session = Session(windows: windows.filter { !$0.isClosed }.map(\.session))
        guard session != savedSession else { return }
        if write(session, to: sessionURL) { savedSession = session }
    }

    @discardableResult
    private func write(_ session: Session, to url: URL) -> Bool {
        do {
            try session.save(to: url)
            return true
        } catch {
            FileHandle.standardError.write(Data("nymbra: open tabs not saved: \(error)\n".utf8))
            return false
        }
    }

    /// Listen for clicks on the notifications a finished command posts.
    private func installNotifications() {
        // Outside an application bundle the call below **aborts** rather than
        // failing, and a run from `swift run` is outside one; see
        // `TerminalWindow.post`. Reaching the next line is therefore the assertion
        // that this guard is still doing its job.
        guard Bundle.main.bundleIdentifier != nil else { return }
        notifications.focus = { [weak self] tab in self?.focus(tab: tab) ?? false }
        UNUserNotificationCenter.current().delegate = notifications
    }

    /// Bring the tab a notification is about to the front.
    ///
    /// Returns whether it was still there. A notification outlives the thing it is
    /// about — a build finishes, the tab gets closed, and the click arrives after
    /// — so "that tab is gone" is an ordinary answer, and not something to tell
    /// the person about with an alert about a notification they already saw.
    ///
    /// The whole tab comes forward rather than the one pane inside it that ran the
    /// command: a tab that is on screen is a tab whose panes are all visible, and
    /// the tab is what the notification named.
    @discardableResult
    func focus(tab id: TabID) -> Bool {
        discardClosedWindows()
        for window in windows where window.focus(tab: id) {
            window.makeKeyAndOrderFront()
            NSApp.activate(ignoringOtherApps: true)
            return true
        }
        return false
    }

    /// Make a window, with a shell of its own.
    ///
    /// Every window owns an independent `Terminal`. That is only possible because
    /// shells are started with `posix_spawn` rather than `forkpty` (ADR-0007):
    /// `forkpty` forks the application, so the first window used to have to be
    /// spawned before AppKit started — which is why there was no "New Window" to
    /// speak of, and why closing the last window was a dead end.
    @discardableResult
    func makeWindow(restoring saved: Session.Window? = nil) -> TerminalWindow? {
        discardClosedWindows()

        let window: TerminalWindow
        do {
            window = try TerminalWindow(configuration: configuration, timeline: timeline,
                                        restoring: saved)
        } catch {
            cannotStartShell(error)
            return nil
        }

        // A split can fail after the window is up, and a shell that will not start
        // is the one failure that leaves nothing on screen to explain itself.
        window.onSpawnFailure = { [weak self] error in self?.cannotStartShell(error) }
        // The window's own buttons (title bar, path bar) run the same commands
        // the menus and the palette do.
        window.onCommand = { [weak self] command in
            if command == .commandPalette {
                self?.showCommandPalette(nil)
            } else {
                self?.performPaletteCommand(command)
            }
        }
        if let saved { window.restoreTabs(of: saved) }
        // A window with no saved place is made in the centre, where it would hide the last one.
        if saved?.frame == nil, let last = windows.last?.window {
            window.window.cascadeTopLeft(from: last.cascadeTopLeft(from: .zero))
        }
        windows.append(window)
        showUpdate(in: window)
        window.makeKeyAndOrderFront()
        return window
    }

    /// Bring a window forward, or make one if there is none left.
    ///
    /// This is what a Dock click and `open` on the bundle go through. A closed
    /// window is skipped rather than revived: its shell was terminated when it
    /// closed, so what is behind it is a still picture, not a session.
    @discardableResult
    func reopenWindow() -> TerminalWindow? {
        discardClosedWindows()
        guard let window = windows.last else {
            return makeWindow()
        }
        window.makeKeyAndOrderFront()
        NSApp.activate(ignoringOtherApps: true)
        return window
    }

    /// A closed window is dropped only from here — never from inside
    /// `windowWillClose`, where releasing the last reference would deallocate a
    /// window in the middle of closing it.
    private func discardClosedWindows() {
        windows.removeAll { $0.isClosed }
    }

    /// The window a command should act on: the key one, or the last one standing.
    private var activeWindow: TerminalWindow? {
        // A panel takes the keyboard but never becomes main: main is still the terminal under it.
        for candidate in [NSApp.keyWindow, NSApp.mainWindow] {
            if let match = windows.first(where: { $0.window === candidate && !$0.isClosed }) { return match }
        }
        return windows.last(where: { !$0.isClosed })
    }

    /// A shell that will not start leaves the application with nothing to show, so
    /// it is said out loud rather than written to a log nobody will read.
    private func cannotStartShell(_ error: Error) {
        FileHandle.standardError.write(Data("nymbra: \(error)\n".utf8))
        let alert = NSAlert()
        alert.messageText = "Cannot start a shell"
        alert.informativeText = "\(error)"
        alert.alertStyle = .warning
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }

    /// Panes: the window keeps the keyboard, and the pane under it moves.
    ///
    /// Each of these is one line because the decision is not here — it is in
    /// `TerminalWindow`, which owns the layout and the shells, and in
    /// `PaneLayout`, where the arithmetic is asserted without a window.
    @objc func splitRight(_ sender: Any?) {
        activeWindow?.split(.sideBySide)
    }

    @objc func splitDown(_ sender: Any?) {
        activeWindow?.split(.stacked)
    }

    /// Settings is not a terminal: without this, a close command falls through to the one behind it.
    private func closedKeySettings() -> Bool {
        guard let settings = settingsController?.window, settings.isKeyWindow else { return false }
        settings.performClose(nil)
        return true
    }

    /// ⌘W. The pane the keyboard is in; the tab when that is its only pane; the
    /// window when that is its only tab. "Close the thing I am typing into".
    @objc func closePane(_ sender: Any?) {
        if closedKeySettings() { return }
        guard let window = activeWindow else { return }
        // Count first: `closeFocusedPane()` is also false when the person says Cancel.
        if window.layout.count > 1 {
            window.closeFocusedPane()
        } else if window.tabCount > 1 {
            window.closeFocusedTab()
        } else {
            window.window.performClose(nil)
        }
    }

    /// One question for every window, because quitting is one act. `false` keeps
    /// the application running.
    func confirmQuit() -> Bool {
        discardClosedWindows()
        let running = windows.reduce(0) { $0 + $1.runningCommandCount }
        guard configuration.behaviour.confirmBeforeClosingRunningSession,
              running > 0 else { return true }
        // Quit can come from the Dock while another application is in front.
        NSApp.activate(ignoringOtherApps: true)
        return confirm(what: "Quit Nymbra?",
                       detail: running == 1
                           ? "A command is still running. Quitting ends it."
                           : "\(running) commands are still running. Quitting ends them.",
                       action: "Quit")
    }

    @objc func focusNextPane(_ sender: Any?) {
        activeWindow?.focusNextPane()
    }

    @objc func focusPreviousPane(_ sender: Any?) {
        activeWindow?.focusPreviousPane()
    }

    // MARK: - Settings

    /// Apply a configuration to every open terminal, then write it out.
    ///
    /// Applying first is the point: the preview in the settings window is a real
    /// terminal changing, not a mock-up.
    func apply(_ configuration: Configuration) {
        let shortcutsChanged = self.configuration.keyboard.overrides != configuration.keyboard.overrides
        let updatesChanged = self.configuration.behaviour.checkForUpdates
            != configuration.behaviour.checkForUpdates
        self.configuration = configuration
        if updatesChanged { scheduleUpdateChecks() }
        for window in windows { window.apply(configuration) }
        commandPaletteController?.reload(configuration: configuration)
        commandHistoryController?.reload(configuration: configuration)
        if shortcutsChanged {
            AppMenu.install(controller: self, configuration: configuration)
        }
        scheduleSave()
    }

    /// Writes are debounced: dragging a font-size stepper or a colour well fires
    /// a change per pixel, and none of them deserves its own disk write.
    private func scheduleSave() {
        pendingSave?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.save() }
        pendingSave = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: item)
    }

    /// Write a change still waiting out its debounce; quitting cannot wait.
    func flushPendingSave() {
        guard let pendingSave, !pendingSave.isCancelled else { return }
        pendingSave.cancel()
        save()
    }

    private func save() {
        pendingSave = nil
        configuration.updatePromptStyle()
        for window in windows { window.redrawPrompts() }
        do {
            try configuration.save()
        } catch {
            FileHandle.standardError.write(Data("nymbra: settings not saved: \(error)\n".utf8))
        }
    }

    // MARK: - Commands
    //
    // Each of these is a menu action. The menu item's key equivalent comes from
    // `Command.shortcut(for:overrides:)`, the same function the settings window
    // reads, so a shortcut cannot be advertised in one place and missing in the
    // other.

    @objc func newWindow(_ sender: Any?) {
        _ = makeWindow()
    }

    @objc func newTab(_ sender: Any?) {
        activeWindow?.newTab()
    }

    @objc func closeTab(_ sender: Any?) {
        if closedKeySettings() { return }
        guard let window = activeWindow else { return }
        window.closeFocusedTab()
    }

    @objc func nextTab(_ sender: Any?) {
        activeWindow?.selectNextTab()
    }

    @objc func previousTab(_ sender: Any?) {
        activeWindow?.selectPreviousTab()
    }

    @objc func showSettings(_ sender: Any?) {
        if settingsController == nil {
            settingsController = SettingsWindowController(configuration: configuration) { [weak self] updated in
                self?.apply(updated)
            }
        }
        settingsController?.reload(from: configuration)
        settingsController?.showWindow(nil)
        settingsController?.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc func showCommandPalette(_ sender: Any?) {
        let palette = commandPaletteController ?? CommandPaletteController(
            commands: Command.allCases.filter { $0 != .commandPalette },
            configuration: configuration
        ) { [weak self] command in
            self?.performPaletteCommand(command)
        }
        commandPaletteController = palette
        palette.reload(configuration: configuration)
        palette.show(over: activeWindow?.window)
    }

    @objc func showCommandHistory(_ sender: Any?) {
        let history = commandHistoryController ?? CommandHistoryController(
            timeline: timeline, configuration: configuration
        ) { [weak self] command in
            self?.activeWindow?.focusedView?.insertCommand(command)
        }
        commandHistoryController = history
        // Every opening starts at the newest command, with what ran since the last one.
        history.updateQuery("")
        history.show(over: activeWindow?.window)
    }

    private func performPaletteCommand(_ command: Command) {
        switch command {
        case .newWindow:
            newWindow(nil)
        case .newTab:
            newTab(nil)
        case .closeTab:
            closeTab(nil)
        case .nextTab:
            nextTab(nil)
        case .previousTab:
            previousTab(nil)
        case .splitRight:
            splitRight(nil)
        case .splitDown:
            splitDown(nil)
        case .closePane:
            closePane(nil)
        case .focusNextPane:
            focusNextPane(nil)
        case .focusPreviousPane:
            focusPreviousPane(nil)
        case .copy:
            copy(nil)
        case .paste:
            paste(nil)
        case .selectAll:
            selectAll(nil)
        case .clearBuffer:
            clearBuffer(nil)
        case .find:
            find(nil)
        case .findNext:
            findNext(nil)
        case .findPrevious:
            findPrevious(nil)
        case .commandPalette:
            break
        case .commandHistory:
            showCommandHistory(nil)
        case .settings:
            showSettings(nil)
        case .increaseFontSize:
            increaseFontSize(nil)
        case .decreaseFontSize:
            decreaseFontSize(nil)
        }
    }

    /// The text field being typed in, which the Edit commands then belong to.
    private var editedText: NSText? { NSApp.keyWindow?.firstResponder as? NSText }

    @objc func copy(_ sender: Any?) {
        if let field = editedText { return field.copy(sender) }
        activeWindow?.focusedView?.copySelectionToPasteboard()
    }

    @objc func paste(_ sender: Any?) {
        if let field = editedText { return field.paste(sender) }
        activeWindow?.focusedView?.pasteFromPasteboard()
    }

    @objc func selectAll(_ sender: Any?) {
        if let field = editedText { return field.selectAll(sender) }
        activeWindow?.focusedView?.selectEverything()
    }

    @objc func clearBuffer(_ sender: Any?) {
        activeWindow?.focusedView?.clearBuffer()
    }

    @objc func find(_ sender: Any?) {
        activeWindow?.beginFind()
    }

    @objc func findNext(_ sender: Any?) {
        activeWindow?.findNext()
    }

    @objc func findPrevious(_ sender: Any?) {
        activeWindow?.findPrevious()
    }

    @objc func increaseFontSize(_ sender: Any?) {
        changeFontSize(by: 1)
    }

    @objc func decreaseFontSize(_ sender: Any?) {
        changeFontSize(by: -1)
    }

    private func changeFontSize(by delta: Double) {
        var updated = configuration
        let range = Configuration.Appearance.fontSizeRange
        updated.appearance.fontSize = min(max(configuration.appearance.fontSize + delta, range.lowerBound),
                                          range.upperBound)
        guard updated.appearance.fontSize != configuration.appearance.fontSize else { return }
        apply(updated)
        // The window is not the source of this change, so it has to be told.
        settingsController?.reload(from: updated)
    }

    @objc func about(_ sender: Any?) {
        NSApp.orderFrontStandardAboutPanel(options: [
            .credits: NSAttributedString(
                string: "A terminal that pays attention.\nMIT licensed. Built from ECMA-48 and xterm's ctlseqs, with no borrowed code.",
                attributes: [.font: NSFont.systemFont(ofSize: 11)]
            )
        ])
    }

    /// One release, as much of it as the check reads.
    private struct Release: Codable {
        let tagName: String
        let htmlURL: URL

        enum CodingKeys: String, CodingKey {
            case tagName = "tag_name"
            case htmlURL = "html_url"
        }
    }

    /// Check once a day from now on. Only the real launch calls this, so no
    /// proof ever goes online.
    func startAutomaticUpdateChecks() {
        // A bare binary has no version to compare, so it has nothing to ask.
        guard Bundle.main.bundleIdentifier != nil,
              UpdateCheck.version(from: currentVersion) != nil else { return }
        automaticUpdates = true
        scheduleUpdateChecks()
    }

    private func scheduleUpdateChecks() {
        updateTimer?.invalidate()
        updateTimer = nil
        guard automaticUpdates, configuration.behaviour.checkForUpdates else {
            availableUpdate = nil
            return
        }
        let cached = try? Data(contentsOf: updateStamp)
        availableUpdate = newer(cached.flatMap { try? JSONDecoder().decode(Release.self, from: $0) })
        checkIfDue()
        // Hourly, so a Mac that slept or an app left open is not a day late.
        updateTimer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in
            self?.checkIfDue()
        }
    }

    private func checkIfDue() {
        let stamped = (try? FileManager.default.attributesOfItem(atPath: updateStamp.path))?[.modificationDate]
        guard UpdateCheck.isDue(enabled: automaticUpdates && configuration.behaviour.checkForUpdates,
                                lastChecked: lastUpdateCheck ?? stamped as? Date, now: Date())
        else { return }
        // Stamped before asking, so a Mac that is offline also waits a day.
        lastUpdateCheck = Date()
        writeUpdateStamp((try? Data(contentsOf: updateStamp)) ?? Data())
        // Silent: a failure or "up to date" is nothing to interrupt anyone with.
        fetchLatestRelease { [weak self] latest, _ in
            if let latest { self?.remember(latest) }
        }
    }

    private func writeUpdateStamp(_ data: Data) {
        try? FileManager.default.createDirectory(at: Configuration.supportDirectory,
                                                 withIntermediateDirectories: true)
        try? data.write(to: updateStamp, options: .atomic)
    }

    private func remember(_ latest: Release) {
        guard automaticUpdates, configuration.behaviour.checkForUpdates else { return }
        writeUpdateStamp((try? JSONEncoder().encode(latest)) ?? Data())
        availableUpdate = newer(latest)
    }

    private var currentVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
    }

    private func newer(_ release: Release?) -> Release? {
        guard let release, release.htmlURL.scheme == "https",
              UpdateCheck.isNewer(release.tagName, than: currentVersion) else { return nil }
        return release
    }

    private func showUpdate(in window: TerminalWindow) {
        let tag = availableUpdate?.tagName
        window.pathBar.showUpdate(tag.map { $0.hasPrefix("v") ? String($0.dropFirst()) : $0 })
        window.pathBar.onUpdate = { [weak self] in
            if let url = self?.availableUpdate?.htmlURL { NSWorkspace.shared.open(url) }
        }
    }

    /// The newest release on GitHub, delivered on the main queue.
    private func fetchLatestRelease(_ done: @escaping (Release?, Error?) -> Void) {
        guard let url = URL(string: "https://api.github.com/repos/Davin-X/nymbra/releases/latest")
        else { return }
        var request = URLRequest(url: url)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 15
        updateSession.dataTask(with: request) { data, _, error in
            let release = data.flatMap { try? JSONDecoder().decode(Release.self, from: $0) }
            DispatchQueue.main.async { done(release, error) }
        }.resume()
    }

    /// The menu's check, which answers either way.
    @objc func checkForUpdates(_ sender: Any?) {
        fetchLatestRelease { [weak self] latest, error in
            self?.reportUpdate(latest: latest, error: error)
        }
    }

    private func reportUpdate(latest: Release?, error: Error?) {
        let current = currentVersion
        if let error {
            showUpdateAlert(title: "Could not check for updates",
                            detail: "GitHub could not be reached.\n\n\(error.localizedDescription)")
            return
        }
        guard let latest else {
            showUpdateAlert(title: "Could not check for updates",
                            detail: "GitHub's reply could not be read.")
            return
        }
        remember(latest)
        guard UpdateCheck.version(from: current) != nil else {
            showUpdateAlert(title: "Could not check for updates",
                            detail: "This build does not know its own version.")
            return
        }
        guard UpdateCheck.isNewer(latest.tagName, than: current) else {
            showUpdateAlert(title: "Nymbra is up to date",
                            detail: "You are running \(current), the newest release.")
            return
        }

        let offered = latest.tagName.hasPrefix("v") ? String(latest.tagName.dropFirst()) : latest.tagName
        let alert = NSAlert()
        alert.messageText = "Nymbra \(offered) is available"
        alert.informativeText = "You are running \(current). The download is not notarized; "
            + "the README explains the first launch."
        alert.addButton(withTitle: "Download")
        alert.addButton(withTitle: "Later")
        if alert.runModal() == .alertFirstButtonReturn {
            NSWorkspace.shared.open(latest.htmlURL)
        }
    }

    private func showUpdateAlert(title: String, detail: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }

    @objc func openProjectPage(_ sender: Any?) {
        guard let url = URL(string: "https://github.com/Davin-X/nymbra") else { return }
        NSWorkspace.shared.open(url)
    }

    /// Reveal the settings file, so "where do these settings live?" has an
    /// answer a person can look at.
    @objc func revealSettingsFile(_ sender: Any?) {
        flushPendingSave()
        if !FileManager.default.fileExists(atPath: Configuration.defaultURL.path) {
            try? configuration.save()
        }
        NSWorkspace.shared.activateFileViewerSelecting([Configuration.defaultURL])
    }
}
