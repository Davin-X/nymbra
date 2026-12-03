import Foundation

/// What a shell says about its own progress, so that the terminal can tell a
/// prompt from a command's output.
///
/// A shell that has been taught to do so writes `OSC 133 ; <mark>` before and
/// after each command: `A` when it is about to print a prompt, `B` when the
/// prompt ends and the command line begins, `C` just before the command runs,
/// and `D` when it has finished, carrying the exit status. `D` may omit the
/// status, which is why it is optional here rather than defaulted to success —
/// "the command finished and I was not told how" is a different fact from "the
/// command succeeded".
///
/// Without these marks a terminal sees one undifferentiated stream of bytes. It
/// cannot answer the question the whole of M4 rests on — did the thing I started
/// finish, and did it work? — and everything built on that answer (a badge, a
/// notification, a timeline of what ran and how long it took) has nowhere to
/// start. See docs/ROADMAP.md, M4, and `Parser.onShellMark`.
public enum ShellMark: Equatable, Sendable {
    /// `OSC 133 ; A` — the shell is about to print a prompt.
    case promptStart
    /// `OSC 133 ; B` — the prompt has been printed; the command line starts here.
    case commandStart
    /// `OSC 133 ; C` — the command is about to run. The payload is the line as it
    /// was typed, or `nil` when the shell did not say which command it is running.
    ///
    /// It is not the command that *ran*: aliases are not expanded, a variable is
    /// recorded as it was written, and no shell that reports this way claims
    /// otherwise. What it is, is what was asked for — which is what a record of
    /// what you ran is for.
    case commandExecuted(String?)
    /// `OSC 133 ; D` — the command finished, with its exit status when the shell
    /// reported one.
    case commandFinished(Int32?)
}

/// `%XX` back to bytes, which is how the command travels inside a `C` mark.
///
/// Percent-encoding is not decoration here: a command can contain a BEL or an
/// ESC, and either would end the sequence before the terminal had finished
/// reading it. The encoding is the one every shell and terminal that reports
/// commands already shares, so a command recorded by Nymbra is readable by
/// anything else that understands `OSC 133`, and the reverse.
///
/// Malformed input is left exactly as it was rather than guessed at or dropped: a
/// `%` not followed by two hex digits is a `%`. This runs on whatever a shell
/// sends, and a decoder that can surprise you is the wrong half of a protocol to
/// be clever in.
enum PercentEncoding {
    static func decode(_ text: String) -> String {
        let input = Array(text.utf8)
        var output = [UInt8]()
        output.reserveCapacity(input.count)
        var index = 0
        while index < input.count {
            let byte = input[index]
            if byte == 0x25, index + 2 < input.count,
               let high = hex(input[index + 1]), let low = hex(input[index + 2]) {
                output.append(high << 4 | low)
                index += 3
            } else {
                output.append(byte)
                index += 1
            }
        }
        // Not a validating decode: a byte sequence that is not UTF-8 becomes the
        // replacement character, because a command that came from a shell is
        // worth showing even when part of it cannot be read.
        return String(decoding: output, as: UTF8.self)
    }

    private static func hex(_ byte: UInt8) -> UInt8? {
        switch byte {
        case 0x30...0x39: return byte - 0x30                    // 0-9
        case 0x41...0x46: return byte - 0x41 + 10               // A-F
        case 0x61...0x66: return byte - 0x61 + 10               // a-f
        default: return nil
        }
    }
}

/// Teaching a shell to say what it is doing, without touching the user's files.
///
/// A shell emits `OSC 133` only if something tells it to, and that telling has
/// to happen from inside the shell's own startup. zsh reads its startup files
/// from `$ZDOTDIR`, so Nymbra starts it with `ZDOTDIR` pointing at a generated
/// directory whose files load the user's real ones first and then the snippet.
///
/// The user's home directory is never written to. `ZDOTDIR` is set in the
/// environment of that one child process, so no other terminal — and no `zsh`
/// the user runs by hand — is affected, and turning the setting off stops the
/// whole mechanism rather than undoing anything.
public struct ShellIntegration: Sendable {

