import AppKit
import Foundation
import NymbraCore

/// Quit and relaunch, without the quitting: one controller saves two tabs, one of
/// them split, with a folder in each pane, and a second one opens them again.
func runRestoreTest(configuration: Configuration) -> Bool {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.prohibited)
    var quiet = configuration
    quiet.behaviour.confirmBeforeClosingRunningSession = false

    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("nymbra-restore-\(UUID().uuidString)")
        .appendingPathComponent("session.json")
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }

    func wait(_ seconds: Double, until done: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if done() { return true }
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        return done()
    }

    let before = AppController(configuration: quiet)
    guard let window = before.start(session: url), window.split(.sideBySide) else {
        print("restore-test\tFAIL: no window")
        return false
    }
    window.panes[window.focusedPane]?.terminal.send(Array("cd /usr/lib\n".utf8))
    let moved = wait(10) { window.session.tabs[0].directories.values.contains("/usr/lib") }
    let secondTab = window.newTab()
    window.selectPreviousTab()
    window.window.setFrame(NSRect(x: 120, y: 130, width: 700, height: 450), display: false)
    let frame = window.window.frame
    let saved = window.session
    before.saveSession()
    window.window.close()

    // A launch on which no shell will start must leave the file for the next one.
    let previous = ProcessInfo.processInfo.environment["NYMBRA_SPAWN"]
    setenv("NYMBRA_SPAWN", "/no/such/helper", 1)
    let dismissAlerts = Timer(timeInterval: 0.1, repeats: true) { _ in
        if NSApp.modalWindow != nil { NSApp.abortModal() }
    }
    RunLoop.main.add(dismissAlerts, forMode: .common)
    let broken = AppController(configuration: quiet)
    let failed = broken.start(session: url) == nil
    broken.saveSession()
    dismissAlerts.invalidate()
    if let previous { setenv("NYMBRA_SPAWN", previous, 1) } else { unsetenv("NYMBRA_SPAWN") }
    let kept = failed && (try? JSONDecoder().decode(Session.self, from: Data(contentsOf: url)))
        == Session(windows: [saved])

    let after = AppController(configuration: quiet)
    guard let restored = after.start(session: url) else {
        print("restore-test\tFAIL: nothing restored")
        return false
    }
    let same = wait(10) { restored.session == saved }
    let placed = restored.window.frame == frame && frame.size == NSSize(width: 700, height: 450)
    // Long enough for the background tab's shell to print its first prompt.
    _ = wait(2) { false }
    let quietTabs = restored.tabBar.tabs.allSatisfy { !restored.isUnread($0.identifier) }
    let splits = restored.split(.stacked) && restored.layout.count == 3
    let another = after.makeWindow()
    let apart = another.map { $0.window.frame.origin != restored.window.frame.origin } ?? false
    another?.window.close()
    // Saved on a monitor that is gone.
    var gone = saved
    gone.frame = NSRect(x: 90_000, y: 90_000, width: 700, height: 450)
    let stray = after.makeWindow(restoring: gone)
    let rescued = stray.map { window in
        window.window.frame.size == NSSize(width: 700, height: 450)
            && NSScreen.screens.contains { $0.frame.contains(window.window.frame) }
    } ?? false
    stray?.window.close()
    restored.window.close()

    let ok = moved && secondTab && saved.tabs.count == 2 && kept && same && placed && quietTabs && splits && apart && rescued
    print("restore-test\tmoved=\(flag(moved)) tabs=\(saved.tabs.count) same=\(flag(same)) placed=\(flag(placed)) "
        + "undotted=\(flag(quietTabs)) splits=\(flag(splits)) kept=\(flag(kept)) apart=\(flag(apart)) "
        + "rescued=\(flag(rescued)) \(ok ? "ok" : "FAIL")")
    return ok
}
