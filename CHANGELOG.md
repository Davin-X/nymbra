# Changelog

All notable changes to this project are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [0.4.0] — 2026-12-23

### Added

- Quitting and reopening Nymbra brings back your windows, their size and position,
  tabs, tab names, splits and folders, each with a new shell. Commands that were
  running and scrollback are not restored. The list is kept in `session.json`
  in Nymbra's support folder.
- ⌘-click opens a web address in the output (`http` and `https`), also when it
  wraps over several lines or a full-screen program has the mouse.
- Dropping files or folders on a terminal types their paths, escaped for the shell.

### Changed

- A new window opens a little below and to the right of the last one, not
  exactly on top of it.
- In a split, the panes without the keyboard are dimmed.
- Pasting text with a line break shows it and asks first, except in full-screen
  programs and for one copied line at a prompt that cannot run it.

## [0.3.0] — 2026-12-12

### Added

- **Command History…** (⌘⇧H, View menu and Command Palette) searches the
  commands your shell ran, with exit status, duration and folder. Return types
  the chosen line at the prompt without running it. It needs shell integration.
- Once a day Nymbra asks GitHub whether there is a newer release and shows
  **↓ Update** under the tabs. It never downloads or installs anything.
  It is on by default; turn it off in Settings → Behavior.
- A **Shell integration** switch in Settings → Behavior (off by default, zsh
  only, applies to new tabs), so it no longer takes a settings file edit.

### Changed

- The live preview stays at the top of Appearance while you pick a prompt style or
  palette.
- ⌘K clears the screen as well as the scrollback, keeping the current line, or
  the whole prompt when shell integration marks it.
- Settings uses standard macOS controls and colours: it follows light and dark
  mode, and selections use your Mac's accent colour instead of purple.
- Settings uses the standard macOS toolbar tabs in place of its own sidebar,
  header and footer. Close it with the red button or ⌘W; "Reset all" and "Show
  settings file" are on the Advanced tab.

### Fixed

- An invalid custom shell path in Settings now says why, instead of only
  beeping.
- ⌘W and Close Tab with Settings in front close Settings, not the pane or tab
  behind it.
- The Command Palette and Command History show the selected row clearly, close
  when another window takes the keyboard, and are only as tall as their list.
  History shortens a long command only as far as the row needs.
- ⌘V, ⌘C and ⌘A in a panel's search box act on the box, not on the terminal
  behind it.
- Quitting (⌘Q, the Dock, logging out) asks once before ending running commands,
  when confirm-before-closing is on; Cancel keeps Nymbra running.
- A shell exiting in a pane you are not typing into, or in a background tab, no
  longer moves the keyboard.
- Cancel on "Close this pane?" no longer goes on to ask about closing the window.
- ⌘W on a tab's only pane closes that tab, not the whole window.
- A settings file that cannot be read, or holds values Nymbra cannot use, is
  copied to `config.json.bak` before it is replaced, and opening or revealing it no longer rewrites it.
- A setting changed just before quitting is saved.
- Shell integration works when your zsh files move `ZDOTDIR`, and they run with
  your own `ZDOTDIR`.
- Nymbra started from inside a Nymbra shell loads your own zsh files, instead of
  the generated ones loading themselves until zsh gives up. With shell
  integration off, its shells no longer load the generated files at all.
- The prompt names the branch of a repository with no commit yet, and shows the
  short commit instead of `HEAD` when the head is detached.
- Shell integration and the chosen prompt load when your zsh files use
  `setopt nounset`.
- The terminal draws theme colours as defined (sRGB), so they match the rest of
  the window and text keeps its intended contrast.
- Clicking a pane focuses it while a program is reading the mouse, and
  Shift-drag selects there.
- A selection stays on its text while the screen scrolls, and copies lines that
  have moved out of view. It is dropped when that text changes. Find results
  follow new output.
- A flood of output no longer uses gigabytes of memory or freezes the window.
- A crash in Find after narrowing the window and clearing the buffer.
- Resizing no longer joins unrelated lines after a clear or a line insert.
- zsh tabs give `ZDOTDIR` back after starting, so installers edit your own
  `.zshrc`. A `zsh` started inside a tab no longer gets Nymbra's shell features.
- A shell that will not start is reported from every tab.
- Programs that track the pointer get hover movement, and a trackpad no longer
  floods them with scroll events.
- Tab stops reach into the new columns after a window is widened.
- Soft reset (`CSI ! p`) works, and resetting the cursor style returns to your
  configured cursor.

## [0.2.1] — 2026-12-02

### Added

- **Check for Updates…** in the Nymbra menu asks GitHub for the newest release
  when you choose it, compares that tag with the running version, and offers the
  download page when there is a newer one. Nothing is checked at launch and no
  timer runs; this is the only request Nymbra makes.

### Fixed

- Settings text is readable: the "Apply in zsh tabs" label was black on the dark
  panel, and with macOS in light mode so were the headings and the font size.

## [0.2.0] — 2026-12-01

A pre-release. Ad-hoc signed, not notarized: after the first launch is blocked,
see the README's Gatekeeper section.

### Added

- Changing the prompt style now reaches open zsh tabs, with nothing typed into
  them: Nymbra writes the style to a file that zsh reads. A tab opened with shell
  integration and the prompt style both off needs reopening.
- `make dmg` builds `build/Nymbra.dmg`, a disk image with the app beside an
  Applications shortcut, using only `hdiutil`. The 0.1.0 release now offers it
  alongside the zip.
- **Releases build themselves.** Pushing a `v*` tag runs
  `.github/workflows/release.yml`: it builds the app with the tag's version,
  writes `Nymbra.dmg`, `Nymbra.zip` and a `.sha256` for each, attaches GitHub
  build provenance, and publishes the release, marked as a pre-release, from
  the matching changelog section, after `make check` passes. No Apple
  certificate is required, and none is used: the app is ad-hoc signed, and
  `docs/VERIFYING_RELEASES.md` says exactly what can and cannot be checked.
- **Commands are recorded.** Every command a zsh tab finishes is kept locally
  with the line as typed, its exit status, duration and the folder it ran in:
  the newest 1,000 go to `timeline.json` beside the settings. The search and
  status filter are pure and tested, and `--timeline-test` proves the whole path
  against a real zsh, including reading the file back after a relaunch would.
  There is no viewer yet; this is the history it will draw.

### Fixed

- The roadmap claimed a command timeline with a `--timeline-test` that did not
  exist, and bash/fish integrations that were not written. Both now say what the
  code does.
- A dead `pressed` variable in `Screen.mouseReport` no longer warns on every
  build.
- Resizing while a full-screen program such as vim is open no longer crashes the
  app, and making a window shorter or narrower no longer deletes output.
- Mouse reports sent to programs have the right position, buttons and modifiers.
- Pasted text cannot end bracketed paste early.
- A large paste no longer freezes the app. Closed tabs release their shell and
  terminal.
- Shell integration no longer moves the zsh history file. If you used it before,
  look for a second `.zsh_history` in Nymbra's generated `shell` folder.
- Commands that start with a space are not recorded, and the README says what
  is.
