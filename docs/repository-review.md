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

## Independent review follow-up

The follow-up starts from PR head `ddb69c4c5c416178efc84cbbd9a105579f03edfd`.
CI run `48929571832` passed both Linux and both macOS jobs; both Windows
jobs failed on archive path expectations. All implementation regressions below
were reproduced on the unchanged pre-fix PR implementation, before fixes.
Using the pre-fix PR rather than original main is intentional: export and
runner coverage were added by this PR, and the review concerns that revision.

- A Windows-style pathlib fixture produced backslash archive member names;
  a source launcher explicitly chmodded to 0644 remained non-executable in
  the archive. Export now uses POSIX names and forces only the launcher to
  0755. A non-launcher 0640 fixture verifies preserved modes on Unix; Windows
  cannot represent that group-permission distinction. Expectations use POSIX
  paths too. This simulation supplements, rather than substitutes for, CI.
- A same-PID lock from another host was deleted by session unlock. The
  regression now verifies both foreign-lock preservation and own-lock removal.
- The doctor treated recycled Python PIDs as live owners, while session code
  treated process-probe errors as dead owners. One lightweight helper in the
  distribution module now returns running, stale, or unknown; both consumers
  preserve unknown ownership. Tests cover Emacs/non-Emacs metadata, missing
  command metadata, and probe errors. No eager session or package loading was
  added to the offline doctor.
- A three-language failure reported declaration order in the summary but
  reversed order in the error. Both now use lists normalized once after the
  install loop; the regression checks both strings.
- The runner's Python subprocess inherited the original home. Python and Emacs
  now use the same isolation helper with separate temporary directories. Tests
  inspect HOME, XDG paths, USERPROFILE, APPDATA, LOCALAPPDATA, GNUPGHOME and
  clearing of LAZYEMACS_USER_DIR, EMACSLOADPATH, EMACSDATA, EMACSDOC and test
  controls. Python runs with `-B` and inherited bytecode suppression for children.

Verification on the same isolated macOS/Emacs setup: full suite **168 ERT +
4 Python tests**, syntax checks and warning-free byte compilation; explicit
native compilation covers the same 29 non-mail modules. The new CI run and
independent re-review are pending. Original platform/GUI/mail and locking-race
limitations above still apply; no additional performance claim is made.

## Local process probing follow-up

Reviewed pre-fix head: `59657f6b514131910364aabed5aaf026c48e3fdc`.
Emacs 31.1's actual `process-attributes` documentation says a remote
`default-directory` selects the remote host and an unsupported API returns
nil. An offline synthetic file-name handler intercepted the real primitive
with operation `process-attributes`; no remote connection or remote command
was made. Thus both review findings were confirmed, not merely inferred.

Before the fix, five offline regressions failed: the helper invoked the remote
handler, treated unsupported nil results and empty command names as stale,
did not confirm local API support before declaring a PID absent, and probed
even without an available local context. A session regression also failed
because unknown ownership was discarded. The direct primitive-dispatch test
passed before and after, establishing that the synthetic setup exercises the
actual Emacs behavior.

The helper now selects an existing absolute local temporary or invocation
directory, rejecting relative/tilde names and file-handler-backed candidates
without expanding them remotely. The target PID and own-PID support probe run
under that local binding. Nil target attributes mean stale only when the same
API can inspect our own process; otherwise the result is unknown. Empty
command names are unknown too. Missing safe local context returns unknown
without probing. Session and doctor tests agree that unknown locks remain
owned and cannot be overwritten.

The stale-lock/doctor fixtures explicitly simulate a supported API instead
of assuming every platform supplies it. The real child-process lifecycle
test now skips on systems without working Emacs process metadata; synthetic
tests still exercise unsupported behavior. This is a portability adjustment
to the tests, not a claim that unsupported systems can detect dead owners.

Final isolated macOS verification: **175 ERT + 4 Python tests passed, zero
skipped**; syntax/read checks and project byte compilation passed without
warnings. Explicit native compilation again passed for 29 non-mail modules
without warnings; optional mu4e/mail remains skipped. All Emacs execution
used the disposable home/config/cache/package setup described above.

Previous CI run `48930525752` finished with all three offline jobs and Linux
and Windows integration passing. macOS integration aborted in `sesh-tests.el`
after `Fetch dir data failed with error: (error Selecting deleted buffer)`
and `error in process sentinel: End of file during parsing`. Local complete
runs did not reproduce this asynchronous directory-fetch failure; no speculative
Dirvish change was made. The next CI run and independent review must verify
the pushed revision, including whether that macOS failure recurs. GUI, other
interactive scenarios, and atomic-locking limitations remain unchanged.

