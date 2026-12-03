import CPTY
import Darwin
import Foundation

/// A live terminal: a PTY, the parser that consumes its output, and the screen
/// those bytes describe.
///
/// Threading (docs/ARCHITECTURE.md): one reader thread blocks on the PTY master.
/// Its chunks are handed to `deliveryQueue` — the main queue in the application —
/// where the parser mutates the screen and `onUpdate` fires. The screen is
/// therefore only ever touched on one thread, which is why it needs no locking.
///
/// Chunks are coalesced: while one delivery is waiting for its turn on the
/// queue, further chunks join it rather than queueing deliveries of their own.
/// Under a flood (`cat` of a large file) that turns hundreds of parse-and-notify
/// rounds into one per turn of the main queue, so `onUpdate` — and everything
/// the window hangs off it — runs once for all of them.
public final class Terminal {
    public let screen: Screen
    public let parser: Parser
    public let master: Int32
    public let pid: pid_t
    /// The shell this terminal is running, as an absolute path.
    public let shellPath: String

    /// Called on `deliveryQueue` after output has been parsed.
    public var onUpdate: (() -> Void)?
    /// Called on `deliveryQueue` when the shell exits or the PTY reaches EOF.
    public var onExit: (() -> Void)?
    /// Called on `deliveryQueue` for a `BEL`.
    public var onBell: (() -> Void)?
    /// Called on `deliveryQueue` for a shell-integration mark (`OSC 133`), which
    /// is how the shell reports prompts, commands and exit statuses.
    public var onShellMark: ((ShellMark) -> Void)?

    private let ioQueue: DispatchQueue
    private let deliveryQueue: DispatchQueue
    private var started = false

    /// Writes block while the program is not reading, so they happen here, in
    /// order. `masterClosed` is only touched on this queue.
    private let writeQueue = DispatchQueue(label: "dev.nymbra.writer", qos: .userInteractive)
    private var masterClosed = false

    /// Guards `reaped`: once the shell is collected its pid may be reused, so it
    /// must not be signalled again.
    private let reapLock = NSLock()
    private var reaped = false

    /// Bytes read but not yet parsed, and whether a delivery is already queued
    /// to parse them. Shared between the reader thread and `deliveryQueue`.
    private let pendingLock = NSCondition()
    /// A flood faster than the parser makes the reader wait here, and the full
    /// PTY then makes the program wait.
    private static let pendingLimit = 256 * 1024
    private var pending: [UInt8] = []
    private var deliveryScheduled = false