    /// The startup files zsh reads, in the order it reads them, all from
    /// `$ZDOTDIR`. Every one of them is generated, the empty ones included: zsh
    /// asks for these files by name, so a name left out is one of the user's own
    /// files that would never run.
    public static let startupFiles = [".zshenv", ".zprofile", ".zshrc", ".zlogin", ".zlogout"]

    /// Added to the child's environment.
    public let environment: [String: String]

    private init(environment: [String: String]) {
        self.environment = environment
    }

    /// Whether `path` is a shell this knows how to set up.
    ///
    /// zsh only, so far, and that is not an oversight: a *login* bash reads
    /// `.bash_profile` and never `.bashrc`, so the same trick needs a different
    /// file and a different hook there. An integration that half works is worse
    /// than one that plainly does not exist yet.
    public static func supports(shell path: String) -> Bool {
        (path as NSString).lastPathComponent == "zsh"
    }

    /// Write the startup files into `directory`, standing in front of the shell
    /// startup that lives in `userZDOTDIR`.
    ///
    /// `marks` asks for `OSC 133` reporting; `prompt` asks the shell to wear a
    /// generated prompt. Either can be requested alone: a person who wants a
    /// Nymbra prompt has not thereby agreed to let Nymbra track their commands,
    /// and the reverse. The snippet is generated with only the parts that were
    /// asked for, so "off" is an absence rather than a flag the shell has to
    /// respect.
    public static func zsh(in directory: URL,
                           userZDOTDIR: String,
                           marks: Bool = true,
                           prompt: ZshPrompt? = nil) throws -> ShellIntegration {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try snippet(marks: marks).write(
            to: directory.appendingPathComponent("nymbra.zsh"),
            atomically: true, encoding: .utf8)
        for name in startupFiles {
            try startup(named: name).write(to: directory.appendingPathComponent(name),
                                           atomically: true, encoding: .utf8)
        }
        try writePromptStyle(prompt, in: directory)
        return ShellIntegration(environment: [
            "ZDOTDIR": directory.path,
            "NYMBRA_USER_ZDOTDIR": userZDOTDIR,
        ])
    }

    /// Where the user's own startup files are, going by the environment Nymbra
    /// was started with. Started from a Nymbra shell, its `ZDOTDIR` is a
    /// generated directory (perhaps another install's); using that as the
    /// user's would make the generated `.zshenv` source itself without end.
    public static func userZDOTDIR(inheritedFrom environment: [String: String]) -> String {
        // shortcut: any folder holding `nymbra.zsh` counts, a user's own too; mark
        // generated folders explicitly if that ever skips someone's files.
        func isGenerated(_ path: String) -> Bool {
            FileManager.default.fileExists(atPath: path + "/nymbra.zsh")
        }
        guard let inherited = environment["ZDOTDIR"] else { return NSHomeDirectory() }
        guard isGenerated(inherited) else { return inherited }
        if let user = environment["NYMBRA_USER_ZDOTDIR"], !isGenerated(user) { return user }
        return NSHomeDirectory()
    }

    /// The file every running shell reads before it draws a prompt, so a new
    /// style reaches open tabs without anything being typed into them. `nil`
    /// tells them to take their own prompt back.
    static func writePromptStyle(_ prompt: ZshPrompt?, in directory: URL) throws {
        func quoted(_ text: String) -> String {
            "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
        }
        try """
        # Generated by Nymbra; edits here are overwritten.
        __nymbra_style_on=\(prompt == nil ? 0 : 1)
        __nymbra_style_branch=\(prompt?.usesBranch == true ? 1 : 0)
        __nymbra_style_prompt=\(quoted(prompt?.prompt ?? ""))
        __nymbra_style_rprompt=\(quoted(prompt?.rightPrompt ?? ""))

        """.write(to: directory.appendingPathComponent("prompt-style.zsh"),
                  atomically: true, encoding: .utf8)
    }