## macOS asynchronous directory-fetch repair

Runs `48930525752` (job `150491406360`) and `48931276610` (job
`150493876417`) abort at the same point: after the first 15 session tests,
while the next lock test waits for a child Emacs. Both runs passed the Linux
and Windows integration jobs and all three offline jobs. The Windows export
repairs are therefore verified in both Windows jobs, not just simulated.

A disposable real Dirvish fetch delayed before producing output reproduces
`Fetch dir data failed with error: (error Selecting deleted buffer)` on
pre-fix head `9727ac78b69f69dc0240df7ee4a3c18d62115647`. The fetch output
buffer inherits the project directory, so session kill incorrectly includes
it among project buffers. Killing its process leaves a pending sentinel
without its output buffer; the fetch sentinel can then continue into the VC
fetch with missing data. This explains why an unrelated later test that
services process output exposes the earlier lifecycle violation. The deleted
buffer error was reproduced locally; the subsequent VC end-of-file cascade
was observed in CI, not separately forced locally.

The new regression gates the actual child fetch on a disposable file, asserts
that the still-running worker is not a kill candidate, closes the session,
releases the child, and verifies that its normal sentinel disposes of the
output buffer. It fails on unchanged original base `4677e111` and pre-fix PR
head, then passes after excluding Dirvish's `*dirvish-batch*` buffers from
session kill. Ordinary session terminal/process buffers are still killed by
the existing regression. No sentinel errors are suppressed in product code,
no package implementation is copied, and no suite is disabled. The exclusion
uses Dirvish's existing temporary-buffer prefix; package upgrades should keep
this real-fetch regression as a compatibility check.

The repaired session suite passes 39/39 tests, including the gated fetch;
ten independent repetitions passed (390 tests, no skips or sentinel errors).

## Architecture assessment and practical examples

The repository already has a coherent design: explicit ordered modules,
package.el/use-package declarations, centralized key tables, native language
fallbacks, and optional extras. The most useful improvements in this PR are
boundary repairs—exports, subprocess isolation, parser installation results,
and ownership/lifecycle checks—not another configuration framework.

### What this PR ships

[Practical examples](examples.md), linked from README and configuration docs,
add two copyable files under `examples/`. They demonstrate early options,
extras plus a late adjustment, deferred Org configuration, an uppercase
personal prefix, a private Python mode remapping, and a two-tab notes session.
The test loads those exact files through actual startup in a fresh disposable
Emacs, checks Evil normal/insert/visual key resolution, and exercises the
session declaration. An initial draft using lowercase `C-c u` was rejected
by the check because that is already the UI menu; the shipped uppercase
prefix preserves the existing keys. Archive tests require the examples and
guide. No distributed key table changed, so keymap regeneration is unnecessary.

| Area | Evidence and assessment |
|---|---|
| Documentation | Installation, workflows and generated keymaps are unusually detailed for a personal distribution. Configuration previously offered mostly commented snippets without a complete, exercised path from file placement to expected behavior. The new guide fills that gap; screenshots, graphical onboarding and live server troubleshooting remain unverified. |
| Module boundaries | Feature modules are understandable and the ordered loader makes dependencies visible. `init-distribution` remains usable without the session/package stack; shared process status belongs there because doctor and sessions need identical semantics. `init-sesh` combines persistence, locks, session selection and actions in one large file, so future growth deserves care; moving code now would obscure the confirmed fixes. |
| Startup and lazy loading | Dirvish is intentionally eager to install Dired advice before first use; Evil/keymaps and UI are foundational. Fresh startup leaves lsp-mode, Magit, Apheleia, Org and Ghostel deferred. The measured medians above show no speedup. Asynchronous work still has lifecycle costs: the macOS failure came from a later session kill, not slow startup. |
| Core/extras/user precedence | Early options, two Customize loads, modules, extras and final user config are explicit but require documentation. The examples demonstrate extras enabled early and overridden late. Keep the extra data file additive; changing to replacement semantics would silently disable users' configured bundles. |
| Maintainability/testability | Existing ERT suites cover real package integration and key precedence, not merely definitions. Offline contracts and Python archive/runner tests give fast boundary checks. The gated real fetch proves ordering without relying on macOS scheduling luck. Batch tests still cannot establish terminal/GUI behavior or server correctness. |
| Doctor/onboarding | Offline diagnosis is valuable before installation and must stay lightweight. Shared conservative process probing eliminates contradictory lock advice. Missing tools, build prerequisites and package state are reported; the doctor is not an automated repair engine and should not silently install tools or remove unverifiable locks. |
| LazyVim parity | Leader groups and tests document intended parity while preserving Emacs editing conventions. Full behavioral equivalence is neither established nor desirable for every feature; retain documented differences, Emacs mode keys and explicit user prefixes. Eglot is not a missing module: lsp-mode is the configured client. |
| Portability/packaging/CI | Source-only export now includes extras, lock, launcher and examples without private state. POSIX member names and explicit launcher permissions are tested with Windows-like source fixtures; recent real Windows jobs pass. Linux also passes. macOS exposed an asynchronous integration defect missed by ordinary local runs, reinforcing the value of keeping all six checks. Licensing remains unresolved and is an owner decision. |

