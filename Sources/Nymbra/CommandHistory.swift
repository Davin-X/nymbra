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
        guard timeline.records.isEmpty else { return "No matching commands" }
        return configuration.behaviour.shellIntegration
            ? "No commands recorded yet. Commands run in a new zsh tab appear here."
            : "No commands recorded yet. Turn on Shell integration in Settings → Behavior, "
                + "then open a new tab (zsh only)."
    }
    override var emptyHint: String { "Esc to close" }

    override func rows(matching query: String) -> [Row] {
        // shortcut: a button per row is only quick for a short list; use an NSTableView to show more.
        visibleRecords = Array(timeline.search(query).prefix(30))
        return visibleRecords.map { record in
            let line = record.command.split(whereSeparator: \.isNewline).joined(separator: " ⏎ ")
            var facts = [record.status.map { $0 == 0 ? "ok" : "exit \($0)" } ?? "no status",
                         record.seconds < 60 ? String(format: "%.1fs", record.seconds)
                             : "\(Int(record.seconds) / 60)m \(Int(record.seconds) % 60)s"]
            // Measured without the folder: the row's own truncation cuts that, never the command.
            let short = fitted(line, before: "  —  \(facts.joined(separator: " · "))")
            if let directory = record.directory {
                facts.append((directory as NSString).abbreviatingWithTildeInPath)
            }
            let tail = "  —  \(facts.joined(separator: " · "))"
            let when = DateFormatter.localizedString(from: record.finishedAt,
                                                     dateStyle: .medium, timeStyle: .short)
            return Row(title: short + tail,
                       tooltip: "\(record.command)\n\(facts.joined(separator: " · "))\n\(when)")
        }
    }

    /// Cut in the middle, only as far as the row needs: long commands often differ at the end.
    private func fitted(_ line: String, before tail: String) -> String {
        let font = NSFont.systemFont(ofSize: NSFont.systemFontSize)
        func fits(_ text: String) -> Bool { (text + tail).size(withAttributes: [.font: font]).width <= 460 }
        if line.count <= 120, fits(line) { return line }
        var keep = min(line.count / 2, 60)
        guard keep * 2 + 1 < line.count else { return line }
        while keep > 8, !fits("\(line.prefix(keep))…\(line.suffix(keep))") { keep -= 1 }
        return "\(line.prefix(keep))…\(line.suffix(keep))"
    }

    override func activate(_ index: Int) {
        guard visibleRecords.indices.contains(index) else { return }
        onInsert(visibleRecords[index].command)
    }
}
