import Foundation
import NymbraCore

/// What a relaunch reads back, and the files it must refuse.
func sessionSuite(_ h: Harness) {
    h.suite("session")

    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("nymbra-session-\(UUID().uuidString)")
        .appendingPathComponent("session.json")
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }

    func session(_ root: PaneLayout.Node) -> Session {
        Session(windows: [Session.Window(tabs: [
            Session.Tab(title: "deploy", root: root, focused: PaneID(2), directories: [0: "/tmp", 2: "/usr"])
        ], selected: 0, frame: CGRect(x: -10, y: 20, width: 900, height: 600))])
    }
    func roundTrip(_ session: Session) -> Session? {
        do { try session.save(to: url) } catch { return nil }
        return Session.take(from: url)
    }

    let good = session(.split(axis: .stacked, fraction: 0.3, first: .pane(PaneID(0)), second: .pane(PaneID(2))))
    h.expect(roundTrip(good) == good, "tabs, splits, folders, names and window frames survive the file")
    let unframed = Data(#"{"windows":[{"tabs":[],"selected":0}]}"#.utf8)
    h.expect((try? JSONDecoder().decode(Session.self, from: unframed)) != nil,
             "a session saved before frames were kept still reads")
    h.expect(Session.take(from: url) == nil, "a session is taken once, so a bad one cannot crash every launch")

    let twice = session(.split(axis: .stacked, fraction: 0.5, first: .pane(PaneID(2)), second: .pane(PaneID(2))))
    h.expect(roundTrip(twice) == nil, "one pane in two places is refused")
    h.expect(roundTrip(session(.pane(PaneID(Int.max)))) == nil, "a pane number with no next one is refused")
    h.expect(roundTrip(Session(windows: [Session.Window(tabs: [], selected: 0)])) == nil,
             "a window with no tabs is refused")

    try? Data("{ not json".utf8).write(to: url)
    h.expect(Session.take(from: url) == nil, "a broken file is no session")
}
