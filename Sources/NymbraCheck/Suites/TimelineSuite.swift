import Foundation
import NymbraCore

/// The local command timeline: what a finished command records, what searching
/// finds, and that the file survives a round trip without ever being required.
func timelineSuite(_ h: Harness) {
    h.suite("timeline")

    let t0 = Date(timeIntervalSince1970: 1_700_000_000)
    func finished(_ command: String?, status: Int32?, seconds: Double,
                  directory: String?) -> CommandTimer.Finished {
        CommandTimer.Finished(status: status, seconds: seconds,
                              command: command, directory: directory)
    }

    // MARK: What the shell's marks record

    var timer = CommandTimer()
    _ = timer.note(.commandExecuted("git status"), directory: "/tmp", now: t0)
    h.equal(timer.note(.commandFinished(0), now: t0.addingTimeInterval(2)),
            CommandTimer.Finished(status: 0, seconds: 2,
                                  command: "git status", directory: "/tmp"),
            "a timed command keeps the line and the folder it started in")

    let timeline = CommandTimeline(limit: 3)
    h.expect(timeline.record(finished("  \n", status: 0, seconds: 1, directory: "/tmp")) == nil,
             "a bare Return is not a command worth keeping")
    h.expect(timeline.records.isEmpty, "and it is not recorded")
    h.expect(timeline.record(finished(" export TOKEN=x", status: 0, seconds: 1, directory: "/tmp")) == nil,
             "a command typed after a space is kept out of the history")
    h.expect(timeline.record(finished("make", status: 1, seconds: 4, directory: "~/src")) != nil,
             "a real command is recorded")

    // MARK: Newest first, and capped

    timeline.append(CommandRecord(command: "one", status: 0, seconds: 1,
                                  directory: "/a", finishedAt: t0))
    timeline.append(CommandRecord(command: "two", status: 1, seconds: 2,
                                  directory: "/b", finishedAt: t0.addingTimeInterval(10)))
    timeline.append(CommandRecord(command: "three", status: 0, seconds: 3,
                                  directory: "/c", finishedAt: t0.addingTimeInterval(20)))
    h.equal(timeline.records.map(\.command), ["three", "two", "one"],
            "newest first, and the oldest falls off the cap")

    // MARK: Search and filter

    let search = CommandTimeline(records: [
        CommandRecord(command: "git status", status: 0, seconds: 1,
                      directory: "/tmp/work", finishedAt: t0),
        CommandRecord(command: "make test", status: 1, seconds: 9,
                      directory: "/tmp/work", finishedAt: t0.addingTimeInterval(1)),
        CommandRecord(command: "sleep 2", status: nil, seconds: 2,
                      directory: "/Users/me", finishedAt: t0.addingTimeInterval(2)),
    ])
    h.equal(search.search("MAKE").map(\.command), ["make test"],
             "search ignores case in the command line")
    h.equal(search.search("tmp/work").count, 2,
             "search also finds the folder a command ran in")
    h.equal(search.search("").count, 3, "an empty search is everything")
    h.equal(search.search("", result: .succeeded).count, 1,
             "only a reported zero counts as success")
    h.equal(search.search("", result: .failed).map(\.command), ["make test"],
             "a non-zero status is a failure")
    h.expect(search.search("", result: .any).count == 3,
             "a command that reported no status is still in the history")
    h.expect(search.search("", result: .failed).contains { $0.status == nil } == false,
             "but it is not counted as a failure")

    // MARK: Saved, loaded, and never required

    let fileManager = FileManager.default
    let root = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("nymbra-timeline-suite-\(UUID().uuidString)")
    defer { try? fileManager.removeItem(at: root) }
    let url = root.appendingPathComponent("timeline.json")

    // MARK: Typing a record again

    h.equal(CommandTimeline.insertable("ls -l\n", bracketed: false), "ls -l",
            "a trailing line break is dropped, so nothing runs")
    h.equal(CommandTimeline.insertable("a\u{1B}[201~\rb\u{3}", bracketed: true), "a[201~b",
            "control characters are dropped")
    h.equal(CommandTimeline.insertable("one\ntwo", bracketed: true), "one\ntwo",
            "bracketed paste keeps the lines")
    h.equal(CommandTimeline.insertable("one\ntwo", bracketed: false), nil,
            "without it a second line would run the first")
    h.equal(CommandTimeline.insertable("\n", bracketed: true), nil, "nothing left to type")

    let saved = CommandTimeline(limit: 2, url: url)
    saved.append(CommandRecord(command: "first", status: 0, seconds: 1,
                               directory: "/one", finishedAt: t0))
    saved.append(CommandRecord(command: "second", status: 2, seconds: 2,
                               directory: "/two", finishedAt: t0.addingTimeInterval(1)))
    let loaded = CommandTimeline.load(from: url, limit: 2)
    h.equal(loaded.records.map(\.command), ["second", "first"],
            "the history round-trips through its file")
    h.equal(loaded.records.first?.status, 2, "the status survives")
    h.equal(loaded.records.first?.directory, "/two", "the folder survives")
    h.equal(loaded.records.first?.seconds, 2, "the duration survives")

    h.expect(CommandTimeline.load(from: root.appendingPathComponent("missing.json"))
        .records.isEmpty, "a missing file is an empty history")
    try? Data("not a timeline".utf8).write(to: url)
    h.expect(CommandTimeline.load(from: url).records.isEmpty,
             "a broken file is an empty history, not a failure to launch")
}
