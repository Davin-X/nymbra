import Foundation
import NymbraCore

/// Reading a release tag and deciding whether it is newer than this build.
/// The comparison is the only part of "Check for Updates" a headless test can
/// exercise; the request and the alert are the window's.
func updateSuite(_ h: Harness) {
    h.suite("update")

    h.equal(UpdateCheck.version(from: "v0.2.0"), [0, 2, 0], "a tag loses its v")
    h.equal(UpdateCheck.version(from: "0.2.0-test"), [0, 2, 0], "a suffix is not a version")
    h.equal(UpdateCheck.version(from: "nonsense"), nil, "words are not a version")

    h.expect(UpdateCheck.isNewer("v0.10.0", than: "0.9.0"),
             "0.10.0 is newer than 0.9.0, though it sorts earlier as text")
    h.expect(UpdateCheck.isNewer("v0.2.1-beta.1", than: "0.2.0"),
             "a prerelease of a later version is still later")
    h.expect(!UpdateCheck.isNewer("v0.2.0", than: "0.2.0"), "the same release is not newer")
    h.expect(!UpdateCheck.isNewer("v0.2", than: "0.2.0"), "a missing component is zero")
    h.expect(!UpdateCheck.isNewer("v0.2.0", than: "0.2.1"), "an older release is not newer")
    h.expect(!UpdateCheck.isNewer("nonsense", than: "0.2.0"), "an unreadable tag is never newer")

    let now = Date(timeIntervalSince1970: 1_000_000)
    let hoursAgo = { (hours: Double) in now.addingTimeInterval(-hours * 3600) }
    h.expect(UpdateCheck.isDue(enabled: true, lastChecked: nil, now: now), "never checked is due")
    h.expect(!UpdateCheck.isDue(enabled: true, lastChecked: hoursAgo(23), now: now), "23 hours is too soon")
    h.expect(UpdateCheck.isDue(enabled: true, lastChecked: hoursAgo(24), now: now), "a day later is due")
    h.expect(UpdateCheck.isDue(enabled: true, lastChecked: hoursAgo(-1), now: now), "a clock that moved back is due")
    h.expect(!UpdateCheck.isDue(enabled: false, lastChecked: nil, now: now), "off is never due")
}
