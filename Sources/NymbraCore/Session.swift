import CoreGraphics
import Foundation

/// What a relaunch puts back: the windows, their tabs and splits, and the folder
/// each shell was in. Not what was running there, and not what was on screen.
public struct Session: Codable, Equatable, Sendable {
    public struct Tab: Codable, Equatable, Sendable {
        /// The name the person gave the tab, if they gave it one.
        public var title: String?
        public var root: PaneLayout.Node
        public var focused: PaneID
        /// Each pane's folder, by `PaneID.raw`. A pane whose shell had ended has none.
        public var directories: [Int: String]

        public init(title: String?, root: PaneLayout.Node, focused: PaneID,
                    directories: [Int: String]) {
            self.title = title
            self.root = root
            self.focused = focused
            self.directories = directories
        }

        /// The arrangement, or `nil` when the file names a pane twice or by a
        /// number the next split could not count on from.
        public var layout: PaneLayout? {
            guard let layout = PaneLayout(root: root),
                  layout.panes.allSatisfy({ (0..<Int(Int32.max)).contains($0.raw) }) else { return nil }
            return layout
        }
    }

    public struct Window: Codable, Equatable, Sendable {
        /// In strip order.
        public var tabs: [Tab]
        public var selected: Int
        /// Where the window was, in screen coordinates.
        public var frame: CGRect?

        public init(tabs: [Tab], selected: Int, frame: CGRect? = nil) {
            self.tabs = tabs
            self.selected = selected
            self.frame = frame
        }
    }

    public var windows: [Window]

    public init(windows: [Window]) {
        self.windows = windows
    }

    public static var defaultURL: URL {
        Configuration.supportDirectory.appendingPathComponent("session.json")
    }

    /// Read the session and delete the file, so a session that crashes Nymbra is
    /// tried once rather than at every launch. A missing or broken file is `nil`.
    public static func take(from url: URL) -> Session? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        try? FileManager.default.removeItem(at: url)
        guard let session = try? JSONDecoder().decode(Session.self, from: data),
              session.windows.allSatisfy({ window in
                  !window.tabs.isEmpty && window.tabs.allSatisfy { $0.layout != nil }
              }) else { return nil }
        return session
    }

    public func save(to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(to: url, options: .atomic)
    }
}
