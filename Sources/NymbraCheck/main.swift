import Foundation

// Entry point for the test harness. `make test` runs this.
//
// Add new suites here as the project grows.

let harness = Harness()

keyboardSuite(harness)
screenSuite(harness)
gridSuite(harness)
viewportSuite(harness)
findSuite(harness)
parserSuite(harness)
configurationSuite(harness)
settingsBackupSuite(harness)
attentionSuite(harness)
timelineSuite(harness)
sessionSuite(harness)
titleSuite(harness)
inputMethodSuite(harness)
paletteSuite(harness)
selectionSuite(harness)
shortcutSuite(harness)
ptySuite(harness)
paneLayoutSuite(harness)
promptStyleSuite(harness)
updateSuite(harness)

exit(harness.report())