- Prefixed control codes no longer change colours or move the cursor, an
  unfinished title code no longer blanks the terminal, non-UTF-8 bytes no longer
  swallow the next character, huge tab counts are limited, and `ESC[c` gets the
  right answer.
- A folder reported over `ssh` is dropped after `ssh` ends, and your own `LANG`
  is kept.
- zsh prompt styles outside a Git repository no longer show `git:()`, an empty
  colour block, a doubled arrow or a stray `on`; every style now leaves a space
  before the cursor.
- Double-click zooms the window from the title bar and path bar, not only the tab
  strip.
- The app bundle's signature verifies.
- The README shows one app icon instead of a strip of sizes, its download links
  list pre-releases too, and Settings shows the version instead of "pre-alpha".

### Removed

- A settings change no longer types a command into open tabs to restyle their
  prompt, which could run a half-typed line, and the "Apply to current tab"
  button is gone.

## [0.1.0] — 2026-11-14

The first pre-release. **Unsigned**: on first launch, right-click the app and
choose Open (Gatekeeper does not know an unsigned app). Signing, notarization
and an updater are M6.

### Added — typing in any language, and frames that do not tear

- **Input methods.** Japanese, Chinese and Korean input, press-and-hold accents
  and the emoji picker now work: composed text is drawn underlined at the cursor
  and only sent once committed, and the candidate window opens beside the
  cursor. Keys that are not text (arrows, Return, Tab, Escape, F-keys) and
  Control/Option chords still go straight to the key table, so programs get
  exactly the bytes they did before. `--input-test`.
- **Synchronized output (DEC mode 2026).** Neovim, Helix and lazygit redraw
  without tearing: the view holds the last complete frame until the program
  finishes the next, with a 150 ms safety limit. DECRQM answers whether 2026
  (and the other tracked modes) is supported.

### Added — knowing where you are

- Tabs are named after the **folder or running program** (`nymbra`, `vim`),
  and the window title says where: `vim — ~/src/nymbra`. Read from the kernel,
  so it works with shell integration off; `OSC 7` from the shell wins when it
  is sent, which is what makes it right over `ssh`. zsh integration now sends it.
- **New tabs and splits open in the current folder.**
- A **path bar** under the tabs — `⌂ › ~/src/nymbra` on the left, `● shell
  running · zsh · ⇧⌘P commands` on the right. Click the path to show it in
  Finder; click the hint for the command palette. `--location-test`.

### Changed — one window, not three bars

- The title bar, tab strip and path bar are one continuous surface coloured from
  the theme, under a transparent title bar with **find, more and settings**
  buttons at its right. Flat tab chips, a centred tab count, and more room
  around the text.
- Layer colours follow the system between light and dark.
- A **"needs attention" inbox**: long commands that finished or failed out of
  sight are collected (three at most) behind an indicator in the tab strip.
- An **overlay scrollbar** that appears while you are scrolled back.

### Fixed

- **Scrollback stopped filling once the window grew taller.** A resize kept the
  old bottom of the scroll region; it now resets to the whole screen, as xterm
  does.
- **Reading history while output arrived slid the text under you.** The
  viewport now stays on the lines being read.
- **Find scrolled to a match in history and left it off screen.**
- Scrollback is a ring buffer (no 10,000-line shift per line once full), only
  visible rows are copied per frame, and PTY output is coalesced into one
  parse-and-redraw per main-loop turn.


### Fixed — the prompt gallery did nothing, because nothing drew it

- **The Prompt style cards recorded a choice and then threw it away.** The
  gallery wrote `appearance.promptStyle` and marked the chosen card, but no code
  ever read the value, so every card did exactly nothing — the same nothing,
  whichever one was pressed. The gallery now drives the live preview: the
  preview's first line is the chosen prompt, drawn from the same `PromptStyle`
  model the cards' own samples are built from, so a card and the preview cannot
  describe two different prompts. `--settings-test` walks all eight styles, presses
  each card, and compares what the *preview is drawing* against that model —
  `promptPreviewed=1`, `promptDistinct=1`.
- **And then the chosen prompt reaches a real shell.** Picking a card also turns
  on `appearance.promptStyleApplied`, and Nymbra generates a zsh `PROMPT` from
  the same runs, hands it to the child shell through the generated `ZDOTDIR`, and
  installs it after the user's own startup files have run. The toggle above the
  gallery turns it off again; it is independent of `shellIntegration`, so a
  prompt does not silently enable command marking. Only new zsh shells are
  affected, and nothing is written to the user's files.
  `--shell-integration-test` asserts `promptApplied=1` by finding the chosen
  style's glyph on screen, not merely in the environment.
- Eight styles, and each is a *shape* rather than a string: `PromptStyle` in the
  UI-free core says which pieces appear, in what order, in which palette slot,
  and whether a piece is a filled block. The Powerline-shaped prompts
  (`agnoster`, `powerlevel10k`) fill blocks; the rest draw coloured text. Every
  run's ink is held to 4.5:1 against whatever is behind it in **every** preset,
  so a preview cannot show text the terminal would have refused to draw.
- A style name Nymbra does not know falls back to the default rather than
  leaving the preview blank. The config file is hand-editable, and a typo in it
  is not a reason for a prompt that draws nothing.
- The preview is now as tall as what it draws. A fixed height clipped the
  document once the font grew, and would have cropped the second line of the
  two-line prompt the gallery offers.

### Fixed — the palette threw, and find mis-measured what it found

- **The command palette crashed the application the first time it was opened.**
  Each row's width was constrained to the list *before* the row had joined it, and
  activating a constraint between two views with no common ancestor throws — so
  `⌘⇧P` threw from the palette's own constructor, on the keystroke that opens it,
  before a single row was drawn. The constraint is made after the row is added.
  `--palette-test` is what found it: a proof that presses the key is a proof that
  runs what the key runs.
- **Find scrolled to a match and drew nothing at it.** A match is recorded as an
  absolute row — scrollback included — and was moved into the viewport by a formula
  that added the screen's height instead of subtracting the scroll. Every match on
  the live screen therefore mapped one screen *below* the viewport, where the
  bounds check discarded it; with the screen scrolled back, the same error put the
  highlight on the wrong row. The conversion now goes through
  `Screen.viewportFirstRow`, the one number `displayRows` lays the text out with,
  so the two cannot drift apart again. It is asserted on the model at five scroll
  offsets (`ViewportSuite`) and on the pixels (`--find-test`).
- **A window that could be shrunk to nothing.** The window now declares a minimum
  content size. `--window-test` shows the view exactly that size and requires a
  grid of at least 30×10, because a shell told it has one column wraps every line
  it prints into a strip one character wide.
- **A match containing a double-width character was highlighted at half its width.**
  A match was measured in characters and drawn in cells, and those are the same
  number only while every character is one cell wide. On a row with CJK in it the
  highlight covered the first half of the text it had found, and everything after
  the match was addressed a cell off. Matching now lives in the model, and reports
  a hit as a row, a start cell and a **cell** count: `日本語` is six cells, not
  three. Foundation's matchers answer in UTF-16 units, so the model keeps the
  translation back to cells and uses it for both the literal and the pattern path.
  `FindSuite` asserts the arithmetic exactly; `--find-test` still judges the
  drawn pixels.
