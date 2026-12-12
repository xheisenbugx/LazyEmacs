# Upgrading LazyEmacs

Save edited files and press <kbd>SPC q S</kbd> before upgrading. Restart
Emacs so the new session modules and package versions load together.
Your existing key bindings and private files still work.

## Sessions

Version-one session files keep their names. Each session gains a stable
history ID when it is next saved. Choose a distinct new name if a case-only
rename conflicts on your filesystem. The source stays in place until the new
save has been verified.

<kbd>SPC q V</kbd> opens a saved version as a separate session. Use
`C-u M-x lazyemacs-sesh-recover` to bring back one layout in a new tab.
Snapshots describe windows and paths. Save unsaved edits separately.
The five most recent previous saves and explicit snapshots live under
`var/sessions/history/`. Named snapshots persist until you remove them.
Forgetting a session removes the active save and leaves its history on disk.

A `.lock.claim` directory guards a lock change. If it persists after a crash,
check <kbd>SPC h D</kbd> and verify that no editor on any host is writing
that session before removing only the empty claim directory.

## Packages and privacy

<kbd>SPC l s</kbd> compares your installation with the updated lock.
Update Ghostel and its native module together for agent status. Older builds
can still run terminals and report unavailable status. The
[installation guide](installation.md#restoring-package-versions-from-the-lockfile)
covers strict package verification and unavailable versions.

To keep new task commands, test results and agent titles out of LazyEmacs
history, add `(setq lazyemacs-private-tasks t)` to `user/early.el` before
startup. This also disables automatic version copies. Session paths, branch
names, conversation IDs and explicit snapshot labels may still be saved.
Review older saves and histories separately. This setting does not erase
previous data or control shell history or an agent provider's own logs.

For terminals without icon fonts, add `(setq lazyemacs-icons nil)` to
`user/early.el`. Enable writing or development extras with <kbd>SPC l x</kbd>
then <kbd>p</kbd>. The defaults leave those extras off.

## Verification for this update

The local checks used macOS on Apple silicon and Emacs 31.1. A fresh
installation built all 15 configured grammars. A separate strict installation
matched all 78 package versions or Git commits. Both Dirvish extensions loaded
after installation even though their initial compilation reported missing
sibling libraries.

With the Ghostel module installed, 201 Emacs tests and four Python tests
passed. Without it, six terminal scenarios skipped and the rest passed.
Optional mail compilation needs mu4e and was skipped. Display checks covered
an 80×24 terminal and a macOS daemon client, resizing, text labels and both
themes. The agent tests use simulated CLIs. Linux and Windows remain for CI.
