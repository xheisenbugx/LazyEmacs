# Workflows

How the pieces fit together for everyday work. Every key is listed in
[keymaps.md](keymaps.md); this page explains what happens when you press them.

- [Finding things](#finding-things)
- [Search and replace across a project](#search-and-replace-across-a-project)
- [Language servers, formatting, and diagnostics](#language-servers-formatting-and-diagnostics)
- [Debugging](#debugging)
- [Terminals](#terminals)
- [Tasks and tests](#tasks-and-tests)
- [Projects, sessions, and layouts](#projects-sessions-and-layouts)
- [Coding agents](#coding-agents)
- [Git](#git)
- [Structural editing](#structural-editing)
- [Notes and mail](#notes-and-mail)
- [Performance choices](#performance-choices)

## Finding things

On the dashboard, press <kbd>j</kbd> or <kbd>k</kbd> to move between actions
and <kbd>RET</kbd> to open one. Use <kbd>?</kbd> for the tour and <kbd>:</kbd>
to search actions. From a file, use <kbd>SPC h ?</kbd> and <kbd>SPC h a</kbd>.
<kbd>SPC h I</kbd> describes a setting. <kbd>SPC h P</kbd> lists startup
module times, library counts and garbage collections.

Every picker is Vertico + Orderless + Consult: type space-separated words in
any order, move with the arrows or <kbd>C-n</kbd>/<kbd>C-p</kbd>, and watch the
preview update. Type <kbd>&lt;</kbd> and a letter to narrow mixed lists (for
example `<f` shows only files in <kbd>C-x b</kbd>). Two keys work in every picker:

- <kbd>C-.</kbd> opens Embark actions for the highlighted candidate (open in
  another window, delete the file, copy its path, export all results, …).
- <kbd>M-R</kbd> or <kbd>SPC s R</kbd> reopens the last picker where you left it.

"Root" means the current project (the nearest Git repository or a directory
with `package.json`, `pyproject.toml`, `Cargo.toml`, `go.mod`, or
`.projectile`). "cwd" means the directory of the current buffer.

## Search and replace across a project

1. Press <kbd>SPC s r</kbd> and type the search. Local searches use grep
   when ripgrep is unavailable.
2. Press <kbd>RET</kbd>. The results become an editable grep buffer.
3. Edit the lines with any Vim command, including <kbd>:s</kbd> and macros.
4. <kbd>\\ c</kbd> finishes editing and counts changed file buffers. Save them with
   <kbd>SPC f s</kbd> or `M-x save-some-buffers`.

Edits apply to the source buffers immediately; there is no rollback other than
undo in each buffer. The same <kbd>\\ e</kbd> edit mode works in Occur and in
Dired, where it renames files.

<kbd>SPC s w</kbd> searches literally for the word under point or the selected
text. <kbd>SPC s t</kbd> finds `TODO:`, `FIXME:`, `HACK:` and similar comments.

## Language servers, formatting, and diagnostics

lsp-mode starts automatically, a quarter second after a file opens, **when its
language server is on your `PATH`**. Nothing is installed for you unless you ask:

- <kbd>SPC c m</kbd> installs a server that lsp-mode knows how to download
  (most npm-based servers). It lands in `var/lsp/servers/` and is detected the
  next time you open a file.
- Otherwise use your package manager: `brew install`, `apt install`,
  `npm install -g`, `pipx install`, `go install`, `rustup component add`, …

`SPC c l` shows what is attached. `M-x my/lsp-start`, `my/lsp-restart`, and
`my/lsp-shutdown` control the lifecycle, and <kbd>C-c L</kbd> is lsp-mode's full
command map.

Without a server, <kbd>gd</kbd>/<kbd>gr</kbd> fall back to xref (tags, Elisp,
grep) and <kbd>SPC c s</kbd> falls back to Imenu, so navigation still works.

**Formatting** (<kbd>SPC c f</kbd>) prefers the project's formatter through
Apheleia (Prettier, Biome, Black, Ruff, gofmt, rustfmt, …), then the language
server, then indentation. A `biome.json` selects Biome automatically, and a
directory-local `apheleia-formatter` overrides everything. In Visual state it
formats only the selection, which requires server range-formatting support.
Format-on-save is off until you toggle it: <kbd>SPC u f</kbd> globally or
<kbd>SPC u F</kbd> for one buffer.

**Diagnostics** are underlined as you type. Errors are not echoed while you
move around; <kbd>SPC c d</kbd> shows the message at point, <kbd>]d</kbd>
walks through them, and <kbd>SPC x x</kbd> opens a searchable list.

Optional visual extras (reference highlighting, breadcrumbs, inlay hints, code
lenses) are off by default because they request data on every cursor move.
Enable them together with `(setq my/lsp-visual-extras t)` in `user/early.el`,
or inlay hints alone with <kbd>SPC u h</kbd>.

## Debugging

<kbd>SPC d g</kbd> uses the local `my/debug-profiles` alist when configured.
It accepts the same named configurations as `dape-configs` and otherwise uses
Dape's defaults. Review project-local profiles before allowing them, since
adapters can launch programs.

LazyEmacs uses [Dape](https://github.com/svaante/dape), a Debug Adapter Protocol
client like nvim-dap. Install the adapter for your language first:

| Language | Adapter | Install |
|---|---|---|
| Python | debugpy | `pip install debugpy` in the project environment |
| Go | Delve | `go install github.com/go-delve/delve/cmd/dlv@latest` |
| Rust, C, C++ | CodeLLDB | Download the VS Code extension; see Dape's README |
| JavaScript, TypeScript | js-debug | See Dape's README for `js-debug` |

Then:

1. <kbd>SPC d b</kbd> sets a breakpoint (<kbd>SPC d B</kbd> for a condition).
2. <kbd>SPC d c</kbd> starts. Dape proposes configurations for the current
   file; complete the prompt or edit the arguments before <kbd>RET</kbd>.
3. Step with <kbd>SPC d O</kbd> (over), <kbd>SPC d i</kbd> (into),
   <kbd>SPC d o</kbd> (out), and <kbd>SPC d c</kbd> (continue).
4. Scopes, the call stack, and breakpoints open on the left; the REPL opens at
   the bottom. Variable values appear inline next to the code.
5. <kbd>SPC d t</kbd> terminates the session.

Profiling Emacs itself is on <kbd>SPC d p p</kbd>: press it once to start and
again to stop and open the report.

## Terminals

[Ghostel](https://github.com/dakra/ghostel) embeds libghostty, the terminal
engine from Ghostty. It is fast, handles full-screen programs, and runs on
macOS, Linux, and Windows. On first use it downloads a prebuilt native module
for your platform (or you can build one with `M-x ghostel-module-compile`).
Emacs builds without dynamic-module support open Eshell instead.

- <kbd>C-/</kbd> shows or hides this tab's project terminal at the bottom. The
  shell keeps running while hidden.
- <kbd>SPC f t</kbd> does the same as <kbd>C-/</kbd>; <kbd>4 SPC f t</kbd>
  starts a new shell at the project root.
- <kbd>SPC f T</kbd> shows the terminal for the current directory;
  <kbd>4 SPC f T</kbd> forces a new one.
- <kbd>Esc</kbd> then <kbd>C-h/j/k/l</kbd> leaves the terminal for the
  neighbouring window.
  <kbd>C-q</kbd> sends the next key straight to the shell when a program needs
  a key that Emacs would otherwise handle.

Terminals belong to the tab that opened them, so each layout keeps its own.

## Tasks and tests

**Tasks** (<kbd>SPC r r</kbd>) are discovered from the project:
`package.json` scripts (with the right npm/pnpm/yarn/bun), pytest,
`go test`/`go build`, `cargo test`/`cargo build`, and `make`. Pick one or type
a custom command. It runs in a compilation buffer where errors are clickable
and <kbd>]q</kbd>/<kbd>[q</kbd> step through them. <kbd>SPC r R</kbd> reruns the
last task and <kbd>SPC r T</kbd> runs one in a terminal instead. Add your own
with a reviewed `.dir-locals.el`:

```elisp
((nil . ((my/project-tasks . (("e2e" . "npm run test:e2e")
                               ("migrate" . "make migrate"))))))
```

**Tests** (<kbd>SPC t</kbd>) understand pytest, Vitest, Jest, and Go:

| Keys | Runs |
|---|---|
| <kbd>SPC t e</kbd> | Browse test files, likely definitions and the last result |
| <kbd>SPC t F</kbd> | Rerun failures recorded by pytest or Jest |
| <kbd>SPC t t</kbd> | The current file |
| <kbd>SPC t r</kbd> | The test around point (JS/TS needs the tree-sitter grammar) |
| <kbd>SPC t T</kbd> | The whole suite |
| <kbd>SPC t l</kbd> | The last test command, even after running other tasks |

Python uses the project's `.venv` when present, then `uv run` for uv projects
(without syncing), then `python` on `PATH`. JavaScript runners must already be
installed in the project. The nearest manifest determines the working
directory. Manager selection checks `packageManager` and lockfiles at each
level up to the project root, with the closest override winning. Test history and output are kept per project and
separately from other tasks.

Opening a project never runs anything; commands only run when you choose them.

## Projects, sessions, and layouts

LazyEmacs organizes work in three levels, all using Emacs's native tab bar:

- A **session** is a tab group, usually one per project, like a tmux session.
- A **layout** is a tab inside a session, holding an arrangement of windows.
  <kbd>SPC TAB TAB</kbd> creates one, <kbd>s-1</kbd>…<kbd>s-9</kbd> select them,
  <kbd>SPC TAB x</kbd> closes one, and <kbd>SPC TAB o</kbd> closes the others in
  this session only.
- **Buffers** are shared, so closing a layout never kills your files or shells.

The tab bar, always shown, holds the current session and its layouts; the
mode line shows the session name.

### Connecting

<kbd>SPC p w</kbd> shows open and saved sessions. In the picker, press
<kbd>M-.</kbd> for a read-only list of layouts and files. Git worktrees
and zoxide paths refresh in the background.

<kbd>s-p</kbd>, <kbd>SPC TAB g</kbd>, and <kbd>SPC p p</kbd> (also
<kbd>SPC f p</kbd> and <kbd>p</kbd> on the start screen) open one picker, in
the spirit of [sesh](https://github.com/joshmedeski/sesh). Narrow it by typing
a key and a space:

| Key | Shows |
|---|---|
| <kbd>s</kbd> | ● open sessions, the current one first |
| <kbd>d</kbd> | ◌ saved sessions that are closed |
| <kbd>c</kbd> | ⚙ sessions declared in your configuration |
| <kbd>w</kbd> | Git worktrees of the current repository |
| <kbd>p</kbd> | known projects |
| <kbd>z</kbd> | [zoxide](https://github.com/ajeetdsouza/zoxide) directories, when `zoxide` is installed |

Each entry shows its directory, Git branch, layout count, and when you last
used it. A directory that already has a session appears only once, as that
session. Choosing an entry switches to an open session, restores a saved one,
builds a declared one, or creates a session for a directory's project. Typing
a new name creates an empty session.

<kbd>SPC TAB '</kbd> (or <kbd>s-'</kbd>) returns to the previous session,
reopening it if it was closed.

### Detach, kill, and the picker's actions

- <kbd>SPC TAB d</kbd> **detaches**: it saves the session and closes its
  layouts, but keeps its buffers and shells running. Connect again to get the
  layouts back.
- <kbd>SPC TAB D</kbd> **kills**, after asking: it closes the layouts and kills
  the session's buffers (files, Dired, terminals and their processes under the
  session's directory), except buffers that another open session also shows.
  The saved layout stays until you forget it.

At least one session stays open; closing the last one opens "Main".

In the picker, <kbd>C-.</kbd> acts on the highlighted entry: <kbd>d</kbd>
detach, <kbd>D</kbd> kill, <kbd>r</kbd> rename, <kbd>x</kbd> forget the saved
file, <kbd>o</kbd> Dired, <kbd>g</kbd> Magit, <kbd>t</kbd> terminal,
<kbd>f</kbd> find file, <kbd>/</kbd> search, <kbd>w</kbd> new Git worktree as a
session (asks for a branch and creates `../REPO-BRANCH`), <kbd>b</kbd> rebuild
from its declaration, and <kbd>s</kbd> save. <kbd>SPC TAB w</kbd> also creates
a worktree session, and <kbd>SPC TAB c</kbd> clones a repository into
`lazyemacs-sesh-clone-directory` (`~/Workspace/` if it exists, otherwise `~/`)
in the background and connects to it.

### Session buffers

Buffers remember the sessions that showed them. <kbd>SPC ,</kbd> (and
<kbd>SPC f b</kbd>) list this session's buffers; type <kbd>a</kbd>
<kbd>SPC</kbd> for every buffer or <kbd>f</kbd> <kbd>SPC</kbd> for recent
files. <kbd>H</kbd>/<kbd>L</kbd> cycle through this session's buffers only.
Nothing is hidden for good: <kbd>SPC f B</kbd> is the plain buffer list. Set
`lazyemacs-sesh-scope-buffers` to nil to turn the scoping off.

### Saving and restoring

Each session is saved to its own file in `var/sessions/`: its layouts, the
files, Dired directories, and terminal directories they show, its project
directory, and when you last used it. Sessions are saved when you switch away,
detach, after a minute of idle time, and on exit, and they load only when you
connect. Remote files and directories offer a reconnect button. If part of
a layout cannot open, autosave pauses for that session. Review the affected
tabs before accepting a replacement with `M-x lazyemacs-sesh-save`.

When Emacs starts, it reopens the sessions that were open when it exited, with
the same one selected. Start with `--no-desktop` to skip that once, or set
`lazyemacs-sesh-restore-on-startup` to nil.

| Keys | Action |
|---|---|
| <kbd>SPC q s</kbd> | Reopen the sessions open at the last exit |
| <kbd>SPC q l</kbd> | Reopen the most recently used closed session |
| <kbd>SPC q S</kbd> | Save every open session now |
| <kbd>SPC q d</kbd> | Pause saving for all sessions until exit or <kbd>SPC q S</kbd> |
| <kbd>SPC q v</kbd> | Create a named snapshot |
| <kbd>SPC q V</kbd> | Recover a version in another session. With a prefix, recover one layout |
| <kbd>SPC q t</kbd> | List project approvals and revoke one |
| <kbd>SPC q i</kbd> | Import the desktop saved by earlier LazyEmacs versions |

Processes are never restored: a saved terminal comes back as a placeholder
where <kbd>RET</kbd> starts a fresh shell.

Each session has a lock file, so two Emacs processes can work on different
sessions. Connecting to a session that another running Emacs owns stops with
a message naming that process. A verified stale local lock can be reclaimed.
Unknown and foreign owners retain their locks. See the [upgrade notes](migration.md)
for interrupted writes and history retention.

**Upgrading:** earlier versions saved one desktop for everything. It is not
read automatically; run <kbd>SPC q i</kbd> (`lazyemacs-sesh-import-desktop`)
once to turn it into session files.

### Declaring sessions

Declare sessions you return to often in `user/config.el`. They appear under
<kbd>c</kbd> in the picker and are built the first time you connect; after
that they restore from their saved file (<kbd>C-.</kbd> <kbd>b</kbd> rebuilds
them):

```elisp
(lazyemacs-define-session "api"
  :root "~/Workspace/api"
  :layouts '(("code" :file "README.md")
             ("server" :file "src/main.go" :terminal "go run .")
             ("files" :dired "."))
  :startup (lambda () (message "Ready")))
```

A layout can `:file` (visit a file), `:dired` (show a directory), `:terminal`
(open a shell in the root and run a command, or `""` for just a shell), and
`:command` (call a command). Several keys split the layout's windows.

A project can also carry a `.lazyemacs-session.el` file with the same property
list (`:name`, `:layouts`, `:startup`), used when you connect to that project
the first time. It is read as data, never loaded. Files and directories open
right away; terminal commands and `:command`/`:startup` functions run only
after you agree once, and editing the file asks again. Opening a project still
never runs anything without your consent.

### From the shell

`bin/lazyemacs-connect` connects a running LazyEmacs (it uses `emacsclient`,
so start the server with `M-x server-start` or `emacs --daemon`):

```sh
lazyemacs-connect                    # the session for this directory
lazyemacs-connect ~/Workspace/api    # a project
lazyemacs-connect api                # a session by name
lazyemacs-connect -c .               # also open a frame if none is visible
lazyemacs-connect -s work api        # a server started with another name
```

It fits the usual terminal tools:

```sh
lazyemacs-connect "$(zoxide query api)"             # zoxide
sesh list | fzf | xargs lazyemacs-connect           # sesh's list
# tmux: open the current pane's directory in Emacs with prefix + e
bind-key e run-shell 'lazyemacs-connect "#{pane_current_path}"'
```

On Windows, call `emacsclient -n -e "(lazyemacs-sesh-cli-connect \"C:/path\")"`
directly; there is no wrapper script yet.

Session grouping comes from
[project-tab-sessions](https://github.com/xheisenbugx/project-tab-sessions).

## Coding agents

Agents such as [Claude Code](https://docs.anthropic.com/en/docs/claude-code)
and [Codex](https://github.com/openai/codex) run in Ghostel terminals that
belong to a session, so you can run several at once and still know which one
needs you.

### Starting

- <kbd>SPC a n</kbd> starts a task. Type what the agent should do; inside a Git
  repository, choose **here** (a new tab in this session) or **worktree** (a
  new branch `agent/<task>`, a worktree beside the repository and a session of
  its own, as <kbd>SPC TAB w</kbd> makes). <kbd>C-u SPC a n</kbd> asks which
  agent to use.
- <kbd>SPC a a</kbd> shows this session's agent beside the code, or hides it,
  starting one at the project root when there is none, as LazyVim's sidekick
  does. <kbd>SPC a d</kbd> hides it; it keeps running.

### Knowing which agent needs you

Claude Code and Codex report their state to the terminal themselves (with
OSC 7501, Ghostel's program status). LazyEmacs shows it everywhere:

| Glyph | State |
|---|---|
| ◆ | Blocked: waiting for your approval or an answer |
| ✗ | Failed |
| ✓ | Done, and you have not looked yet |
| ● | Working |
| ○ | Idle, waiting for a new task |
| ■ | Stopped; can be resumed |

- The mode line counts agents by state (` ◆1 ●2 `); click it to pick one.
- The tab bar marks each agent's tab, and names other sessions with an agent
  waiting (`api◆`); click one to go there.
- <kbd>SPC a j</kbd> jumps to the next agent that needs you, most urgent first,
  switching sessions as needed. Repeat it to walk them all.
- <kbd>SPC a s</kbd> picks any agent, grouped by session, most urgent first.
  Embark (<kbd>C-.</kbd>) on an entry: <kbd>r</kbd> review, <kbd>c</kbd> pull
  request, <kbd>s</kbd> stop, <kbd>R</kbd> resume, <kbd>x</kbd> close.
- <kbd>SPC a l</kbd> toggles a sidebar with every session's agents and how long
  ago each changed; <kbd>RET</kbd> shows one, and the picker's keys work on the
  line at point.
- When an agent needs you while you look elsewhere, a message says so (with
  what it waits for, such as "approve Write: notes.md"), plus a desktop
  notification when Emacs is not focused. `lazyemacs-agent-notify` turns this
  down.

Looking at a finished agent marks it as seen. An agent started by hand in any
Ghostel terminal is listed too when it reports its state. An agent that does
not report shows as idle while it runs.

### Giving agents context

<kbd>SPC a t</kbd> sends the selection or a reference to the current line
(`@src/app.ts#L42`), <kbd>SPC a f</kbd> the file, <kbd>SPC a v</kbd> the
selected text with its location, and <kbd>SPC a p</kbd> a prompt from
`lazyemacs-agent-prompts` (explain, review, fix this buffer's diagnostics,
write tests…). The text goes into the agent's prompt without being submitted,
so add to it and press <kbd>RET</kbd>.

### Reviewing and finishing

<kbd>SPC a C</kbd> compares commits in two worktrees of the same repository.
Before removing a worktree, <kbd>SPC a x</kbd> shows the branch, Git status and
unsaved buffers. If Git refuses removal, resolve the cause and retry the
same action on the stopped task.

- <kbd>SPC a r</kbd> opens the agent's changes in Magit: for a worktree task,
  everything since it branched, committed or not.
- <kbd>SPC a c</kbd> pushes the branch and opens a pull request with the GitHub
  CLI. Uncommitted changes come first: the agent can commit them for you, or
  Magit opens.
- <kbd>SPC a x</kbd> closes the task: it stops the agent and closes its tab, and
  for a worktree task also its session and the worktree (after asking about
  uncommitted changes). The branch is kept.

### Stopping and resuming

Sessions save their agents. Quitting Emacs or <kbd>SPC a k</kbd> stops an
agent; it comes back as a placeholder in its tab where <kbd>RET</kbd> (or
<kbd>SPC a R</kbd>) resumes the conversation. Claude uses the saved conversation
ID. Codex uses a recorded UUID when available. Set one with <kbd>SPC a I</kbd>.
Without one, LazyEmacs asks before using `codex resume --last`, which could
open a different chat from the same directory.
Detaching a session (<kbd>SPC TAB d</kbd>) leaves its agents running.

Add other agents to `lazyemacs-agents`:

```elisp
(add-to-list 'lazyemacs-agents '("aider" :program "aider" :args ("--no-auto-commits")))
```

## Git

<kbd>SPC g g</kbd> opens Magit, which covers staging, committing, rebasing,
stashing (<kbd>SPC g S</kbd>), and history. The gutter shows changed lines;
<kbd>]h</kbd>/<kbd>[h</kbd> move between hunks, and <kbd>SPC g h</kbd> previews,
stages, or resets the hunk under point. <kbd>SPC g B</kbd> opens the file or
selected lines on GitHub, GitLab, or similar, and <kbd>SPC g Y</kbd> copies
that link.

Gutter signs refresh on save and after Magit operations. For live signs while
typing, enable `M-x diff-hl-flydiff-mode`.

## Structural editing

With a tree-sitter grammar installed (<kbd>SPC h T</kbd>), the function text
object (<kbd>vaf</kbd>, <kbd>cif</kbd>), <kbd>]m</kbd>/<kbd>[m</kbd>, folding
(<kbd>za</kbd>), and <kbd>S</kbd> (select a syntax node with Flash) understand
the real syntax tree. Quote, bracket, argument, call, and tag objects work in
every buffer through syntax tables; they search the current line first and
then up to 500 lines around point. Counts and <kbd>.</kbd> repeat work as in
Vim. See [evil-textobj-plus](https://github.com/xheisenbugx/evil-textobj-plus)
for custom objects.

## Notes and mail

<kbd>SPC o p</kbd> captures a task with its source link in a project-specific
agenda file. <kbd>SPC o s</kbd> searches your notes and project tasks.

Org files live in `lazyemacs-org-directory` (default `~/org/`).
<kbd>SPC o c</kbd> captures a task, note, or journal entry; <kbd>SPC o a</kbd>
opens the agenda; <kbd>SPC o d</kbd> opens a daily dashboard of important
undated tasks, today's agenda, the next three days, and upcoming deadlines.
Python, shell, and Emacs Lisp source blocks can be executed after confirmation.

Mail through mu4e is optional; see [configuration.md](configuration.md#mail).

## Performance choices

The `balanced` preset retains the previous 1 GiB active GC threshold and
15-second idle delay. `low-memory` uses 128 MiB and 3 seconds. `throughput`
uses 1.5 GiB and 20 seconds. Allocation thresholds do not cap process memory. Use <kbd>SPC d p p</kbd> before and after a slow action for a
CPU and allocation profile.

- Previews wait for a short pause (0.2 s in the same buffer, 0.4 s for files and
  LSP results). Project-wide grep previews on demand with <kbd>M-.</kbd>.
- Native tree-sitter modes are selected once at startup from installed grammars,
  instead of probing on every file visit.
- lsp-mode uses plist messages, disables its own file watchers, and pipes local
  servers through [emacs-lsp-booster](https://github.com/blahgeek/emacs-lsp-booster)
  when it is installed. Set `my/lsp-booster-enabled` to nil to opt out.
- Garbage collection waits for idle time (gcmh), and nothing is native-compiled
  in the background while you work.
