import Foundation

/// One command the shell ran, as the shell reported it.
public struct CommandRecord: Codable, Equatable, Sendable {
    public var id: UUID
    /// The line as it was typed. Aliases are not expanded.
    public var command: String
    /// The exit status, or `nil` when the shell did not report one.
    public var status: Int32?
    public var seconds: Double
    /// The folder the command started in.
    public var directory: String?
    public var finishedAt: Date

    public init(id: UUID = UUID(), command: String, status: Int32?, seconds: Double,
                directory: String?, finishedAt: Date) {
        self.id = id
        self.command = command
        self.status = status
        self.seconds = seconds
        self.directory = directory
        self.finishedAt = finishedAt
    }
}

/// A local, searchable list of commands that finished.
///
/// Fed by the shell's own `C`→`D` marks (`CommandTimer`), so it records the
/// duration, status and folder the terminal could not otherwise know. Newest
/// first, capped, and written to one JSON file under Nymbra's support directory.
/// A missing or broken file is an empty history, never a failure to launch.
///
/// Mutable and meant for the main thread, like the rest of the app's state.
public final class CommandTimeline {
    /// Which finished commands to include.
    public enum Result: Sendable {
        case any
        case succeeded
        /// A non-zero exit status. A command that reported no status is neither
        /// a success nor a failure.
        case failed
    }

    public private(set) var records: [CommandRecord]
    public let limit: Int
    private let url: URL?

    public init(records: [CommandRecord] = [], limit: Int = 1_000, url: URL? = nil) {
        self.limit = max(0, limit)
        self.url = url
        self.records = Array(records.sorted { $0.finishedAt > $1.finishedAt }
            .prefix(self.limit))
    }

    /// Where the history lives, in the same support directory as the settings.
    public static var defaultURL: URL {
        Configuration.supportDirectory.appendingPathComponent("timeline.json")
    }

    /// Read the history. A missing or malformed file is an empty history.
    public static func load(from url: URL = defaultURL, limit: Int = 1_000) -> CommandTimeline {
        guard let data = try? Data(contentsOf: url),
              let records = try? JSONDecoder().decode([CommandRecord].self, from: data) else {
            return CommandTimeline(limit: limit, url: url)
        }
        return CommandTimeline(records: records, limit: limit, url: url)
    }

    /// Record a command the timer just finished. A bare Return has no command
    /// line, so there is nothing worth keeping and nothing is. A leading space is
    /// the shell's usual "keep this out of history", and is honoured.
    @discardableResult
    public func record(_ finished: CommandTimer.Finished, at date: Date = Date()) -> CommandRecord? {
        guard let line = finished.command, !line.hasPrefix(" "),
              case let command = line.trimmingCharacters(in: .whitespacesAndNewlines),
              !command.isEmpty else { return nil }
        let record = CommandRecord(command: command, status: finished.status,
                                   seconds: finished.seconds, directory: finished.directory,
                                   finishedAt: date)
        append(record)
        return record
    }

    public func append(_ record: CommandRecord) {
        records.insert(record, at: 0)
        if records.count > limit { records.removeLast(records.count - limit) }
        save()
    }

    /// Commands matching `query` in the command line or the folder, newest first.
    public func search(_ query: String = "", result: Result = .any) -> [CommandRecord] {
        let needle = query.trimmingCharacters(in: .whitespaces)
        return records.filter { record in
            switch result {
            case .any: break
            case .succeeded where record.status != 0: return false
            case .failed where record.status == nil || record.status == 0: return false
            default: break
            }
            guard !needle.isEmpty else { return true }
            return record.command.localizedCaseInsensitiveContains(needle)
                || (record.directory?.localizedCaseInsensitiveContains(needle) ?? false)
        }
    }

    /// What may be typed at a prompt from a recorded line, or `nil` when it
    /// cannot be typed without running it.
    ///
    /// A record is what a program's `OSC 133` mark claimed, so control
    /// characters are dropped. Without bracketed paste a line break is a Return.
    public static func insertable(_ command: String, bracketed: Bool) -> String? {
        var scalars = String.UnicodeScalarView()
        scalars.append(contentsOf: command.unicodeScalars.filter {
            $0 == "\n" || $0 == "\t" || $0.properties.generalCategory != .control
        })
        let text = String(scalars).trimmingCharacters(in: .newlines)
        guard !text.isEmpty, bracketed || !text.contains("\n") else { return nil }
        return text
    }

    /// Best effort: failing to save the history must not stop a command from
    /// having run, so the error is not raised at the person.
    private func save() {
        guard let url else { return }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try JSONEncoder().encode(records).write(to: url, options: .atomic)
        } catch {
            return
        }
    }
}
