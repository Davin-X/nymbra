import AppKit
import NymbraCore

/// The command timeline as a searchable list. Choosing a row hands its command
/// line back to be typed at the prompt; nothing here runs it.
final class CommandHistoryController: CommandPaletteController {
    private let timeline: CommandTimeline
    private let onInsert: (String) -> Void
    private var visibleRecords: [CommandRecord] = []

    init(timeline: CommandTimeline, configuration: Configuration, onInsert: @escaping (String) -> Void) {
        self.timeline = timeline
        self.onInsert = onInsert
        super.init(commands: [], configuration: configuration) { _ in }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var panelTitle: String { "Command History" }
    override var searchPlaceholder: String { "Search commands and folders…" }
    override var keyHint: String { "↑ ↓ to navigate  ·  Return to insert  ·  Esc to close" }
    override var emptyTitle: String {
        timeline.records.isEmpty
            ? "No commands recorded yet. Set \"shellIntegration\": true under \"behaviour\" "
                + "in the settings file, then open a new tab (zsh only)."
            : "No matching commands"
    }
    override var emptyHint: String { "Esc to close" }

    override func rows(matching query: String) -> [Row] {
        // shortcut: a button per row is only quick for a short list; use an NSTableView to show more.
        visibleRecords = Array(timeline.search(query).prefix(100))
        return visibleRecords.map { record in
            let line = record.command.split(whereSeparator: \.isNewline).joined(separator: " ⏎ ")
            let short = line.count > 40 ? line.prefix(39) + "…" : Substring(line)
            var facts = [record.status.map { $0 == 0 ? "ok" : "exit \($0)" } ?? "no status",
                         record.seconds < 60 ? String(format: "%.1fs", record.seconds)
                             : "\(Int(record.seconds) / 60)m \(Int(record.seconds) % 60)s"]
            if let directory = record.directory {
                facts.append((directory as NSString).abbreviatingWithTildeInPath)
            }
            let when = DateFormatter.localizedString(from: record.finishedAt,
                                                     dateStyle: .medium, timeStyle: .short)
            return Row(title: "\(short)  —  \(facts.joined(separator: " · "))",
                       tooltip: "\(record.command)\n\(facts.joined(separator: " · "))\n\(when)")
        }
    }

    override func activate(_ index: Int) {
        guard visibleRecords.indices.contains(index) else { return }
        onInsert(visibleRecords[index].command)
    }
}