### Prioritized optional follow-ups, not shipped refactors

| Priority | Follow-up and benefit | Cost / reason to defer |
|---|---|---|
| High | Small manual matrix for graphical startup, terminal keys, clipboard, daemon reconnect, live language server and first install. Closes the largest evidence gaps. | Requires real supported environments and external tools; batch mocks cannot certify these. |
| High | Design atomic session lock acquisition with stale-lock recovery and explicit ownership. Prevents simultaneous check/write races. | Needs a concurrency protocol and multi-process tests, including network filesystems; substantially broader than the conservative liveness fix. |
| Medium | Introduce a small session persistence/ownership boundary if another feature expands `init-sesh`. Makes isolated state tests easier. | First document invariants and callers; moving every helper now adds review churn without a measured behavioral gain. |
| Medium | Align grammar cache paths across supported Emacs builds and record cache-hit/install time. Could reduce CI bootstrap cost. | Current `var/treesit` vs `tree-sitter` difference must be checked on all platforms; no performance saving is measured yet. |
| Medium | Add optional-extra compilation and explicit upstream-warning inventory. Improves coverage beyond top-level modules. | Optional dependencies and third-party warning ownership need separation; do not turn an upstream warning backlog into ignored project warnings. |
| Medium | Document reproducible package/grammar provenance beyond the lock comparison file. Improves repeatability when archives move. | Immutable artifacts, retention and licensing need an owner policy; a wholesale package-manager migration is not justified. |
| Low | Extend the tested examples to one real formatter/LSP setup and screenshots. Helps new users connect prerequisites to results. | Needs external tool version policy and graphical review; the shipped examples deliberately run without those dependencies. |

Leave the package manager, single LSP client, explicit module order, centralized
key tables and working completion stack alone. No evidence here supports a
framework rewrite, blanket lazy-loading conversion, extra compatibility layer,
or claimed startup optimization. Keep functional changes small enough that a
regression can distinguish the old and new behavior.

### Final validation after the fetch repair and examples

On the same isolated macOS arm64 / Emacs 31.1 setup,
`python3 scripts/test.py` passed **177 ERT + 4 Python tests, zero skipped**,
including syntax/read checks, warning-free project byte compilation, the
real-fetch regression, disposable example startup and archive assertions.
Explicit native compilation passed all 29 non-mail top-level modules without
warnings. Optional mu4e compilation remains excluded because it is absent;
extras remain outside the compiler loops. Ten separate session-suite runs
passed 390/390 checks. `git diff --check` passed. No graphical testing or live
LSP session was performed, and no new startup speedup is claimed.

The next feature-branch CI run must verify the targeted macOS repair and the
new examples on all three platforms; six green checks and independent review
are still required. The PR remains draft.

## Example harness on builds without native compilation

Run `48933379008` finished with both Windows jobs and all three offline jobs
passing. Ubuntu integration (`150500797266`) and macOS integration
(`150500797308`) failed only `examples-tests.el`, before loading either the
example settings or distribution init. Both failed in the emitted child
script's `startup-redirect-eln-cache` call with
`void-variable native-comp-eln-load-path`. All 39 session tests passed on
macOS, including the real gated fetch, so the previous lifecycle repair now
has a successful macOS CI result. There was no new session failure.