    /// One generated startup file: the user's own, then — for the interactive
    /// one — the snippet.
    ///
    /// zsh looks `$ZDOTDIR` up again for every file, so the user's file runs with
    /// their own value (unset when they had none) and Nymbra's is put back after
    /// it. A file of theirs that moves `ZDOTDIR` is followed: the new place goes
    /// into `NYMBRA_USER_ZDOTDIR`, which is where the next file is read from.
    private static func startup(named name: String) -> String {
        // macOS's /etc/zshrc has already put the history under $ZDOTDIR, which is
        // Nymbra's. Put it back before the user's file, which may set its own.
        let historyLine = name == ".zshrc"
            ? "[[ $HISTFILE == $ZDOTDIR/.zsh_history ]] && HISTFILE=${NYMBRA_USER_ZDOTDIR:-$HOME}/.zsh_history\n"
            : ""
        // Then ZDOTDIR goes back to the user's: tools append to
        // $ZDOTDIR/.zshrc, and zsh reads their .zlogin from there.
        // shortcut: a nested zsh gets no integration; find another way to reach it
        // if people need that, without leaving ZDOTDIR on our folder.
        let snippetLine = name == ".zshrc" ? """

            source "${ZDOTDIR}/nymbra.zsh"
            if [[ ${NYMBRA_USER_ZDOTDIR:-$HOME} == $HOME ]]; then unset ZDOTDIR; else ZDOTDIR=$NYMBRA_USER_ZDOTDIR; fi

            """ : ""
        return """
        # Generated by Nymbra on every launch; edits here are overwritten.
        # Loads your own \(name) first, so your shell starts the way it always
        # has. Nymbra never writes to your files: delete this directory and your
        # shell is exactly as it was.
        #
        # A user who has no \(name) leaves this file ending with a non-zero
        # status, and that is fine: zsh does not look at the status of a startup
        # file. Measured, under `err_return` and under `set -e`, rather than
        # assumed — see the changelog.
        \(historyLine)typeset -g __nymbra_zdotdir=$ZDOTDIR
        if [[ ${NYMBRA_USER_ZDOTDIR:-$HOME} == $HOME ]]; then unset ZDOTDIR; else ZDOTDIR=$NYMBRA_USER_ZDOTDIR; fi
        [[ -r "${ZDOTDIR:-$HOME}/\(name)" ]] && source "${ZDOTDIR:-$HOME}/\(name)"
        export NYMBRA_USER_ZDOTDIR=${ZDOTDIR:-$HOME} ZDOTDIR=$__nymbra_zdotdir
        unset __nymbra_zdotdir
        \(snippetLine)
        """
    }

    /// The zsh snippet, kept here rather than in a bundle resource so that the
    /// one file a shell ever sources is one we can also read, copy and diff.
    ///
    /// A raw literal, so the escape sequences a terminal needs survive being
    /// written down as shell source.
    private static func snippet(marks: Bool) -> String {
        var text = """
        # Nymbra shell integration for zsh.
        #
        # Nymbra starts zsh with ZDOTDIR pointing at a small generated directory
        # whose startup files load your own first and then this one. Your files are
        # never edited, and turning the setting off puts your shell back exactly as it
        # was.

        [[ -o interactive ]] || return 0

        """
        if marks { text += marksSnippet + "\n" }
        return text + promptSnippet
    }

    /// The part that tells the terminal what the shell is doing, with OSC 133
    /// marks, because the terminal cannot work it out for itself: a prompt, a
    /// command, and a command's output are all just bytes coming back up the pty.
    ///
    ///   A   a prompt is about to be printed
    ///   C   the command is about to run, with the line as it was typed
    ///   D   the command finished, with its exit status
    ///
    /// `B`, which marks where the command line begins, is deliberately not sent.
    /// The only way to know when zsh has finished drawing the prompt is to define
    /// its `zle-line-init` widget, and that is the line editor — the one part of a
    /// shell where being second in line is worse than not being there at all.
    /// Nothing built here needs it yet, so it can wait.
    ///
    /// This part never changes the prompt, and nothing here is written to disk.
    private static let marksSnippet = #"""
    autoload -Uz add-zsh-hook 2>/dev/null || return 0

    typeset -g __nymbra_running=0

