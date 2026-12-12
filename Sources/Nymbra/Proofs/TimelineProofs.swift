import AppKit
import Foundation
import NymbraCore

// The command timeline, end to end: a real zsh reports three commands, and what
// the app records is what the shell said — line, status, duration, folder — and
// it is still there after being read back from disk.
//
// The store and its search are asserted in the harness. What only a real shell
// can prove is that the marks reach the store at all, with the right facts.

func runTimelineTest() -> Bool { // swiftlint:disable:this function_body_length
    guard access("/bin/zsh", X_OK) == 0 else {
        print("timeline-test\tskipped=true reason=no-zsh")
        return true
    }

    // The history is a file. Point Nymbra's whole support directory at a
    // temporary one, so the test cannot read or overwrite the real history.
    let fileManager = FileManager.default
    let root = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("nymbra-timeline-\(getpid())")
    defer { try? fileManager.removeItem(at: root) }

    // The shell's own startup files and history belong in the temporary
    // directory too, not in the home of whoever runs the test.
    let previousZDOTDIR = ProcessInfo.processInfo.environment["ZDOTDIR"]
    setenv("ZDOTDIR", root.path, 1)
    defer {
        if let previousZDOTDIR { setenv("ZDOTDIR", previousZDOTDIR, 1) } else { unsetenv("ZDOTDIR") }
    }

    let previous = ProcessInfo.processInfo.environment["NYMBRA_CONFIG"]
    setenv("NYMBRA_CONFIG", root.appendingPathComponent("config.json").path, 1)
    defer {
        if let previous {
            setenv("NYMBRA_CONFIG", previous, 1)
        } else {
            unsetenv("NYMBRA_CONFIG")
        }
    }

    _ = NSApplication.shared
    NSApp.setActivationPolicy(.prohibited)

    var configuration = Configuration()
    configuration.behaviour.shellIntegration = true
    configuration.shell.path = "/bin/zsh"

    let controller = AppController(configuration: configuration)
    guard let window = controller.start(),
          let terminal = window.panes.values.first?.terminal else {
        print("timeline-test\tFAIL: no window or no shell")
        return false
    }

    func pump(until arrived: () -> Bool, within timeout: Double) {
        let deadline = Date().addingTimeInterval(timeout)
        while !arrived() && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
    }

    // Three commands, each waited for: where the shell is, one that fails, and
    // one long enough that its duration is a real number rather than a race.
    terminal.send("cd /tmp\n")
    pump(until: { controller.timeline.records.count >= 1 }, within: 20)
    terminal.send("false\n")
    pump(until: { controller.timeline.records.count >= 2 }, within: 20)
    terminal.send("sleep 0.3\n")
    pump(until: { controller.timeline.records.count >= 3 }, within: 20)

    let records = controller.timeline.records
    let byCommand = records.reduce(into: [String: CommandRecord]()) { $0[$1.command] = $1 }

    let recorded = records.count == 3
    let lines = byCommand["cd /tmp"] != nil && byCommand["false"] != nil
        && byCommand["sleep 0.3"] != nil
    let statuses = byCommand["cd /tmp"]?.status == 0
        && byCommand["false"]?.status == 1
        && byCommand["sleep 0.3"]?.status == 0
    let duration = (byCommand["sleep 0.3"]?.seconds ?? 0) >= 0.25
    let directory = byCommand["false"]?.directory?.hasSuffix("/tmp") == true
        && byCommand["sleep 0.3"]?.directory?.hasSuffix("/tmp") == true
    let newestFirst = records.first?.command == "sleep 0.3"
        && records.last?.command == "cd /tmp"
    let searched = controller.timeline.search("FALSE").map(\.command) == ["false"]
    let failed = controller.timeline.search("", result: .failed).map(\.command) == ["false"]
    let succeeded = controller.timeline.search("", result: .succeeded).count == 2

    // Written, not merely held: reload the file the app would read at launch.
    let saved = CommandTimeline.load(from: CommandTimeline.defaultURL)
    let persisted = saved.records.count == 3 && saved.records.map(\.command) == records.map(\.command)

    // The viewer: opened from the menu action, driven with the keys a person
    // sends. Return types the line at the prompt and must not run it.
    controller.showCommandHistory(nil)
    let history = controller.commandHistoryController
    func press(_ keyCode: UInt16, _ characters: String) {
        NSApp.sendEvent(keyEvent(keyCode, characters, windowNumber: history?.window?.windowNumber ?? 0))
    }
    let rows = history?.visibleRows ?? []
    let listed = rows.count == 3 && rows.first?.hasPrefix("sleep 0.3") == true
        && rows.contains { $0.hasPrefix("false") && $0.contains("exit 1") }
    press(3, "false")
    let filtered = history?.visibleRows.count == 1
    press(36, "\r")
    func promptLine() -> String { terminal.screen.rowText(terminal.screen.cursor.row) }
    pump(until: { promptLine().hasSuffix("false") }, within: 10)
    RunLoop.main.run(until: Date().addingTimeInterval(0.5))
    let inserted = history?.isShowing == false && promptLine().hasSuffix("false")
        && controller.timeline.records.count == 3
    controller.showCommandHistory(nil)
    press(53, "\u{1B}")
    let viewer = listed && filtered && inserted && history?.isShowing == false

    // Focus needs a real app bundle and takes over the keyboard, so these two
    // run only from `make focus-test`, not in `make check`.
    var focused = true
    if CommandLine.arguments.contains("--focus") {
        NSApp.setActivationPolicy(.accessory)
        NSApp.activate(ignoringOtherApps: true)
        NSApp.windows.first { $0.isVisible && !($0 is NSPanel) }?.makeKeyAndOrderFront(nil)
        RunLoop.main.run(until: Date().addingTimeInterval(1))

        // Paste belongs to the search box while the panel is up, not to the shell.
        terminal.send("\u{15}")
        pump(until: { !promptLine().hasSuffix("false") }, within: 10)
        let home = NSApp.keyWindow
        let clipboard = NSPasteboard.general.string(forType: .string)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("sle", forType: .string)
        controller.showCommandHistory(nil)
        controller.paste(nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        let pasted = history?.visibleRows.count == 1 && !promptLine().hasSuffix("sle")
        NSPasteboard.general.clearContents()
        if let clipboard { NSPasteboard.general.setString(clipboard, forType: .string) }
        press(53, "\u{1B}")

        // Reopened while the panel already has the keyboard: the line still goes
        // to the window it was opened over, not to the newest one.
        controller.newWindow(nil)
        home?.makeKeyAndOrderFront(nil)
        controller.showCommandHistory(nil)
        controller.showCommandHistory(nil)
        press(36, "\r")
        pump(until: { promptLine().hasSuffix("sleep 0.3") }, within: 10)
        let homed = promptLine().hasSuffix("sleep 0.3")
        focused = pasted && homed
        print("focus-test\tpaste=\(flag(pasted)) window=\(flag(homed))")
    }

    print("timeline-test\trecords=\(flag(recorded)) "
        + "lines=\(flag(lines)) "
        + "status=\(flag(statuses)) "
        + "duration=\(flag(duration)) "
        + "directory=\(flag(directory)) "
        + "order=\(flag(newestFirst)) "
        + "search=\(flag(searched)) "
        + "filter=\(flag(failed && succeeded)) "
        + "saved=\(flag(persisted)) "
        + "viewer=\(flag(viewer))")
    if !viewer {
        print("timeline-test\trows=\(rows) filtered=\(filtered) prompt=\(promptLine())")
    }
    if !recorded {
        print("timeline-test\tsaw=\(records.map { "\($0.command) [\($0.status.map(String.init) ?? "?"), \($0.directory ?? "?")]" })")
    }

    for pane in window.panes.values { pane.terminal.terminate() }
    return recorded && lines && statuses && duration && directory && newestFirst
        && searched && failed && succeeded && persisted && viewer && focused
}
