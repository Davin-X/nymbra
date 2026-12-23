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
    let saved = window.session
    before.saveSession()
    window.window.close()

    let after = AppController(configuration: quiet)
    guard let restored = after.start(session: url) else {
        print("restore-test\tFAIL: nothing restored")
        return false
    }
    let same = wait(10) { restored.session == saved }
    // Long enough for the background tab's shell to print its first prompt.
    _ = wait(2) { false }
    let quietTabs = restored.tabBar.tabs.allSatisfy { !restored.isUnread($0.identifier) }
    let splits = restored.split(.stacked) && restored.layout.count == 3
    restored.window.close()

    let ok = moved && secondTab && saved.tabs.count == 2 && same && quietTabs && splits
    print("restore-test\tmoved=\(flag(moved)) tabs=\(saved.tabs.count) same=\(flag(same)) "
        + "undotted=\(flag(quietTabs)) splits=\(flag(splits)) \(ok ? "ok" : "FAIL")")
    return ok
}