- **The find highlight was nearly invisible, and all matches looked alike.**
  A flat translucent slab the size of the cells is the shape a selection already
  has, and two shades of the same tint are not a difference anybody can see in a
  theme that has one colour to give. The highlight is now a solid block drawn from
  the theme's ANSI yellow held back toward its own background — the one colour
  every preset is held to 4.5:1 against its background, so it is the one a
  highlight can be sure of being visible in. The match the person is on is the
  same yellow held back less, and ringed with its own ink: a shape difference
  (the ring) as well as a shade difference. The block is asserted at 3:1 against
  its ink, the two blocks are visibly different in all eight presets, and
  `--find-test` asserts that the current match renders differently from the others.
- **A terminal with no size on the screen.** The first tab of a window is now
  shown *after* the window has been laid out, and a view with no size is no longer
  treated as a terminal with no cells — because it was, and the screen was wiped
  and stayed wiped: a shell printed its prompt into a grid of nothing, kept
  running, and never learned that everything it drew afterwards was going nowhere.
  The view refuses a degenerate frame, and `--resize-test` now prints text, sets
  the frame to zero, and requires the same text back with no resize reported.

### Added — a command palette, recorded shortcuts and a useful tab strip

- **Command Palette** (`⌘⇧P`) searches Nymbra's commands, shows their current
  shortcuts, and supports arrow-key selection and Return to run.
- **Keyboard settings** record a shortcut from the key combination itself,
  reject unmodified keys and conflicts, and let a command return to its default.
- **Custom shells** accept an absolute path only when it names an existing,
  executable file; the selected shell is used for new sessions.
- **Tabs are drawn by Nymbra**, not by `NSTabView`. The stock strip centres its
  items, cannot carry a close button, and offers no menu — three things a tab
  strip is for. The strip is now a row of chips made from the left edge inward, in
  the order the tabs were opened, each with its own `×`, with the `+` after the
  last of them rather than floating in the middle, and with the terminal reaching
  the window's edges on the other three sides. Each chip is a drag handle for
  reordering, a right-click target for the tab menu, and — through its `×` — a way
  to close a tab you are not looking at without being moved into it.
- `--tabs-test` reads that geometry off the frames rather than a picture: the
  strip is the window's top edge, the tabs' host covers everything below it and
  both side edges, one chip starts at the left, the chips do not overlap and the
  `+` is to the right of the last of them, the `+` is *pressed* rather than called
  (a `+` that is not wired cannot make a tab), and a background tab is closed by
  its own `×` with the front tab unmoved.
- **Find** is a bar over the terminal — query, match count, `↑` `↓`, `×` — opened
  by `⌘F` and gone on Escape. The query belongs to the pane in front, so switching
  tabs switches searches with it, and next/previous keep their commands.
- **Find options**: three switches beside the query — `Aa` match case, `W` match
  whole word, `.*` regular expression. Each is a button in its own on state, which
  is also the state the search is run with, and moving one re-runs the search
  without the query being retyped. A pattern that does not compile says
  `Invalid regex` rather than "no matches": mistyping a bracket is not the same
  answer as a word that is not on screen. Whole word means what a shell means by
  `\b` — letter, digit or underscore. The matching is `NymbraCore.Find`, so the
  boundaries and the cell arithmetic are asserted without a window, and the
  switches themselves are pressed through their own actions in `--find-test`,
  where a switch that is not wired is a switch that never moves. That proof also
  requires each of the bar's eight controls to be inside the bar: Auto Layout
  clips a bar that is too full rather than complaining, and a switch clipped off
  the edge is a switch nobody can press.
- Settings now follow the concept's page order: Appearance, Keyboard, Shell,
  Behaviour and Advanced. The Appearance page groups preview, fonts and theme
  presets; Advanced contains colour overrides and configuration access. Keyboard
  shortcuts can be filtered by command name or description.
- **A text field's own `keyDown` never sees an arrow, Return or Escape**: while a
  field is being edited the first responder is the field's editor, an `NSTextView`.
  The palette and the toolbar's find field take those keys in the delegate method
  that actually receives them — measured rather than assumed — which is what makes
  `↑ ↓`, Return and Escape work. Recording a shortcut also stops when the settings
  window closes, so an abandoned recording cannot swallow Escape application-wide.
- `--palette-test` drives the palette with real key events: the rows it lists for
  a query, the shortcut label on each, the row that is highlighted, `↑`/`↓` moving
  the highlight, Return running the highlighted row, and Escape closing it.
- `--find-test` does the same for the find bar against a live shell — type, count,
  next, previous, Escape, reopening, each of the three options and the answer an
  uncompilable pattern gets, and following the focus between tabs — and
  then judges the *highlight* by pixels: find off, find on, find off. The third
  render has to be byte-identical to the first, so the highlight is proven drawn
  and proven cleared rather than believed.
- `--settings-test` now asserts instead of printing: the gallery is filled, the
  recorder refuses an unmodified key and a combination another command owns (named
  in the warning), records a free one, and stops recording when its window closes.

### Removed — a stray terminal recording that had been committed

`typescript` was a 481-byte `script(1)` recording of a shell session, swept into a
commit by a `git add -A` (in `90a0654`). It was not source, nothing referenced it,
and it carried a local prompt and a path. It is gone from the tip, and `.gitignore`
now ignores `typescript` so that running `script` in the checkout cannot commit one
again.

It is still in history, deliberately: `main` is not rewritten, and a force-push to
erase 481 bytes of terminal escape codes would cost more than it is worth.

### Added — the command travels with the shell's mark

`OSC 133 ; C` said "a command is about to run" and nothing about which. It now
carries the line as it was typed, percent-encoded — the last thing the command
timeline needs, and the first thing it needed. A terminal cannot read a command
back off a screen the shell echoed it to: the echo is the line editor redrawing its
buffer, complete with the keystrokes that were deleted afterwards. So the shell has
to say it (ADR-0010).

- The wire form is `cmdline_url=<percent-encoded line>`, a key in the mark's
  key/value list — the shape kitty documents and Contour reads, so what Nymbra
  records is legible to them and theirs to Nymbra. It costs one line of parser to
  speak the same language as everybody else.
