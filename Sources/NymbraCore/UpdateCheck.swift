import Foundation

/// Comparing the running build's version with a release tag.
///
/// Kept apart from the window that shows the answer, so "0.10.0 is newer than
/// 0.9.0" is a property of this file rather than of a click.
public enum UpdateCheck {
    /// Whether a day has passed since the last check. A last check in the
    /// future means the clock moved back, and counts as due.
    public static func isDue(enabled: Bool, lastChecked: Date?, now: Date) -> Bool {
        guard enabled else { return false }
        guard let lastChecked else { return true }
        let elapsed = now.timeIntervalSince(lastChecked)
        return elapsed < 0 || elapsed >= 86_400
    }

    /// The numbers a version is made of: `v0.2.0` and `0.2.0-test` both give
    /// `[0, 2, 0]`. A component that is not a number ends the version, which is
    /// why a suffix such as `-beta.1` does not change which release it is.
    public static func version(from text: String) -> [Int]? {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("v") || text.hasPrefix("V") { text.removeFirst() }
        var parts: [Int] = []
        for field in text.split(separator: ".") {
            let digits = field.prefix(while: { $0.isNumber })
            guard let number = Int(digits) else { break }
            parts.append(number)
        }
        return parts.isEmpty ? nil : parts
    }

    /// Whether `tag` names a later version than `current`. Missing components
    /// count as zero, so `0.2` and `0.2.0` are the same release. A tag that
    /// cannot be read as a version is never newer, and neither is one with a
    /// suffix: the release workflow publishes `v0.4.0-test` like any other.
    public static func isNewer(_ tag: String, than current: String) -> Bool {
        guard !tag.contains("-"), let offered = version(from: tag), let running = version(from: current) else {
            return false
        }
        for index in 0..<max(offered.count, running.count) {
            let theirs = index < offered.count ? offered[index] : 0
            let ours = index < running.count ? running[index] : 0
            if theirs != ours { return theirs > ours }
        }
        return false
    }
}