    /// Spawn `shell` — or the user's login shell — in a `size` grid.
    ///
    /// The grid is one value rather than two integers so that the rows and the
    /// columns cannot be handed over in the wrong order; see `GridSize`.
    ///
    /// May be constructed at any time, including with AppKit already running and
    /// other shells live: shells are started with `posix_spawn`, so this process
    /// is never forked (ADR-0007). That is what makes more than one window, and
    /// later more than one pane, possible at all.
    public init(
        size: GridSize,
        shell: String? = nil,
        deliveryQueue: DispatchQueue = .main,
        integration: ShellIntegration? = nil,
        workingDirectory: String? = nil
    ) throws {
        // A directory that has gone since it was asked about is not a reason to
        // fail: the shell starts in the default one instead.
        let directory = workingDirectory.flatMap { path -> String? in
            var isDirectory: ObjCBool = false
            return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory)
                && isDirectory.boolValue ? path : nil
        }
        self.shellPath = resolveShell(shell)
        let pty = try spawnShell(rows: size.rows, cols: size.cols, shell: shell,
                                 workingDirectory: directory, integration: integration)
        let screen = Screen(rows: size.rows, cols: size.cols)
        self.master = pty.master
        self.pid = pty.pid
        self.screen = screen
        self.parser = Parser(screen: screen)
        self.deliveryQueue = deliveryQueue
        self.ioQueue = DispatchQueue(label: "dev.nymbra.reader", qos: .userInteractive)
    }

    /// Begin reading the PTY. Safe to call more than once.
    public func start() {
        guard !started else { return }
        started = true
        parser.onResponse = { [weak self] bytes in self?.send(bytes) }
        parser.onBell = { [weak self] in self?.onBell?() }
        parser.onShellMark = { [weak self] mark in self?.onShellMark?(mark) }
        // The loop keeps the terminal alive until end of file, which is what makes
        // it safe to close `master` afterwards and nowhere else.
        ioQueue.async { [weak self] in self?.readLoop() }
    }

    private func readLoop() {
        var chunk = [UInt8](repeating: 0, count: 16 * 1024)
        while true {
            let count = ptyRead(master, into: &chunk)
            if count <= 0 { break }
            pendingLock.lock()
            while pending.count >= Self.pendingLimit { pendingLock.wait() }
            pending.append(contentsOf: chunk[0..<count])
            let schedule = !deliveryScheduled
            deliveryScheduled = true
            pendingLock.unlock()
            if schedule {
                deliveryQueue.async { [weak self] in self?.deliverPending() }
            }
        }
        reap()
        deliveryQueue.async { [self] in
            isRunning = false
            onExit?()
            // Nothing uses `master` once `isRunning` is false, and writes queued
            // before this run first, so no write can reach a reused descriptor.
            writeQueue.async { [self] in
                masterClosed = true
                close(master)
            }
        }
    }

    /// Wait for the shell to end, then collect it. The wait leaves it
    /// uncollected, so `terminate` can still signal it safely meanwhile.
    private func reap() {
        var info = siginfo_t()
        while waitid(P_PID, id_t(pid), &info, WEXITED | WNOWAIT) == -1 && errno == EINTR {}
        reapLock.lock()
        var status: Int32 = 0
        _ = waitpid(pid, &status, WNOHANG)
        reaped = true
        reapLock.unlock()
    }

    /// Parse everything read since the last delivery, then say so once.
    ///
    /// The exit notification is queued after the reader's last delivery, so on
    /// a serial queue every byte is parsed before `onExit` runs.
    private func deliverPending() {
        pendingLock.lock()
        let bytes = pending
        pending.removeAll(keepingCapacity: true)
        deliveryScheduled = false
        pendingLock.signal()
        pendingLock.unlock()
        guard !bytes.isEmpty else { return }
        parser.feed(bytes)
        onUpdate?()
    }

    /// True until the shell exits or the PTY reaches end of file.
    public private(set) var isRunning = true

    /// True when something other than the shell itself holds the terminal's
    /// foreground — a command still running, which is worth confirming before a
    /// window is closed.
    ///
    /// The shell is the session leader and its own process group, and a child job
    /// takes the foreground group. Comparing the two is the POSIX way to ask
    /// whether the shell is busy. A shell without job control never changes the
    /// foreground group, so this answers `false` there; that is the honest
    /// answer rather than a bug, and it is why the confirmation is a courtesy
    /// rather than a guarantee.
    public var hasForegroundJob: Bool {
        foregroundJob != nil
    }

    // MARK: - Where it is, and what it is running

    /// The process group in the terminal's foreground, when it is not the shell.
    private var foregroundJob: pid_t? {
        guard isRunning else { return nil }
        let group = tcgetpgrp(master)
        return group > 0 && group != pid ? group : nil
    }

    /// The program in the foreground, when it is not the shell itself: `vim`,
    /// `npm`, `ssh`. `nil` while the shell is at its prompt. Read from the
    /// kernel, so it works whether or not shell integration is on.
    public var foregroundProgram: String? {
        guard isRunning, let job = foregroundJob else { return nil }
        var buffer = [CChar](repeating: 0, count: 256)
        guard cpty_process_name(job, &buffer, buffer.count) == 0 else { return nil }
        let name = String(cString: buffer)
        return name.isEmpty ? nil : name
    }

    /// Where the shell is. What the shell reported with `OSC 7` wins (it is the
    /// only right answer over `ssh`); otherwise the kernel is asked for the
    /// shell's working directory, the way Terminal.app does — so a tab knows its
    /// folder with shell integration off.
    public var currentDirectory: String? {
        // Another machine's folder counts only while something, such as `ssh`,
        // is still in the foreground; after that it is left over.
        if let reported = screen.reportedDirectory,
           foregroundProgram != nil || Self.isThisMachine(screen.reportedHost) { return reported }
        guard isRunning else { return nil }
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        guard cpty_process_cwd(pid, &buffer, buffer.count) == 0 else { return nil }
        return String(cString: buffer)
    }

    static func isThisMachine(_ host: String) -> Bool {
        var buffer = [CChar](repeating: 0, count: 256)
        gethostname(&buffer, buffer.count - 1)
        let short = { (name: String) in name.lowercased().prefix { $0 != "." } }
        return host.isEmpty || host.lowercased() == "localhost"
            || short(host) == short(String(cString: buffer))
    }

    // MARK: - Input

    public func send(_ bytes: [UInt8]) {
        guard isRunning else { return }
        // shortcut: what waits to be written is not capped; cap it if a stuck
        // program ever collects enough pasted text to matter.
        writeQueue.async { [self] in
            if !masterClosed { ptyWrite(master, bytes) }
        }
    }

    public func send(_ text: String) {
        send(Array(text.utf8))
    }

    /// Resize both the model and the PTY, so the shell sees `SIGWINCH` and knows
    /// the new dimensions. Call on the delivery queue.
    ///
    /// Takes one `GridSize`, not a pair of integers: this is the seam where a
    /// transposed pair silently misinforms every program that formats to the
    /// terminal's width.
    public func resize(_ size: GridSize) {
        guard size.rows != screen.rows || size.cols != screen.cols else { return }
        screen.resize(rows: size.rows, cols: size.cols)
        if isRunning { ptyResize(master, rows: size.rows, cols: size.cols) }
    }

    /// Ask a shell waiting at its prompt to look at the prompt style again.
    /// A shell that does not listen ignores `SIGWINCH`.
    public func redrawPrompt() {
        // Only zsh: other shells may print their prompt again when signalled.
        guard ShellIntegration.supports(shell: shellPath), isRunning, !hasForegroundJob
        else { return }
        reapLock.lock()
        defer { reapLock.unlock() }
        if !reaped { kill(pid, SIGWINCH) }
    }

    /// Hang up on the shell, and kill it if it is still there two seconds later.
    public func terminate() {
        start()     // without a reader, nothing would collect the shell
        signalShell(SIGHUP)
        DispatchQueue.global().asyncAfter(deadline: .now() + 2) { [self] in signalShell(SIGKILL) }
    }

    // shortcut: a background program that keeps the terminal open after the shell
    // ends keeps `master` open too, until that program exits.
    private func signalShell(_ signal: Int32) {
        reapLock.lock()
        defer { reapLock.unlock() }
        if !reaped { killpg(pid, signal) }
    }
}