- Percent-encoded rather than quoted, because a command is arbitrary bytes. A BEL in
  it would end the sequence before the terminal had finished reading it, and an ESC
  would start the `ESC \` terminator this terminal also accepts. Eight bytes are
  rewritten — BEL, ESC, `;`, `%`, and the tab, newline, carriage return and delete
  that a sequence does not carry — and everything else, UTF-8 included, arrives
  exactly as typed.
- The line is what was **typed**, not what ran: aliases unexpanded, a variable
  recorded as the name that was written. A terminal that showed you the expanded
  command would be showing you something nobody wrote.
- The escaping is eight parameter substitutions in the shell, assigning to a
  variable rather than printing it, because `$(...)` forks a subshell — and this
  runs on every command a person runs.
- A bare `C` — what every snippet before this one sent — is `nil` rather than an
  empty command, so a shell that reports its marks and not its commands keeps
  working. Replacing the snippet is not required to get the marks you already had.
- The decoder is total: a `%` with no two hex digits after it is a `%`, and bytes
  that are not UTF-8 become the replacement character instead of an error. It runs on
  whatever a shell sends.
- **Nothing shows the commands yet.** This is the half of the timeline that has to
  exist before anything can display one, so the only code that looks at the payload
  today is the test.
- `--shell-integration-test` asserts it against a real zsh, and it is the first
  assertion here made of a **round trip**: the line it types contains a quote, a `$`,
  a percent sign, a semicolon and a backslash, and that same line has to come back
  out of the mark. The encoder's awkward bytes are read off the screen instead,
  because the shell is the half that produces them — the BEL, ESC, tab, newline,
  carriage return and delete come back as `%07`, `%1B`, `%09`, `%0A`, `%0D` and
  `%7F`.
- 8 new checks in the harness (1354).

### Fixed — macOS drew a second tab strip over the real one

Nymbra's tabs are its own: a strip inside the window (`TabStripView`), with the `+`
item at the end of it, a title per tab, the unread dot, and panes that belong to
one tab and not to another. macOS window tabbing draws a *second* strip, above
that one, for a tab group AppKit maintains — and whether it does is the system's
"prefer tabs when opening documents" setting, not something Nymbra gets a say in.
The second strip knows about none of the above, and cannot be taught: a `+` item
and an unread dot are not things AppKit has ever heard of. Two strips over one
window, and the tabs in the lower one end up answering to the upper one.

- `NSWindow.allowsAutomaticWindowTabbing = false`, thrown as the first thing the
  process says, because AppKit reads it when a window is created and grows the
  View menu's "Show Tab Bar" from it at launch. That pair — window tabbing and its
  menu item — is now gone.
- Every window also refuses to join a tab group on its own account
  (`tabbingMode = .disallowed`), so the answer belongs to the window and not only
  to the application that made it.
- The headless proofs get the same answer deliberately. A test that merged two
  windows into one tab group because the machine's owner prefers tabs would be a
  test passing for a reason that has nothing to do with Nymbra.
- `--tabs-test` asserts it — that the application-wide switch is off *and* that
  the window it just made will not be a tab of somebody else's window — as
  `onlyStrip=1`. Delete either line and it fails, which is the point: neither is
  visible from the outside on a machine where the system preference is already
  "only in full screen".

### Added — clicking the announcement brings the tab forward

The notification from the entry below says which tab it is about, and clicking it
brings that tab to the front. A notification about a build is only half a feature
if it leaves you to work out which tab it was in.

- **It now appears at all while Nymbra is in front**, which it did not before.
  The system suppresses a notification from whichever application is active, and
  that is precisely the case this exists for: Nymbra in front, the finished
  command in a tab *behind* the one on screen. A notification the settings promise
  and nobody ever sees is worse than no notification, because the settings then
  look like they lie.
- The notification carries the tab's integer id, not a `TabID`: it is a message to
  the future, and it has already been through another process by the time anybody
  clicks it. Reviving it is one cast, and a value that is not an integer means
  "nothing to do" rather than a wrong tab.
- **A tab that is gone is not an error.** A command can finish, the tab be closed,
  and the click arrive afterwards, so the click does nothing and says nothing —
  an alert about a notification somebody already saw is worse than the silence.
- The object that receives a click is owned by `AppController`, because the
  notification centre holds its delegate *weakly*: one nobody owns is released
  before the click that arrives a minute later.
- `--notify-test` asserts both ends of the click path. It builds the notification
  the window would build — from the announcement a real command really produced —
  hands it back the way the daemon would, and checks the right tab came forward,
  that a nonsense payload focuses nothing, and that a tab that no longer exists
  focuses nothing either. Delete the payload and it fails; remove the guard that
  keeps the application away from the notification centre without a bundle and it
  **aborts**, which is the whole reason the guard is there.
- Still not here: notifications are posted silently.

### Added — a notification when a long command finishes

`behaviour.notifyAfterSeconds` (`docs/CONFIG.md`) is how long a command has to run
before Nymbra mentions it once it is done, and only when it did not finish in
front of you. Ten seconds by default; `0` turns it off. It needs the shell
integration from below, because how long a command took is not something a
terminal can read out of the output — a prompt and a command's output are the same
bytes, and only the shell knows which is which.

- Both halves are the shell's own marks: `C` says a command is about to run, `D`
  says it has finished and with what status, and the gap between the two *is* the
  duration. Nothing is parsed out of the command line, and nothing depends on the
  line editor.
- The rule that decides whether to speak is a pure function of four facts — how
  long it took, how it went, the threshold, and whether the tab was in front of
  you in an active Nymbra — and lives in `CommandAttention`, where it is tested
  without a window and without a notification.
- A failing command is **not** special-cased. A typo fails in milliseconds, so
  announcing failures would announce everything anybody ever mistyped. A failure
  that took a long time is announced, and leads with its status.
- A tab in front of you in an active application is not announced *at* you: you
  watched it finish. That is three separate questions — the tab, the key window,
  the active application — because each can be false on its own.
- Delivery is a seam, and honestly so. Outside an application bundle
  `UNUserNotificationCenter.current()` does not return an error, it **aborts**
  (`NSInternalInconsistencyException`, `bundleProxyForCurrentProcess is nil`) —
  which is what `swift run`, and every headless test, are. So `deliver` has a real
  default and the tests replace it, which is the only way to assert on a decision
  on this side of that wall.
- Timed per *pane*, not per tab: a tab can hold several shells, and each runs its
  own command. A duration measured on the wrong one looks right and is not.
- `notifyAfterSeconds` is clamped like every other setting, so a configuration
  file still cannot break the app: negative values clamp to `0`, and anything past
  a day to a day.
- `--notify-test` runs a real zsh, times a 1.2-second command in a background tab,
  and asserts what was announced — then that a short command and a threshold of
  `0` both stay quiet. It catches the wiring, which nothing else can: cutting the
  mark handler makes it fail loudly.
- Notifications are posted silently. A terminal that beeps at a finished build is
  one people turn off.

### Added — a setting for the shell integration, off until asked for

`behaviour.shellIntegration` (`docs/CONFIG.md`) turns on the zsh integration from
the entry below. Off by default, and deliberately: it changes how somebody's
shell *starts*, and a terminal that quietly rearranges your startup is not one to
trust.

- It applies to shells started *after* the change. A shell already running keeps
  the environment it was born with; an environment cannot be handed to a process
  that has already started, so the change lands on the next tab or pane.
- Nothing is edited and nothing has to be undone. The generated files live in a
  directory of Nymbra's own under the application support folder, and turning the
  setting off simply stops pointing `ZDOTDIR` at them.
- `Configuration.supportDirectory` is where Nymbra keeps its own files, derived
  from `config.json`'s own location, so `$NYMBRA_CONFIG` moves all of it at once
  and a test never has to touch the real one.
- `--shell-integration-test` now asks for the integration the way the app does,
  through `configuration.shellIntegration()`, so what is covered is the setting
  and the writing of the files rather than only the parser at the other end.
- Failing to write the files is not an error the user sees. A terminal that
  refused to open a window because it could not write its own shell helper would
  be a worse bug than the one it was reporting, so the shell starts without
  integration — the same visible result as the setting being off.

### Added — a zsh integration that says what the shell is doing

The marks in the entry below only exist if something tells the shell to send
them, so Nymbra now carries a zsh integration and loads it itself. It starts zsh
with `$ZDOTDIR` pointing at a small generated directory whose startup files load
your own first and then Nymbra's. **Your files are never edited**, and the
variable is set only in the environment of a shell Nymbra started — no other
terminal, and no `zsh` you run by hand, is touched by it.

- The generated files are the ones zsh asks for by name, so your `.zshenv`,
  `.zprofile`, `.zshrc`, `.zlogin` and `.zlogout` all still run, in that order.
  `make shell-integration-test` starts a real zsh behind a stand-in for that
  config and checks both halves — that the marks arrive, *and* that the stand-in
  still ran: `marks=7 prompt=1 executed=1 finished=1 failed=1 userConfig=1`.
- A command that fails is reported as failing. The test runs `(exit 7)` and
  requires a status of 7, because a terminal that reports success for everything
  would pass any weaker check — which is exactly the bug worth catching.
- One thing this was expected to break and does not: a generated startup file
  ends with a non-zero status when the user has no file of that name, and it was
  tempting to "fix" that with an `if`. Measured instead — under `err_return` and
  under `set -e` set from the user's own `.zshenv` — zsh does not look at the
  status of a startup file, and the integration loads either way. The simpler
  `&&` stayed, with a comment saying so, because the next person will have the
  same idea. (For the record, `set -e` does change what the *test* may assert: a
  failing command now exits the shell, so it never reports an exit status at
  all. That is the shell being right.)
- The prompt is not touched. A `B` mark, which says where the command line
  begins, is deliberately not sent yet: the only way to know when zsh has
  finished drawing its prompt is to define its `zle-line-init` widget, and that
  is the line editor itself, the one part of a shell where being second in line
  is worse than not being there. Nothing built so far needs `B`.
- **The generated startup files now use the user's actual `ZDOTDIR` (or `$HOME`
  if unset) to find their startup files, rather than a value captured at Nymbra
  launch time.** This means a user who sets `ZDOTDIR` in their environment or
  `.zshenv` gets their startup files loaded from the right place. The environment
  variable `NYMBRA_USER_ZDOTDIR` captures the user's `ZDOTDIR` at Nymbra launch
  time and passes it through the generated directory to the user's actual
  startup files.
- Not wired to a setting yet. This lands the mechanism and the proof of it; the
  opt-in toggle is the change after this one.

### Added — the shell can now say what it is doing

The parser understands `OSC 133`, the sequence a shell writes to report its own
progress: `A` when a prompt goes up, `B` where the command line begins, `C` just
before the command runs, and `D` when it has finished, carrying the exit status.
The marks arrive as a `ShellMark` through `Parser.onShellMark` and
`Terminal.onShellMark`, and not one of them is ever drawn.

- A finish with no status is reported as *no status*, not as success: `OSC 133;D`
  and `OSC 133;D;0` say different things, and the parser keeps them apart rather
  than picking a default that reads as "it worked".
- The parser treats an unknown mark, and a code that merely starts with `133`
  (`1337`), exactly as it treated every other OSC it does not implement: ignored,
  and never guessed at.
- Nothing is built on the marks yet, and nothing can be: a mark is only worth
  what the shell that emits it is worth, and no shell emits these by itself. The
  snippets that teach `zsh`/`bash`/`fish` to write them come next, and the badge,
  the notification and the timeline that M4 promises are all downstream of that.

### Fixed — `make check` could never pass

`make check` ran `swiftlint lint --strict` as its first step. But the CI job that
ran SwiftLint was removed a while ago and `.swiftlint.yml` was deleted with it;
the step was left behind. It fails for two different reasons, neither of them a
statement about this code: with no config, a strict lint fails on a codebase that
never adopted the default rules, and under Command Line Tools alone `swiftlint`
aborts before linting anything at all
(`Loading sourcekitdInProc.framework … failed`). So `make check` was red on a
machine where nothing was wrong — including the CLT-only machines the README
promises Nymbra builds on, and the pull-request template asks everyone to tick
"`make check` passes locally".

- `lint` is no longer a prerequisite of `check`. It stays as a convenience that
  skips itself, with a word, when `swiftlint` is not installed.
- `check` now runs the architecture guard that CI runs first — which `make help`
  already claimed it did ("everything CI runs") and it did not.

### Added — the unread tab badge

A tab that prints while it is not the one in front now marks itself: a dot on its
strip label, cleared by looking at the tab. Output you are watching is not news,
so the tab in front is never marked — which is also why the mark is kept by the
window rather than by the tab. "Unread" is a claim about the person's attention,
and only the window knows where that is.

- The mark is drawn in the tab's own label, which is the one piece of a tab a
  plain `NSTabView` lets us paint, so `make tabs-test` reads it off the strip
  rather than off a flag beside it: `… unread=1 …`. A dot that was set but never
  painted would fail that check, which is the point of asking the label.
- This is the *output* half of the badge. The half the roadmap asks for in M4 — a
  dot when a background command **finishes**, with its exit status — needs the
  `OSC 133` shell integration that is not parsed yet, and stays in M4.

### Added — tabs and split panes

A window can hold several shells now. **Tabs** each own their panes, with a
visible tab strip and a title that follows the focused shell (`⌘⇧T` new,
`⌘⇧W` close, `⌘⇧[` / `⌘⇧]` to move between them). **Splits** put a second shell
beside or below the current one (`⌘D`, `⌘⇧D`), closed with `⌘W`. Focus follows a
click, and `⌘[` / `⌘]` move it between panes without the mouse.

- Every pane owns an independent shell and an independent model, with no shared
  mutable state between them — which is what makes four different programs in
  four panes behave like four terminals rather than four views of one.
  `make split-test` starts four panes, runs a command in each, and checks that
  closing panes leaves the others undisturbed: `panes=4 … jobControl=1 …
  closed=3 sameShells=1`.
- The tab commands are asserted without a window by `make tabs-test`:
  `strip=1 plus=1 created=1 ownShells=1 independent=1 switched=1 title=1
  unread=1 closed=2 sameShells=1 lastTabClosesWindow=1`.
- The per-tab **unread badge** landed after this, in the same release — see the
  entry at the top of this section. Its *finished-command* form needs `OSC 133`
  and stays in M4.

### Added — search in scrollback

`⌘F` opens a find overlay. Matches are found in scrollback and on the live
screen, highlighted where they sit, and stepped through with next/previous
(`⌘G` / `⌘⇧G`). A match in history scrolls the viewport to it; typing returns to
the live screen, as it does everywhere else.

### Added — text reflow on resize

Resizing used to preserve content without rewrapping it: a paragraph kept the row
breaks it was written with, so a narrow pane showed a ragged column and a wide
one a short one. The live screen now rejoins soft-wrapped rows and recuts them to
the new width, so text reflows the way a document does; hard line breaks are
never joined. Scrollback entries are one hard line each, so they are padded or
cut to the new width rather than joined. The alternate screen keeps the old
preserve-and-trim behaviour, because the application running there reacts to
`SIGWINCH` itself.

### Added — mouse reporting

Programs that ask for mouse events now receive them. Modes `1000` (clicks),
`1002` (drag) and `1003` (any motion) are tracked, in both the X10 and SGR
encodings, with modifier bits carried through. While mouse reporting is on, the
wheel is reported as buttons 4 and 5; with it off, the wheel scrolls scrollback
as before.

### Fixed — Ctrl+C, Ctrl+Z and job control did nothing

The most useful thing a terminal does after running a command is stop it. In
everything shipped so far it could not: the shell had **no controlling terminal**,
so the kernel had no foreground process group to deliver a signal to.
`tcgetpgrp(master)` answered `0` for the life of every shell.

Nothing on screen said so, which is why it took a test that asks the kernel
rather than a person watching a prompt. The prompt appeared, keystrokes echoed,
commands ran, output rendered — all of that is the line discipline, which works
without a controlling terminal. What was missing was everything that needs a
*foreground process group*: Ctrl+C, Ctrl+Z, hangup, `^Z`-then-`fg`, and job
control, which zsh turns off silently when it cannot find its terminal.

- **The cause was an ordering mistake in [ADR-0007](docs/adr/0007-posix-spawn-instead-of-forkpty.md).**
  That decision opened the slave with a `posix_spawn` *file action*, on the
  reasoning that the first terminal a session leader opens becomes its
  controlling terminal. POSIX runs file actions **before** spawn attributes, so
  the open happened while the child was still in the parent's session — where it
  cannot claim anything — and `POSIX_SPAWN_SETSID` created the session
  afterwards. The claim was described as the fix for exactly this symptom, and
  was the cause of it.
- **The claim is now a program that owns the terminal.** `openpty()`, then a
  helper — [ADR-0008](docs/adr/0008-the-helper-owns-the-terminal.md) — which
  `posix_spawn` execs in place of the shell: `setsid()`, `ioctl(fd, TIOCSCTTY, 0)`
  on an **inherited** descriptor, `dup2` onto 0/1/2, close every descriptor above
  stderr, `execv`. After that the process *is* the shell — same pid, same session,
  same terminal — and Ctrl+C has somewhere to go.
- The descriptor is inherited rather than reopened by name, and that is not
  fastidiousness: a master with **no slave open reports end of file immediately**,
  and a reader that starts before the child has opened the device would take that
  for the shell having exited. Inheriting it means the child holds the terminal
  from the moment of the spawn, so the handover cannot be observed. The parent
  closes its own copy as soon as the spawn returns, because while *anyone* holds
  the slave open the master never reports end of file at all — a stray copy is a
  pane that outlives its shell.
- `posix_spawn` and "no `fork()`" both stand (ADR-0007's actual decision is
  untouched): the helper is exec'd, never forked, so it begins with a process
  image that has never held AppKit and invariant 5 is unaffected.
- `Scripts/make-app.sh` copies `NymbraSpawn` into `Contents/MacOS/`, next to the
  binary that looks for it, and `Scripts/check-architecture.sh` covers the new
  target. A missing helper is reported by name and path rather than as a pane
  that never appears.
- **The suite had to learn to be a terminal, and that was the second bug.** The
  buffer between a terminal and its reader is about **1024 bytes**: a program that
  has filled it blocks in `write`, including a shell halfway through drawing its
  prompt, which then never reads the command the test is about to send. The tests
  were stopping between assertions, so they stalled the shells they were asking
  about — one hung in an unkillable `exit`. `PTYSuite` now drains while it waits,
  every blocked wait has a deadline, and the eight-shell check asks for a marker
  its own echoed command cannot supply.
- **New witnesses, because the old ones could not fail.** `/bin/sh` is bash, and
  bash reacquires a controlling terminal for itself, so the earlier assertions
  passed while no shell the application started had one. The suite now asks
  `/bin/sleep` — a program that never touches its terminal — whether it has one,
  asks zsh whether a job gets its own process group and whether Ctrl+C hands the
  terminal back, and asks the shell whether it can see the master of its own
  terminal by number.

### Fixed — closing the window was a dead end

Clicking the red button ended the shell and left Nymbra running with no window,
no way to make another one, and no response to a Dock click. The only route back
to a terminal was to quit and start again. There was no `New Window` item either,
and the reason was structural rather than an oversight: the shell was started with
`forkpty()`, which forks the application, and that is not safe once AppKit has
started — so the one window had to be spawned before the application existed
(ADR-0002), and a second shell had nowhere to come from.

- Shells are now started with `openpty()` + `posix_spawn()`, so a shell can be
  started at any time. ADR-0002 is superseded by
  [ADR-0007](docs/adr/0007-posix-spawn-instead-of-forkpty.md), and invariant 5 is
  stronger than it was: `fork()` is not called anywhere in Nymbra and no code of
  ours runs between the spawn and the `exec`, so the entire class of post-fork
  hazards is unrepresentable rather than merely avoided.
- `File ▸ New Window` (**⌘N**), a rebindable `Command` like every other shortcut,
  so the settings window shows it and refuses a duplicate.
- `applicationShouldHandleReopen` brings a window back — the one still open, or a
  new one — and closing the last window leaves Nymbra running, as a terminal
  should, rather than leaving it running by accident with no way to a shell.
- A closed window is pruned only when the application next needs a window, never
  from inside `windowWillClose`, where releasing the last reference would
  deallocate a window in the middle of closing it.
- If a shell cannot be started at all — a bad `shell.path`, a shell without the
  execute bit — the failure is now reported by the parent, in an alert and on
  stderr, instead of being written onto a terminal that no longer has a child to
  write it.

### Fixed — a new shell started in `/`, not in `~`

A shell inherits the working directory of the process that starts it, and a
process opened from the Finder or the Dock starts in `/`. A shell in `/` cannot
create a file, so the first `mkdir` or `git clone` failed. The shell is now given
a working directory explicitly (`posix_spawn_file_actions_addchdir_np`), without
`chdir()`ing the application out from under its own threads, and `PWD` is set to
match, because shells trust it for `cd -` and for their prompt. Home is the
default — inheritance from a GUI process is worth nothing, and `~` is what the
platform's own terminals choose — and `spawnShell(workingDirectory:)` sets it for
callers that want otherwise.

### Added — proofs for the things that fail silently

Every failure above is quiet: a shell without a controlling terminal still prints
a prompt; a window that cannot reopen still looks like a running application; a
shell in `/` still runs commands. So each one is now asked directly.

- `--window-test` (`make window-test`, a CI step) closes a window, reopens it, and
  requires the new shell to *evaluate* a command — `$((6*7))` only exists as 42 if
  it ran. Nothing is ever shown.
- `PTYSuite` asks the kernel about the terminal the shell was given: that the shell
  is its foreground process group, that a background job gets its own group, that
  **Ctrl+C ends that job** and hands the terminal back, that `SIGPIPE` is at its
  default rather than inherited as ignored, and that `/bin/pwd` prints the
  directory the shell was told to use.
- `PTYSuite` also starts eight shells while four other threads allocate and
  initialise Foundation types — the situation the old rule existed to avoid, and
  the one a forked child could not survive.
- `--pty-test` now prints `tty` and `/bin/pwd` alongside `TERM`, so a CI log shows
  the terminal the shell got and where it started.

### Added — five more colour presets, and a rule that produced them

Three presets was a demo of the colour system rather than a choice. There are now
eight, each with its own hues and saturation rather than the same table with a
different background:

| | | |
|---|---|---|
| **Ember** | warm dark | a lamp-lit room, hues pulled toward orange, so green reads olive |
| **Fern** | green dark | for code that is mostly trees; saturated greens and yellows |
| **Violet** | purple dark | the dark preset with its blues pushed toward violet |
| **Paper** | warm light | a page rather than a screen, at noon |
| **Dawn** | soft light | warm off-white, easier than pure white in a bright room |

They were computed rather than eyeballed. `readable` guarantees a floor; a preset
that has to *use* it is a preset that lies about itself in the settings swatches.
So each colour was solved for the dimmest value that clears 4.5:1 on its own
background, giving up saturation only when a saturated hue could not reach the
bar at any brightness — which is exactly what happens to a saturated blue on a
dark page, and is why the fallback exists. Foregrounds land at 14–16:1 and the
worst ANSI colour in any preset is 4.62:1.

- `PaletteSuite` now iterates `Preset.allCases`, so a preset added later is
  covered by the readability, 16-colour and override assertions automatically
  rather than needing to be added to a list.
- `Scripts/emulation-checks.sh` counts the presets in `--theme-test`'s own output
  instead of expecting three, and asserts that no preset ships a blue that has to
  be rescued at drawing time — generalising what used to be a dark-only check.
- `--settings-test` prints the preset popup's titles, so the names the user
  actually sees are assertable without a window.
- All five are original: own names, own values, nothing taken from another
  terminal's theme.

### Added — a real application bundle, and an icon

Nymbra could only be run as a bare executable, which meant a generic icon in the
Dock, nothing to drag to `/Applications`, and nothing to hand to another person.

- `Scripts/make-app.sh` assembles `build/Nymbra.app`: the release binary, an
  `Info.plist` (identifier, version, minimum macOS, category, `NSPrincipalClass`),
  a `PkgInfo`, and the icon. It lints the plist, because a malformed one makes a
  bundle silently unlaunchable.
- `Scripts/make-icon.swift` **draws** the icon with CoreGraphics instead of
  storing a binary: a rounded square in the terminal's own background colour,
  with a prompt chevron and a block cursor. Every size is rendered from one
  drawing, the mark grows as the canvas shrinks so 16px still reads, and
  `iconutil` compiles the set. Nothing is committed as an opaque artifact.
- `make app`, `make launch`, `make install` (to `/Applications`, falling back to
  `~/Applications`) and `make dist` (a zip). The build number is the commit
  count, so there is no second file to keep in step with the version.
- Unsigned by design at this stage: an unsigned bundle runs where it was built,
  and code signing plus notarisation stay in M6.

### Added — M1, VT emulation
- `Screen`: the screen model — cursor (position, visibility, shape, deferred
  wrap), pen, scrolling region, tab stops, scrollback, alternate screen, and
  resize that preserves content.
- `Parser`: a byte-level state machine covering the ground, escape, CSI, OSC,
  DCS, charset and SOS/PM/APC families, with ECMA-48 parameters including colon
  sub-parameters. Total under fuzz.
- `Attributes` and `Cell`: SGR state (16-, 256- and 24-bit colour; underline
  styles; bold, italic, reverse, conceal, strike) and double-width handling.
- `Terminal`: PTY, parser and screen wired together, reader on its own thread
  and the model confined to the delivery queue.
- Colour rendering from the xterm 256-colour palette, a block/underline/bar
  cursor, and bracketed paste on Cmd+V.
- `--screen-test`: feeds real shell output through the parser and prints the
  resulting screen, so CI can assert emulation without a window.
- 169 checks across a screen suite and a parser suite.

### Added — M2, settings and configuration

- `Configuration`: the settings model, in the UI-free core. Every field has a
  default and loading is **total** — a missing file is the defaults, a malformed
  one is the defaults plus a warning, and a key from a newer version is ignored
  rather than fatal. See
  [ADR-0006](docs/adr/0006-configuration-as-a-validated-json-file.md).
- Stored at `~/Library/Application Support/Nymbra/config.json`, overridable with
  `$NYMBRA_CONFIG` so tests and CI never touch a real user's settings.
- A **settings window** with tabs for Appearance, Colours, Behaviour, Keyboard
  and Shell, and a **live preview** drawn with the same `Theme` and palette the
  terminal uses. Changes apply to the open terminal as they are made; the file
  write is debounced, so dragging a stepper does not write per pixel.
- `Palette` in the core: three presets (dark, light, high contrast) at first,
  eight now, plus per-colour
  overrides, WCAG contrast arithmetic, and the xterm 256-colour table. Only the
  `CGColor` conversion lives in the app, in `Theme`.
- `Selection`: click, double-click, triple-click and drag, with text extraction
  in the core. Copy (Cmd+C) and paste (Cmd+V, with bracketed-paste guards).
- `Command` and `Shortcut` in `NymbraInput`: one list of application commands
  read by **both** the menu bar and the settings window, so a shortcut the app
  advertises cannot drift from one it honours. Parsing is strict, and a duplicate
  is refused at the moment it is typed rather than silently shadowing.
- `--theme-test` and `--menu-test`, which print the palettes and the menu bar as
  text for the same reason `--screen-test` exists: CI cannot look at a window.
- The settings window's Reset shows **what will change**, as a diff, rather than
  silently wiping.
- 968 checks, up from 246: palette, selection, shortcut, PTY and grid suites,
  plus the existing configuration suite and its sixteen hostile files.

### Fixed — `ls` appeared to hide filenames

- `ls -G` and `ls -l` print directories in ANSI colour 4. The first palette used
  the traditional xterm blue, RGB(0,0,238), which is **2:1** against the dark
  background — so directories read as missing text rather than as blue text. Two
  changes, because there are two halves to the problem:
  - every colour in every preset now clears **4.5:1** (WCAG AA) against its own
    background, asserted in `PaletteSuite` and by `--theme-test` in CI;
  - `Palette.readable(_:on:)` lifts any foreground a *program* chooses below the
    bar, which is what protects `LS_COLORS`, `git` and true-colour output. The
    nudge is the smallest one that clears the bar, tries both directions, and
    leaves a legible colour exactly as it was. `SGR 8` (conceal) and `SGR 2`
    (faint) opt out, because hiding and dimming are what those codes are for.
- Recorded as invariant 7 in `docs/ARCHITECTURE.md`.

### Fixed — `ll` printed every entry on two rows

The symptom was a long listing sliced in half: each entry spread over two rows
with the year split from the month — and only when the window was **not full
screen**. The renderer was innocent, and so was the palette fixed above.

`TermView` reported its grid to the shell as `(cols, rows)`; `TerminalWindow`
read it back as `(rows, cols)`. Every window resize therefore told the shell a
width equal to the window's **height**. Nothing about that is visible in the app
itself: we draw a 125-column grid while the shell — `eza` here, but it would be
`ls -l` or `git log` — formats its output for 39 and hands back lines that wrap
mid-field. It looked correct in full screen only by accident, because the row
count there (about 61) had grown past the width the listing needed (about 60).

- Rows and columns now cross the layer boundary as a single value, `GridSize`,
  in the core: `Terminal(size:)`, `Terminal.resize(_:)` and `TermView.onResize`.
  The transposition is not merely fixed, it is unrepresentable — recorded as
  invariant 8 in `docs/ARCHITECTURE.md`.
- `--resize-test` asserts the property a transposed grid destroys: in a window
  wider than it is tall there must be more columns than rows. It runs in
  `make check`, because no window is available to CI.
- `GridSuite` pins the arithmetic, the degenerate windows (smaller than their own
  padding, a zero-sized cell) and the model's field order.

### Fixed — CI was red, and had been since M1

`--pty-test` failed on the runner and passed locally every time, so the answer
was only ever going to come from CI's own output. It was not the shell, the
runner, or the test. The diagnosis is now printed by the failing step, which is
what made it visible at last:

```
objc[4452]: +[NSPathStore2 initialize] may have been in progress in another
thread when fork() was called. We cannot safely call it or ignore it in the
fork() child process. Crashing instead.
```

- **The `forkpty` child was using Foundation.** `spawnShell` computed a basename
  with `(path as NSString).lastPathComponent`, which bridges a Swift `String`
  into the Objective-C runtime. The runtime is shared with the parent, and a
  child that touches it while another thread is initialising a class is killed
  by the runtime itself. The child died before `exec`, and because a PTY's line
  discipline echoes what is typed into it, the terminal still showed the command
  — so the failure read as "a shell that ignored `TERM`".
  - The path, the argument vector, the environment and even the bytes of the
    message printed when `execve` fails are now built in the **parent**; the
    child calls `execve`, `write` and `_exit` and nothing else. `setenv` is gone
    from the child as well: it is not async-signal-safe. See the amendment to
    [ADR-0002](docs/adr/0002-forkpty-before-appkit.md) and invariant 5.
  - `PTYSuite` now proves a shell is really on the other end: it sends
    `echo NYMBRA_$((6*7))` and requires `NYMBRA_42` — arithmetic the echo of the
    command line cannot perform — and asserts the output contains no `objc[`.
- `resolveShell()`: an **empty** `$SHELL` is treated as unset rather than handed
  to `execve`. This was a second, independent fault on the same path: a runner
  whose `SHELL` is set but empty fails the instant the child starts.
- `Scripts/emulation-checks.sh`: the `CUP` check positioned the cursor at row 5
  and expected that row to be empty except for its `X`. Locally the prompt is two
  rows and row 5 is blank; on the runner the shell prints more lines first, so
  row 5 already had text. The check now clears the screen before positioning the
  cursor, so it no longer depends on how long anybody's prompt is.
- `--pty-test` said nothing about what it saw, and could pass on an empty
  capture. It now names the resolved shell and the number of bytes read on
  **stderr**, exits non-zero when the shell produced nothing at all, and the CI
  step prints the capture when a check fails instead of just `exit 1`.
- `ptyRead` retries `EINTR` instead of reporting it as end of output. A signal
  arriving mid-read truncated a session at a random point, which only ever shows
  up under load.

### Added — input and viewport
- `NymbraInput`: the keyboard mapping as a UI-free target, so "arrows and
  function keys work" is asserted without a window. Covers F1–F20 in both the
  SS3 and `CSI n ~` forms, xterm's modified-key encoding (Ctrl/Shift/Alt with
  arrows and function keys), DECCKM, meta via Option, control combinations, and
  Shift-Tab.
- Viewport scrolling: the wheel or trackpad moves through scrollback.
  `Screen.displayRows(scrollOffset:)` keeps history and live output on a single
  drawing path, and typing returns to the live screen.
- 246 checks, up from 169: a keyboard suite and a viewport suite.

### Changed — the app is wired through a controller
- `AppController`, `TerminalWindow`, `AppMenu` and `SettingsWindow` replace the
  inline wiring in `main.swift`. The menu bar is built from the same command list
  the settings window edits, and settings are applied to every open window and
  then saved.
- Cursor style and blink come from the configuration, with DECSCUSR winning once
  a program has asked for a shape of its own.
- ANSI colours, interface colours and the 256-colour ramp come from the palette
  rather than a hardcoded table.

### Changed — roadmap order
- Settings are now **M2, ahead of the Metal renderer (M3)**, because live preview
  requires a configuration-driven renderer; building the renderer first would
  mean writing it twice. Milestones after M1 are renumbered accordingly, and the
  README, ARCHITECTURE and ADR-0004 now agree with the ROADMAP.

### Changed
- The application now spawns the shell **before** AppKit is initialised, which
  is what ADR-0002 always required. The PTY opens at 80×24 and is corrected with
  `TIOCSWINSZ` once the window's grid size is known.

### Removed
- `TermBuffer`, the M0 scaffolding, replaced by `Screen` and `Parser`.

### Fixed
- OSC sequences are terminated by `BEL` or `ST` (`ESC \`) only. Previously the
  sequence ended at the first byte in `0x40...0x7E`, so an OSC payload
  containing a letter leaked into rendered output.
- `CursorStyle` no longer derives from `rawValue`: DECSCUSR 0 and 1 both mean a
  blinking block and 6 is a steady bar, which a raw-value enum cannot express.
- Turning DECAWM off no longer sets the pending-wrap flag, so the last column is
  overwritten rather than wrapped onto a new line.

### Documentation
- `README.md`, `docs/ARCHITECTURE.md`, `docs/ROADMAP.md`, `CONTRIBUTING.md` and
  five ADRs.

## [0.0.1] — 2026-10-17

First scaffold. Not usable as a daily driver.

### Added
- PTY via `forkpty()`, with `TIOCSWINSZ` on resize (`CPTY`, `NymbraCore`).
- AppKit window with a CoreText-rendered character grid (`Nymbra`).
- Cell metrics measured from CoreText rather than assumed.
- Keyboard input and live window resize.
- `--pty-test` headless smoke test, suitable for CI.
- `Makefile` targets: `build`, `test`, `pty-test`, `check`, `clean`.

[Unreleased]: https://github.com/Davin-X/nymbra/compare/v0.4.0...HEAD
[0.4.0]: https://github.com/Davin-X/nymbra/compare/v0.3.0...v0.4.0
[0.3.0]: https://github.com/Davin-X/nymbra/compare/v0.2.1...v0.3.0
[0.2.1]: https://github.com/Davin-X/nymbra/compare/v0.2.0...v0.2.1
[0.2.0]: https://github.com/Davin-X/nymbra/compare/v0.1.0...v0.2.0
[0.1.0]: https://github.com/Davin-X/nymbra/compare/v0.0.1...v0.1.0
[0.0.1]: https://github.com/Davin-X/nymbra/releases/tag/v0.0.1