    # Percent-encodes a command into `$__nymbra_encoded` for the `C` mark below.
    #
    # Eight bytes are rewritten, and each one is there for a reason: BEL and ESC
    # would end the sequence before the terminal had finished reading it (BEL
    # terminates an OSC, ESC begins the `ESC \` it also accepts as a terminator); a
    # semicolon separates the mark's own key/value fields; a percent sign has to
    # survive being the escape character; and tab, newline, carriage return and
    # delete are control bytes a line can contain that a sequence does not carry —
    # the parser drops them — so they are encoded rather than lost.
    #
    # Everything else, spaces and quotes and pipes and UTF-8 included, travels
    # exactly as typed, so what comes out the other end is the command rather than a
    # mangled echo of it.
    #
    # It assigns rather than prints because `$(...)` would fork a subshell on every
    # command a person runs, and this runs on every command a person runs.
    function __nymbra_encode() {
      __nymbra_encoded=$1
      __nymbra_encoded=${__nymbra_encoded//'%'/'%25'}
      __nymbra_encoded=${__nymbra_encoded//$'\a'/'%07'}
      __nymbra_encoded=${__nymbra_encoded//$'\e'/'%1B'}
      __nymbra_encoded=${__nymbra_encoded//';'/'%3B'}
      __nymbra_encoded=${__nymbra_encoded//$'\t'/'%09'}
      __nymbra_encoded=${__nymbra_encoded//$'\n'/'%0A'}
      __nymbra_encoded=${__nymbra_encoded//$'\r'/'%0D'}
      __nymbra_encoded=${__nymbra_encoded//$'\x7f'/'%7F'}
    }

    function __nymbra_preexec() {
      __nymbra_running=1
      # `$1` is the line as typed. Nothing here reads the command out of the
      # prompt or off the screen; the shell is asked, because the shell knows.
      __nymbra_encode "$1"
      printf '\e]133;C;cmdline_url=%s\a' "$__nymbra_encoded"
    }

    function __nymbra_precmd() {
      # Not `status`: zsh keeps that name read-only as a synonym for `$?`, and
      # assigning to it aborts the hook before a single mark is sent.
      local __nymbra_status=$?
      if (( __nymbra_running )); then
        printf '\e]133;D;%d\a' "$__nymbra_status"
        __nymbra_running=0
      fi
      # Where the shell is (OSC 7), percent-encoded the same way as the command,
      # so it is right over ssh and for paths with spaces.
      __nymbra_encode "$PWD"
      printf '\e]7;file://%s%s\a' "${HOST-}" "$__nymbra_encoded"
      printf '\e]133;A\a'
    }

    # Prepended rather than appended: the status being reported is the command's,
    # and a prompt framework's own precmd has run commands of its own by the time
    # an appended hook would get to look at $?.
    precmd_functions=(__nymbra_precmd ${precmd_functions-})
    preexec_functions=(__nymbra_preexec ${preexec_functions-})
    """#

    /// The part that gives zsh the prompt the person picked.
    ///
    /// It is in every snippet, because a style can be chosen after the shell has
    /// started. Before each prompt it reads `prompt-style.zsh`, and acts only
    /// when that file has changed. The branch is put in `psvar[1]`; it is empty
    /// where there is no branch to show.
    private static let promptSnippet = #"""
    typeset -g __nymbra_style_file=${ZDOTDIR}/prompt-style.zsh __nymbra_style_seen=''
    typeset -g __nymbra_style_on=0 __nymbra_style_branch=0 __nymbra_style_worn=0
    typeset -g __nymbra_style_prompt='' __nymbra_style_rprompt=''
    typeset -g __nymbra_own_prompt='' __nymbra_own_rprompt=''
    function __nymbra_prompt_precmd() {
      local style=''
      [[ -r $__nymbra_style_file ]] && style=$(<$__nymbra_style_file)
      if [[ $style != "$__nymbra_style_seen" ]]; then
        __nymbra_style_seen=$style
        eval "$style"
        if (( __nymbra_style_on )); then
          # Kept so that turning the style off gives the person's prompt back.
          if (( ! __nymbra_style_worn )); then
            __nymbra_own_prompt=${PROMPT-}
            __nymbra_own_rprompt=${RPROMPT-}
            __nymbra_style_worn=1
          fi
          PROMPT=$__nymbra_style_prompt
          RPROMPT=$__nymbra_style_rprompt
        elif (( __nymbra_style_worn )); then
          PROMPT=$__nymbra_own_prompt
          RPROMPT=$__nymbra_own_rprompt
          __nymbra_style_worn=0
        fi
      fi
      (( __nymbra_style_on && __nymbra_style_branch )) || return 0
      # `symbolic-ref` names the branch, even before its first commit; a detached
      # HEAD has none, so its short commit is shown. Stderr is dropped: "not a git
      # repository" is not a problem to report on every prompt.
      #
      # Git is deliberately not run inside the folders macOS protects
      # (Documents, Desktop, Downloads): asking it to look at one of them makes
      # the system put up a permission dialog on every new tab, and a branch name
      # is not worth that. The prompt simply shows no branch there.
      case "$PWD" in
        "$HOME/Documents"|"$HOME/Documents"/*|"$HOME/Desktop"|"$HOME/Desktop"/*|"$HOME/Downloads"|"$HOME/Downloads"/*)
          psvar[1]=''
          ;;
        *)
          psvar[1]=$(git symbolic-ref --short -q HEAD 2>/dev/null ||
                     git rev-parse --short HEAD 2>/dev/null) || psvar[1]=''
          ;;
      esac
    }
    precmd_functions=(__nymbra_prompt_precmd ${precmd_functions-})

    # Nymbra sends SIGWINCH after a style change, so a waiting prompt redraws at
    # once; what is half typed stays. Someone's own handler is left alone, and
    # their shell takes the style at its next prompt instead.
    # `$(trap)` comes back empty in zsh, so the list goes through a file.
    trap >| ${ZDOTDIR}/.traps.$$
    if (( ! $+functions[TRAPWINCH] )) && [[ $(<${ZDOTDIR}/.traps.$$) != *' WINCH'* ]]; then
      function TRAPWINCH() {
        [[ -r $__nymbra_style_file && $(<$__nymbra_style_file) != "$__nymbra_style_seen" ]] || return 0
        __nymbra_prompt_precmd
        zle && zle reset-prompt
        return 0
      }
    fi
    command rm -f ${ZDOTDIR}/.traps.$$

    """#
}

extension Configuration {

    /// The shell integration this configuration asks for, or `nil` when it asks
    /// for none.
    ///
    /// There are two reasons to generate the files: reporting marks (the
    /// behaviour setting) and wearing a prompt (a prompt style with "Apply in
    /// zsh tabs" on). They are independent, so selecting a prompt does not turn
    /// command tracking on, and enabling tracking does not take the person's own
    /// prompt away. Both travel through one `ZDOTDIR`, because zsh reads startup
    /// files from one place.
    ///
    /// The files are rewritten on every call, which is what makes the answer
    /// always match the settings: turning either one off has nothing to undo, it
    /// just stops pointing `ZDOTDIR` at them. A shell already running keeps
    /// whatever environment it was started with; only the prompt style reaches
    /// it, through `updatePromptStyle`.
    ///
    /// Returns `nil` if the files cannot be written — a terminal that refused to
    /// open a window because it could not write its own shell helper would be a
    /// worse bug than the one it was reporting. The visible result is then the
    /// same as both settings being off.
    public func shellIntegration(
        in supportDirectory: URL = Configuration.supportDirectory,
        userZDOTDIR: String = ShellIntegration.userZDOTDIR(
            inheritedFrom: ProcessInfo.processInfo.environment)
    ) -> ShellIntegration? {
        let prompt = wantedPrompt
        guard behaviour.shellIntegration || prompt != nil else { return nil }
        return try? ShellIntegration.zsh(
            in: supportDirectory.appendingPathComponent("shell"),
            userZDOTDIR: userZDOTDIR,
            marks: behaviour.shellIntegration,
            prompt: prompt)
    }

    /// Tell shells that are already running about the prompt style. Does nothing
    /// if no shell was ever given the files.
    public func updatePromptStyle(in supportDirectory: URL = Configuration.supportDirectory) {
        let directory = supportDirectory.appendingPathComponent("shell")
        guard FileManager.default.fileExists(atPath: directory.path) else { return }
        do {
            try ShellIntegration.writePromptStyle(wantedPrompt, in: directory)
        } catch {
            FileHandle.standardError.write(Data("nymbra: prompt style not saved: \(error)\n".utf8))
        }
    }

    private var wantedPrompt: ZshPrompt? {
        guard appearance.promptStyleApplied else { return nil }
        return PromptStyle(stored: appearance.promptStyle)
            .zshPrompt(palette: Palette(preset: colours.preset, overrides: colours.overrides))
    }
}
