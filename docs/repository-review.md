# Repository reliability review — 2026-12-11

Base: `4677e111de3b5937770c577f99e3fd197de1b4ae` (`origin/main`).
The review preserves the existing package.el/use-package, Evil, Consult,
lsp-mode, native tree-sitter, and per-session architecture. It focuses on
reproducible failures rather than replacing working subsystems.

## Changes and regression evidence

Each regression was run against the unchanged implementation from the base
before its fix. The full base was also tested separately after installing
all prerequisites. Tests simulate failed downloads and foreign session locks;
they do not need an actual second machine or an unreliable network.

| Finding | Before | After |
|---|---|---|
| Source exports omit every optional extra, the lockfile, and shell launcher. | Python archive-content regression fails with the missing paths. | Include those files, contributor instructions, and Python tests; verify launcher mode and excluded private directories. |
| The test runner inherits the user's home/XDG directories and check-control variables. | Process-boundary regression observes the original home. | Give each Emacs process a disposable home and platform state directories; clear inherited suite/compile/docs controls and Emacs load-path overrides. |
| Grammar installer treats a warning-only build failure as success. | Three ERT regressions fail because no error is signaled. | Verify parser availability, finish attempting other languages, then signal an error if any remain unavailable. |
| Session rename bypasses a foreign source lock or mutates tabs before rejecting a foreign destination lock. | Two session regressions fail; the destination-lock case changes the live session before erroring. | Check both locks before touching tabs, buffer ownership, or files. |
| Doctor uses only the PID to diagnose a session lock. | Foreign-host regression fails: host information is absent and the local PID decides ownership. | Parse the lock data and report foreign hosts as unverifiable here. |

Python regressions now run through `scripts/test.py`, including offline CI.
The existing CI workflow is retained with explicit read-only repository
permissions. Documentation now reflects the two Customize loads, the session
and agent modules, and the default exclusion of the kill ring from history.

## Review coverage

| Area | Assessment and verification |
|---|---|
| Entry points, distribution, core, package policy | Small ordered module loader; startup cleanup and strict batch behavior already present. Clean package bootstrap and offline load exercised. |
| Startup and lazy loading | Retained eager UI/modal foundations. Fresh batch loads leave lsp-mode, Magit, Apheleia, Org, and Ghostel unloaded. No startup optimization is claimed. |
| Completion, search, navigation, local actions | Existing tests cover picker behavior, literal searches, remote-file probing, project roots, result editing, and Dired/Magit key precedence. No speculative rewrites. |
| Evil, keymaps, structural editing | Existing keymap, operator, folding and text-object suites pass with installed grammars. Checked the common leader/navigation/LSP groups against the [LazyVim reference](https://www.lazyvim.org/keymaps). No keys changed; generated keymap documentation is unchanged. |
| Development, languages, booster, debug | lsp-mode is deliberately the only configured LSP client; Eglot is not a missing second client. Grammar failure reporting fixed. Ordinary JSON booster transport retained. Server installation, real LSP requests, formatter binaries, and DAP sessions were not exercised. |
| VCS, tools, tasks | Existing Git/project/task tests and Ghostel fake-agent integration pass. No real coding agent, user repository task, remote host, or external message was started. |
| Workspaces, sessions, agents | Existing round-trip, buffer ownership, worktree, terminal, and agent status tests pass; rename and lock diagnostics now respect foreign ownership. |
| UI, dashboard, editing, Org | Reviewed frame/font/clipboard hooks and Org capture/Babel defaults. Batch UI and command tests pass. Actual graphical behavior and system clipboard integration remain manual-test gaps. |
| Extras, lockfile, doctor, optional mail | Extras/lock suites pass; release export now includes extras. Doctor remains diagnostic. Mail was inspected but not loaded or compiled because mu4e is absent. |
| Documentation, exports, tests, CI | Corrected stale configuration details and export contents; Python regressions added to existing checks. No dependency sources or automatic package-update policy changed. |

## Local verification

macOS arm64, Emacs 31.1, Python 3.14.8. All Emacs invocations used `-Q
--batch`, a temporary HOME and XDG directories, isolated editor/cache paths,
and a disposable source copy. No symlinks to a live configuration were used.
The main checkout and the user's Emacs configuration were not modified.

- Before bootstrap, `python3 scripts/test.py` passed the eight offline tests;
  compilation and integration could not start because `no-littering` was
  absent. This was a missing prerequisite, not a fixed product defect.
- Fresh `scripts/bootstrap.el` installed 78 packages. Its upstream package
  compilation emitted 448 warning lines; these are not a warning-free
  third-party build. All 15 requested grammars then built, and the Ghostel
  v0.68.0 native module downloaded and loaded in the sandbox.
- Fully provisioned, unchanged base: **157 ERT tests passed, zero skipped**;
  the existing byte-compilation check passed without warnings.
- Final `python3 scripts/test.py`: **163 ERT and 2 Python tests passed,
  zero skipped**, with syntax/read checks and warning-free project byte
  compilation. Tooling alone uses
  `python3 -m unittest discover -s tests -p 'test_*.py'`.
- Explicit native compilation of all 29 non-mail top-level modules succeeded
  without warnings. Native compilation remains disabled during ordinary
  startup; this was an explicit review check.
- Source syntax/read checks, keymap tests, session round trips, full init
  loading, and `git diff --check` were exercised. Batch runs do not prove
  graphical frames, Linux/Windows behavior, or a full interactive first install.
  No graphical checks were performed by hand.

Three fresh batch processes per revision measured just loading early-init.el
and init.el with the same installed packages and empty editor state:

| Revision | Seconds | Median |
|---|---|---|
| Base | 1.3593, 1.3763, 1.3850 | 1.3763 |
| Improved | 1.2688, 1.3792, 1.3957 | 1.3792 |

These are local observations with warm OS caches and concurrent checks, not a
controlled benchmark of interactive startup. They support no speedup claim.
Both revisions reported 78 activated packages, no failed modules, and the
same unloaded deferred features.

## Follow-ups, not unconfirmed fixes

- Exercise real graphical/terminal frames, clipboard, daemon clients, LSP,
  debugger adapters, mail, and first interactive startup on supported systems.
- Existing session locks are a check-and-write protocol, not an atomic
  cross-process locking primitive. Simultaneous acquisition races remain.
- Forced grammar rebuilds can retain an already loaded parser; availability
  alone cannot certify that a replacement build succeeded in that process.
- CI currently caches `var/treesit`, while this Emacs build installed grammars
  under `tree-sitter`. Align that cache after checking all supported platforms.
- Third-party package warnings and moving archive/VC revisions remain; the
  lockfile is a comparison/restore tool, not an immutable archive mirror.
- Optional extras are syntax-checked and exercised by their suite but are not
  included in the existing top-level module byte/native compilation loops.
- Distribution licensing remains an owner decision. No license was invented,
  package implementation copied, merge performed, or auto-merge enabled.
