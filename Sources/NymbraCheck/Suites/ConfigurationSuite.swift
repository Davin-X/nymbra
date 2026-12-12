import Foundation
import NymbraCore

/// Settings: defaults, the round trip, and — the part that matters — that no
/// configuration file can stop the app from starting.
func configurationSuite(_ h: Harness) {
    h.suite("configuration")

    // MARK: Defaults

    let defaults = Configuration()
    h.equal(defaults.behaviour.scrollbackLines, 10_000, "scrollback defaults to 10 000 lines")
    h.equal(defaults.behaviour.cursorShape, .block, "the cursor defaults to a block")
    h.equal(defaults.behaviour.cursorBlinks, true, "the cursor blinks by default")
    h.equal(defaults.behaviour.confirmBeforeClosingRunningSession, true,
            "closing a session that is still running is confirmed by default")
    h.equal(defaults.behaviour.shellIntegration, false,
            "shell integration is off until it is asked for")
    h.equal(defaults.behaviour.checkForUpdates, true, "the daily update check is on until turned off")
    h.equal(defaults.behaviour.notifyAfterSeconds, 10,
            "a finished command is announced once it has taken ten seconds")
    h.equal(defaults.colours.preset, .dark, "the default preset is dark")
    h.equal(defaults.appearance.fontSize, 13, "the default font size is 13pt")
    h.equal(defaults.appearance.fontFamily, "Menlo", "the default font is Menlo")
    h.equal(defaults.shell.path, nil, "the shell defaults to $SHELL, not a hardcoded path")
    h.expect(defaults.isNormalised, "the defaults need no repair")

    if ProcessInfo.processInfo.environment["NYMBRA_CONFIG"] == nil {
        h.expect(Configuration.defaultURL.path.hasSuffix("Nymbra/config.json"),
                 "the default location is Application Support/Nymbra/config.json")
    }

    // MARK: A file that is not there

    let missing = Configuration.load(from: tempURL())
    h.equal(missing.configuration, defaults, "a missing file is the defaults")
    h.equal(missing.isClean, true, "a missing file is not worth a warning")

    // MARK: The round trip

    var edited = Configuration()
    edited.appearance.fontFamily = "SF Mono"
    edited.appearance.fontSize = 16
    edited.colours.preset = .highContrast
    edited.colours.overrides["red"] = "#ff0000"
    edited.behaviour.cursorShape = .bar
    edited.behaviour.cursorBlinks = false
    edited.behaviour.scrollbackLines = 500
    edited.behaviour.shellIntegration = true
    edited.behaviour.notifyAfterSeconds = 30
    edited.shell.path = "/bin/dash"

    let saved = tempURL()
    do {
        try edited.save(to: saved)
        let reloaded = Configuration.load(from: saved)
        h.equal(reloaded.configuration, edited, "a configuration survives a save and a load")
        h.equal(reloaded.isClean, true, "a configuration we wrote loads without complaint")

        let text = try String(contentsOf: saved, encoding: .utf8)
        h.expect(text.hasSuffix("\n"), "the file ends in a newline, because it is a text file")
        h.expect(text.contains("\n  \"appearance\""), "it is pretty-printed, so a diff is readable")
        try FileManager.default.removeItem(at: saved)
    } catch {
        h.expect(false, "writing a configuration to a temporary file")
    }

    let broken = tempURL()
    let backup = broken.appendingPathExtension("bak")
    do {
        try Data(#"{"colours": {"preset": "paper"},}x"#.utf8).write(to: broken)
        try Configuration().save(to: broken)
        h.equal(try String(contentsOf: backup, encoding: .utf8), #"{"colours": {"preset": "paper"},}x"#,
                "saving over a file that does not parse keeps a copy of it")
        try Configuration().save(to: broken)
        h.expect(try String(contentsOf: backup, encoding: .utf8).hasSuffix("x"),
                 "a later save of a good file leaves that copy alone")
        try FileManager.default.removeItem(at: broken)
        try FileManager.default.removeItem(at: backup)
    } catch {
        h.expect(false, "saving over a broken configuration")
    }

    // MARK: Reset

    var editedSections = Configuration()
    editedSections.appearance.fontSize = 20
    editedSections.colours.preset = .light
    h.equal(editedSections.differingSections(from: defaults), ["Appearance", "Colours"],
            "Reset can say which sections it would discard")
    h.equal(defaults.differingSections(from: defaults), [],
            "Reset on an unedited configuration reports nothing to discard")
    h.equal(Configuration().differingSections(from: editedSections), ["Appearance", "Colours"],
            "the difference does not depend on which way round it is compared")

    let resettable = tempURL()
    do {
        try edited.save(to: resettable)
        try Configuration.reset(at: resettable)
        h.equal(Configuration.load(from: resettable).configuration, defaults,
                "reset puts the defaults back")

        // Reset must also work when there was never a file to begin with.
        let absent = tempURL()
        try Configuration.reset(at: absent)
        h.equal(Configuration.load(from: absent).configuration, defaults,
                "reset creates the file when none exists")
        try FileManager.default.removeItem(at: absent)
        try FileManager.default.removeItem(at: resettable)
    } catch {
        h.expect(false, "resetting a configuration")
    }

    // MARK: Files a person could plausibly write

    withConfiguration(#"{"appearance": {"fontSize": 16}}"#) { result in
        h.equal(result.configuration.appearance.fontSize, 16, "a setting that is present is applied")
        h.equal(result.configuration.appearance.fontFamily, "Menlo", "a missing sibling keeps its default")
        h.equal(result.configuration.behaviour, Configuration.Behaviour(), "a missing section keeps its defaults")
        h.equal(result.configuration.shell, Configuration.Shell(), "a missing section keeps its defaults")
        h.equal(result.isClean, true, "a partial file is not a problem")
    }

    withConfiguration(#"{"futureThing": {"a": 1}, "appearance": {"fontSize": 15}}"#) { result in
        h.equal(result.configuration.appearance.fontSize, 15, "a known setting still applies")
        h.equal(result.warnings.count, 1, "an unknown setting is reported once")
        h.expect(result.warnings.first?.contains("futureThing") == true, "the warning names the setting")
    }

    withConfiguration(#"{"shell": {"path": "/opt/homebrew/bin/fish"}}"#) { result in
        h.equal(result.configuration.shell.path, "/opt/homebrew/bin/fish", "an absolute shell path is kept")
        h.equal(result.isClean, true, "an absolute shell path is not a problem")
    }

    // MARK: Files that are wrong, and must still not stop the app

    var unreadable = defaults
    unreadable.behaviour.checkForUpdates = false
    withConfiguration("{not json") { result in
        h.equal(result.configuration, unreadable, "invalid JSON falls back to the defaults, asking nobody")
        h.equal(result.warnings.count, 1, "invalid JSON is reported")
    }

    withConfiguration(#"{"behaviour":{"checkForUpdates":"false"}}"#) { result in
        h.equal(result.configuration.behaviour.checkForUpdates, false, "an unreadable off switch stays off")
    }

    withConfiguration("[1, 2, 3]") { result in
        h.equal(result.configuration, unreadable, "a JSON array is not a configuration")
        h.equal(result.warnings.count, 1, "a JSON array is reported")
    }

    withConfiguration(#"{"appearance": {"fontSize": 0.5}}"#) { result in
        h.equal(result.configuration.appearance.fontSize, 6, "a font size below the range is clamped up")
        h.equal(result.warnings.count, 1, "clamping a font size is reported")
    }

    withConfiguration(#"{"appearance": {"fontSize": 1000}}"#) { result in
        h.equal(result.configuration.appearance.fontSize, 72, "a font size above the range is clamped down")
        h.equal(result.warnings.count, 1, "clamping a font size is reported")
    }

    withConfiguration(#"{"behaviour": {"scrollbackLines": -5}}"#) { result in
        h.equal(result.configuration.behaviour.scrollbackLines, 0, "a negative scrollback is clamped to nothing")
        h.equal(result.warnings.count, 1, "clamping the scrollback is reported")
    }

    withConfiguration(#"{"behaviour": {"notifyAfterSeconds": -5}}"#) { result in
        h.equal(result.configuration.behaviour.notifyAfterSeconds, 0,
                "a negative notification threshold clamps to never, the quiet end of the range")
        h.equal(result.warnings.count, 1, "clamping the notification threshold is reported")
    }

    withConfiguration(#"{"behaviour": {"notifyAfterSeconds": 999999}}"#) { result in
        h.equal(result.configuration.behaviour.notifyAfterSeconds, 86_400,
                "an absurd notification threshold is clamped to a day")
        h.equal(result.warnings.count, 1, "clamping the notification threshold is reported")
    }

    // Note the `##` delimiters: `"#` would otherwise end the raw string.
    withConfiguration(##"{"colours": {"overrides": {"red": "#ff0000", "chartreuse": "#00ff00", "blue": "nothex"}}}"##) { result in
        h.equal(result.configuration.colours.overrides, ["red": "#ff0000"],
                "only colour overrides we can actually use survive")
        h.equal(result.warnings.count, 2, "each rejected colour override is reported")
    }

    withConfiguration(#"{"shell": {"path": "zsh"}}"#) { result in
        h.equal(result.configuration.shell.path, nil, "a relative shell path is refused")
        h.equal(result.warnings.count, 1, "a relative shell path is reported")
    }

    withConfiguration(#"{"keyboard": {"overrides": {"paste": "cmd+v", "copy": "cmd + c"}}}"#) { result in
        h.equal(result.configuration.keyboard.overrides, ["paste": "cmd+v"],
                "only shortcut-shaped overrides survive")
        h.equal(result.warnings.count, 1, "a rejected shortcut is reported")
    }

    // MARK: Shell integration

    // The setting is the only thing standing between a user and a rearranged
    // shell startup, so both halves are checked: that "off" writes nothing at
    // all, and that "on" writes every file zsh asks for by name — a file left
    // out is one of the user's own that would never run.
    let support = tempDirectory()
    let generated = support.appendingPathComponent("shell")
    defer { try? FileManager.default.removeItem(at: support) }

    h.expect(Configuration().shellIntegration(in: support, userZDOTDIR: "/tmp/user") == nil,
             "with the setting off there is no integration to start a shell with")
    h.expect(!FileManager.default.fileExists(atPath: generated.path),
             "and nothing is written for it")

    var wanting = Configuration()
    wanting.behaviour.shellIntegration = true
    let integration = wanting.shellIntegration(in: support, userZDOTDIR: "/tmp/user")
    h.expect(integration != nil, "with the setting on, an integration comes back")
    h.equal(integration?.environment["ZDOTDIR"] ?? "", generated.path,
            "the shell is pointed at Nymbra's own directory")
    h.equal(integration?.environment["NYMBRA_USER_ZDOTDIR"] ?? "", "/tmp/user",
            "and told where the real startup files are, so they still run")

    for name in ShellIntegration.startupFiles + ["nymbra.zsh"] {
        h.expect(FileManager.default.fileExists(atPath: generated.appendingPathComponent(name).path),
                 "\(name) is generated, so zsh reads ours and the user's own is not skipped")
    }

    let zshrc = (try? String(contentsOf: generated.appendingPathComponent(".zshrc"),
                             encoding: .utf8)) ?? ""
    // `NYMBRA_USER_ZDOTDIR` rather than the literal path: which directory the
    // user's own startup lives in is settled in the shell, at the moment, not
    // here — and the check above pins what it is set to.
    h.expect(zshrc.contains("NYMBRA_USER_ZDOTDIR") && zshrc.contains("/.zshrc"),
             "the generated .zshrc loads the user's own .zshrc, wherever it is")
    h.expect(zshrc.contains("${ZDOTDIR}/nymbra.zsh"),
             "and then the snippet, which is the only part that sends a mark")

    // Nymbra started from a Nymbra shell inherits the generated directory as
    // ZDOTDIR; taken for the user's own, the generated .zshenv sources itself.
    let inherited = ["ZDOTDIR", "NYMBRA_USER_ZDOTDIR"].map {
        ($0, ProcessInfo.processInfo.environment[$0])
    }
    setenv("ZDOTDIR", generated.path, 1)
    for (outer, expected) in [("/tmp/user", "/tmp/user"), (generated.path, NSHomeDirectory())] {
        setenv("NYMBRA_USER_ZDOTDIR", outer, 1)
        h.equal(wanting.shellIntegration(in: support)?.environment["NYMBRA_USER_ZDOTDIR"] ?? "",
                expected, "a nested launch finds the real startup files, not the generated ones")
    }
    unsetenv("NYMBRA_USER_ZDOTDIR")
    h.equal(wanting.shellIntegration(in: support)?.environment["NYMBRA_USER_ZDOTDIR"] ?? "",
            NSHomeDirectory(), "and so does one that lost NYMBRA_USER_ZDOTDIR")
    setenv("NYMBRA_USER_ZDOTDIR", "/tmp/user", 1)
    // A ZDOTDIR chosen by hand inside a Nymbra shell is still the user's.
    setenv("ZDOTDIR", "/tmp/chosen", 1)
    h.equal(wanting.shellIntegration(in: support)?.environment["NYMBRA_USER_ZDOTDIR"] ?? "",
            "/tmp/chosen", "an inherited ZDOTDIR that is not generated is kept")
    for (name, value) in inherited {
        if let value { setenv(name, value, 1) } else { unsetenv(name) }
    }

    // A real zsh, because it is macOS's /etc/zshrc that moves the history.
    let home = tempDirectory()
    defer { try? FileManager.default.removeItem(at: home) }
    try? FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    for (userRC, expected) in [("", home.path + "/.zsh_history"),
                               ("HISTFILE=/tmp/mine", "/tmp/mine")] {
        try? userRC.write(to: home.appendingPathComponent(".zshrc"), atomically: true, encoding: .utf8)
        let zsh = Process(), output = Pipe()
        zsh.executableURL = URL(fileURLWithPath: "/bin/zsh")
        zsh.arguments = ["-i", "-c", "print -r -- $HISTFILE"]
        zsh.environment = ["HOME": home.path, "ZDOTDIR": generated.path,
                           "NYMBRA_USER_ZDOTDIR": home.path]
        zsh.standardInput = FileHandle.nullDevice
        zsh.standardOutput = output
        zsh.standardError = FileHandle.nullDevice
        try? zsh.run()
        let printed = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        zsh.waitUntilExit()
        h.equal(printed.split(separator: "\n").last.map(String.init) ?? "", expected,
                "the history stays in the user's own file")
    }

    // A user whose `.zshenv` moves ZDOTDIR still gets their files, and Nymbra's.
    let moved = home.appendingPathComponent("moved"), config = moved.appendingPathComponent("cfg")
    try? FileManager.default.createDirectory(at: config, withIntermediateDirectories: true)
    for (name, text) in [(".zshenv", "export ZDOTDIR=$HOME/cfg"),
                         ("cfg/.zprofile", "PROFILE=ran"),
                         ("cfg/.zshrc", "RC=$ZDOTDIR")] {
        try? text.write(to: moved.appendingPathComponent(name), atomically: true, encoding: .utf8)
    }
    let zsh = Process(), output = Pipe()
    zsh.executableURL = URL(fileURLWithPath: "/bin/zsh")
    zsh.arguments = ["-l", "-i", "-c",
                     "print -r -- $PROFILE $RC ${+functions[__nymbra_encode]} $ZDOTDIR $NYMBRA_USER_ZDOTDIR"]
    zsh.environment = ["HOME": moved.path, "ZDOTDIR": generated.path,
                       "NYMBRA_USER_ZDOTDIR": moved.path]
    zsh.standardInput = FileHandle.nullDevice
    zsh.standardOutput = output
    zsh.standardError = FileHandle.nullDevice
    try? zsh.run()
    let printed = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    zsh.waitUntilExit()
    h.equal(printed.split(separator: "\n").last.map(String.init) ?? "",
            "ran \(config.path) 1 \(config.path) \(config.path)",
            "a ZDOTDIR set by the user's .zshenv is followed without losing the marks")

    // The generated folder is only for starting up.
    for userFolder in [home.path, repoless(home)] {
        let zsh = Process(), output = Pipe()
        zsh.executableURL = URL(fileURLWithPath: "/bin/zsh")
        zsh.arguments = ["-i", "-c", "print -r -- ${ZDOTDIR-unset}"]
        zsh.environment = ["HOME": home.path, "ZDOTDIR": generated.path,
                           "NYMBRA_USER_ZDOTDIR": userFolder]
        zsh.standardInput = FileHandle.nullDevice
        zsh.standardOutput = output
        zsh.standardError = FileHandle.nullDevice
        try? zsh.run()
        let printed = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        zsh.waitUntilExit()
        h.equal(printed.split(separator: "\n").last.map(String.init) ?? "",
                userFolder == home.path ? "unset" : userFolder,
                "ZDOTDIR is the user's again, so tools edit their own .zshrc")
    }

    // A real zsh draws each prompt inside and outside a repository.
    let repo = home.appendingPathComponent("repo")
    @discardableResult
    func git(_ arguments: [String]) -> String {
        let git = Process(), output = Pipe()
        git.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        git.arguments = ["-c", "user.name=t", "-c", "user.email=t@t.invalid",
                         "-c", "commit.gpgsign=false", "-c", "core.hooksPath=/dev/null"] + arguments
        git.standardOutput = output
        try? git.run()
        let printed = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        git.waitUntilExit()
        return printed.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    git(["init", "-q", "-b", "a.b|%n)", repo.path])
    git(["-C", repo.path, "commit", "-q", "--allow-empty", "-m", "t"])
    try? "".write(to: home.appendingPathComponent(".zshrc"), atomically: true, encoding: .utf8)
    func drawn(_ style: PromptStyle, in folder: URL, marks: Bool = false,
               before: String = "") -> String {
        var configuration = Configuration()
        configuration.behaviour.shellIntegration = marks
        configuration.appearance.promptStyle = style.rawValue
        configuration.appearance.promptStyleApplied = true
        let integration = configuration.shellIntegration(in: support, userZDOTDIR: home.path)
        let zsh = Process(), output = Pipe()
        zsh.executableURL = URL(fileURLWithPath: "/bin/zsh")
        zsh.arguments = ["-i", "-c", before + "for f in $precmd_functions; do $f; done; "
            + "print -r -- \"${(%%)PROMPT}\""]
        var environment = integration?.environment ?? [:]
        environment["HOME"] = home.path
        environment["NYMBRA_USER_ZDOTDIR"] = home.path
        zsh.environment = environment
        zsh.currentDirectoryURL = folder
        zsh.standardInput = FileHandle.nullDevice
        zsh.standardOutput = output
        zsh.standardError = output
        try? zsh.run()
        let printed = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        zsh.waitUntilExit()
        return printed.replacingOccurrences(of: "\u{1B}\\[[0-9;]*m", with: "",
                                            options: .regularExpression)
    }
    for style in PromptStyle.allCases {
        let outside = drawn(style, in: home), inside = drawn(style, in: repo)
        h.expect(outside.hasSuffix(" \n"), "\(style.rawValue) leaves room before the cursor")
        h.expect(!outside.contains("git:") && !outside.contains("on ") && !outside.contains("› ›")
                 && !outside.contains("%"), "\(style.rawValue) draws no branch leftovers")
        if style != .robbyrussell && style != .kali {
            h.expect(inside.contains("a.b|%n)"), "\(style.rawValue) prints the branch as it is")
        }
    }

    let unborn = home.appendingPathComponent("unborn")
    git(["init", "-q", "-b", "fresh", unborn.path])
    h.expect(drawn(.git, in: unborn).contains("git:(fresh)"), "a repository with no commit names its branch")
    git(["-C", repo.path, "checkout", "-q", "--detach"])
    let head = git(["-C", repo.path, "rev-parse", "--short", "HEAD"])
    h.expect(drawn(.git, in: repo).contains("git:(\(head))"), "a detached HEAD shows its commit")
    git(["-C", repo.path, "checkout", "-q", "a.b|%n)"])

    try? "setopt nounset".write(to: home.appendingPathComponent(".zshrc"),
                                atomically: true, encoding: .utf8)
    let strict = drawn(.git, in: repo, marks: true,
                       before: "for f in $preexec_functions; do $f ls; done; ")
    h.expect(strict.contains("git:(a.b|%n)") && strict.contains("133;C")
             && !strict.contains("parameter not set"), "integration loads under nounset")

    // A shell that is already running follows the setting, and gets its own
    // prompt back when the style is turned off.
    var live = Configuration()
    live.behaviour.shellIntegration = true
    let running = live.shellIntegration(in: support, userZDOTDIR: home.path)
    try? "PROMPT=\"mine> \"".write(to: home.appendingPathComponent(".zshrc"),
                                   atomically: true, encoding: .utf8)
    live.appearance.promptStyle = PromptStyle.robbyrussell.rawValue
    func quotedPath(_ url: URL) -> String { "'" + url.path + "'" }
    let on = support.appendingPathComponent("on"), off = support.appendingPathComponent("off")
    let styleNow = generated.appendingPathComponent("prompt-style.zsh")
    let offStyle = try? Data(contentsOf: styleNow)
    live.appearance.promptStyleApplied = true
    live.updatePromptStyle(in: support)
    try? FileManager.default.copyItem(at: styleNow, to: on)
    try? offStyle?.write(to: off)
    try? offStyle?.write(to: styleNow)
    let step = "for f in $precmd_functions; do $f >/dev/null; done; print -r -- \"${(%%)PROMPT}\"; "
    let shell = Process(), shown = Pipe()
    shell.executableURL = URL(fileURLWithPath: "/bin/zsh")
    shell.arguments = ["-i", "-c", step + "cp \(quotedPath(on)) \(quotedPath(styleNow)); " + step
                       + "cp \(quotedPath(off)) \(quotedPath(styleNow)); " + step]
    var liveEnvironment = running?.environment ?? [:]
    liveEnvironment["HOME"] = home.path
    liveEnvironment["NYMBRA_USER_ZDOTDIR"] = home.path
    shell.environment = liveEnvironment
    shell.currentDirectoryURL = home
    shell.standardInput = FileHandle.nullDevice
    shell.standardOutput = shown
    shell.standardError = FileHandle.nullDevice
    try? shell.run()
    let seen = String(decoding: shown.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    shell.waitUntilExit()
    let prompts = seen.replacingOccurrences(of: "\u{1B}(\\[[0-9;]*m|\\]133;[^\u{07}]*\u{07})", with: "",
                                            options: .regularExpression)
        .split(separator: "\n").map(String.init)
    h.expect(prompts.count == 3 && prompts[0] == "mine> " && prompts[1].hasSuffix("➜ ")
             && prompts[2] == "mine> ",
             "an open shell takes the style and gives it back: \(prompts)")

    // Someone's own WINCH trap is not replaced.
    try? "trap 'print mine' WINCH".write(to: home.appendingPathComponent(".zshrc"),
                                         atomically: true, encoding: .utf8)
    let trapped = Process(), traps = Pipe()
    trapped.executableURL = URL(fileURLWithPath: "/bin/zsh")
    trapped.arguments = ["-i", "-c", "trap; print -r -- ${+functions[TRAPWINCH]}"]
    trapped.environment = liveEnvironment
    trapped.standardInput = FileHandle.nullDevice
    trapped.standardOutput = traps
    trapped.standardError = FileHandle.nullDevice
    try? trapped.run()
    let listed = String(decoding: traps.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    trapped.waitUntilExit()
    h.expect(listed.contains("'print mine' WINCH") && listed.hasSuffix("0\n"),
             "the person's own WINCH trap stays: \(listed)")

    // A prompt is its own reason to generate the files. It must not drag the
    // command marks along: wanting a nicer prompt is not consent to be tracked.
    var prompted = Configuration()
    prompted.appearance.promptStyle = PromptStyle.pure.rawValue
    prompted.appearance.promptStyleApplied = true
    let promptOnly = prompted.shellIntegration(in: support, userZDOTDIR: "/tmp/user")
    h.expect(promptOnly != nil, "an applied prompt generates an integration with the marks off")
    let styleFile = generated.appendingPathComponent("prompt-style.zsh")
    h.expect((try? String(contentsOf: styleFile, encoding: .utf8))?.contains("❯") == true,
             "the chosen prompt reaches the shell in its style file")
    let promptSnippet = (try? String(contentsOf: generated.appendingPathComponent("nymbra.zsh"),
                                     encoding: .utf8)) ?? ""
    h.expect(promptSnippet.contains("PROMPT=$__nymbra_style_prompt"),
             "and the snippet installs it")
    h.expect(!promptSnippet.contains("]133;A"),
             "with the marks off, no prompt mark is sent")

    // MARK: Hostile input

    // Every one of these must leave the app able to start, and leave a
    // configuration that is already in range. This is the invariant the ADR
    // promises: the config file can annoy, but it cannot break.
    let hostile = [
        "", "null", "{}", "[]", "0", "\"a string\"",
        #"{"appearance": 1}"#,
        #"{"appearance": null}"#,
        #"{"appearance": []}"#,
        #"{"appearance": {"fontSize": null, "fontFamily": []}}"#,
        #"{"behaviour": "nonsense"}"#,
        #"{"colours": {"overrides": 3}}"#,
        #"{"colours": {"preset": "neon"}}"#,
        #"{"keyboard": {"overrides": []}}"#,
        #"{"shell": {"path": 42}}"#,
        #"{"shell": {"path": ""}}"#,
        #"{"appearance": {"fontFamily": "   "}}"#,
        #"{"behaviour": {"notifyAfterSeconds": "soon"}}"#,
        #"{"behaviour": {"notifyAfterSeconds": 1e999}}"#,
    ]
    for blob in hostile {
        withConfiguration(blob) { result in
            h.expect(result.configuration.isNormalised,
                     "a loaded configuration is already valid: \(blob.prefix(28))")
        }
    }
}

/// A file that cannot be read in full is somebody's work: saving keeps a copy.
func settingsBackupSuite(_ h: Harness) {
    h.suite("configuration backup")
    for broken in ["{ not json", #"{"appearance":{"fontSize":"big"}}"#] {
        let url = tempURL()
        let backup = url.appendingPathExtension("bak")
        defer {
            try? FileManager.default.removeItem(at: url)
            try? FileManager.default.removeItem(at: backup)
        }
        try? Data(broken.utf8).write(to: url)
        h.expect(!Configuration.load(from: url).isClean, "\(broken) is warned about")
        try? Configuration().save(to: url)
        h.equal(try? String(contentsOf: backup, encoding: .utf8), broken,
                "and copied aside before it is written over")
        try? FileManager.default.removeItem(at: backup)
        try? Configuration().save(to: url)
        h.expect(!FileManager.default.fileExists(atPath: backup.path),
                 "a file that loads cleanly needs no copy")
    }
}

// MARK: - Helpers

private func repoless(_ home: URL) -> String {
    let folder = home.appendingPathComponent("dotfiles")
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder.path
}

private func tempURL() -> URL {
    FileManager.default.temporaryDirectory
        .appendingPathComponent("nymbra-\(UUID().uuidString).json")
}

/// A path that does not exist yet, for things that write a directory of their
/// own rather than a single file.
private func tempDirectory() -> URL {
    FileManager.default.temporaryDirectory
        .appendingPathComponent("nymbra-\(UUID().uuidString)")
}

/// Write a configuration file, load it through the real path, and remove it.
private func withConfiguration(_ json: String, _ body: (Configuration.LoadResult) -> Void) {
    let url = tempURL()
    try? Data(json.utf8).write(to: url)
    body(Configuration.load(from: url))
    try? FileManager.default.removeItem(at: url)
}