The actual Emacs startup helper is defined even without native compilation;
its body reads and replaces `native-comp-eln-load-path` without a capability
guard. Checking only whether the function exists was therefore insufficient.
The harness now also requires that native cache state is bound. A build
without it still executes the entire examples startup and every behavior
assertion; only inapplicable native-cache redirection is omitted. Temporary
HOME/XDG/platform/user state and disabled compilation remain unchanged.

The regression inspects the actual emitted child script, simulates the
non-native capability boundary, and raises the same void-variable error if
the redirection API is wrongly invoked. It failed against the unchanged
`be1e905` harness before the guard and passes afterward. A native-capable
branch invokes the real helper and verifies the first cache path points
inside the disposable directory. This is a local simulation of the non-native
boundary, not a claim that the local Emacs binary lacks native compilation:
its built-in C variable cannot be unbound. The Ubuntu/macOS CI failures supply
the actual non-native evidence. Original main has neither this example
harness nor a call to this cache helper, so there is no production defect to
reproduce on main and no production code change.

After this guard, the isolated full runner passed **178 ERT + 4 Python tests,
zero skipped**, including both example tests, syntax/read checks and
warning-free project byte compilation. Explicit native compilation passed
all 29 non-mail modules without warnings; optional mu4e remains excluded.
`git diff --check` passed. Fresh cross-platform CI and independent re-review
remain pending; the PR stays draft and existing interactive-validation gaps
are unchanged.

## Recurrent Windows owner-lifecycle timeout: diagnostic revision

Head `4c3ebb5` passed Linux/macOS integration and all three offline jobs in run
`48933773717`; both example tests passed on all platforms. Windows integration
failed only `locks-protect-sessions-of-other-emacs` in job `150502100647`
(5.127088 seconds). The coordinator's single permitted retry reproduced the
same failure in job `150506936203` (5.146055 seconds). These are two real
reproductions on the unchanged PR; no further unchanged rerun was requested.
Three preceding Windows jobs passed that test in 0.185691–0.241797 seconds.
The immediately preceding passing revision has identical session test and
lock implementation files. Local unchanged-head testing passed 20 targeted
runs and three full session suites, so macOS alone cannot resolve this.

The existing timeout message was ambiguous: the predicate deliberately treats
both `running` and `unknown` as owned. It does not prove that the original
child survived termination. Emacs 31.1 `delete-process` immediately removes
its process object; on Windows, `sys_kill` may post a window-close message or
call asynchronous TerminateProcess. Windows process attributes use fresh
Toolhelp snapshots, independently of the Lisp process object's status.
Neither failing log recorded the target/own metadata or lock classification,
so delayed termination, missing metadata and PID reuse cannot yet be separated.
Sources: [Emacs process deletion](https://github.com/emacs-mirror/emacs/blob/emacs-31.1/src/process.c),
[Windows signal handling](https://github.com/emacs-mirror/emacs/blob/emacs-31.1/src/w32proc.c),
[Windows process attributes](https://github.com/emacs-mirror/emacs/blob/emacs-31.1/src/w32.c),
and [Microsoft termination semantics](https://learn.microsoft.com/en-us/windows/win32/api/processthreadsapi/nf-processthreadsapi-terminateprocess).

This revision is **diagnostic, not a product fix**. The real owner-child test
now records before-delete, after-delete and successful-stale observations;
its existing five-second failure includes a fresh observation. Fields are
PID, process-object status/exit code, target and own metadata availability,
command category (Emacs/other/empty/missing), parent PID, thread count, start
time, shared lock classification and whether the lock is still protected.
Command strings/arguments, paths, usernames and error contents are never
printed by the diagnostic helper. A fixture verifies exact allowed output
and redaction, including absent metadata and probe errors.

Observations are sequential, not atomic. Locally an immediately deleted
process can still have Emacs metadata while its Lisp object is already
`signal`; a later probe can be stale in the same observation. Extra probes
also change timing, so a green diagnostic Windows run alone would not prove
a repair. The next run is intended to collect evidence, especially at a
failure deadline. No lock behavior, unknown-owner safety, timeout, lifecycle
assertion or existing platform skip has changed. OS process-handle lifetime
is not directly observable through this diagnostic helper.

Local validation of the diagnostic revision: five independent session suites
passed **200/200** tests, zero skips. The full isolated runner passed **179
ERT + 4 Python tests**, zero skips, syntax/read checks and warning-free
project byte compilation. `git diff --check` passed. No production module
changed; the prior 29-module native compilation result was not rerun or
presented as new evidence. Normal cross-platform CI, particularly Windows
lifecycle output, and independent review remain pending.
