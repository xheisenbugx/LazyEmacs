# Practical configuration examples

These recipes use the shipped [early settings](../examples/workflow-early.el)
and [late settings](../examples/workflow-config.el). They work together, or you
can merge only the sections you want. No extra package is needed beyond a
working LazyEmacs installation (Emacs 31.1+, installed distribution packages).
The Python recipe needs no grammar or language server. The session recipe
needs a local directory and a README; it runs no terminal commands.

## Install in the right place

Paths below are relative to your LazyEmacs installation. If you set
`LAZYEMACS_USER_DIR`, use that directory instead of `user/`. Open the actual
late-settings file with `SPC f c`. **Merge into existing files**; do not replace
your personal configuration. For a new configuration, from the installation
root in a POSIX shell:

```sh
mkdir -p user
cp -n examples/workflow-early.el user/early.el
cp -n examples/workflow-config.el user/config.el
```

These commands leave existing files alone. On Windows, create the `user`
folder and copy the two files to `early.el` and `config.el` with your file
manager, keeping existing files. Restart Emacs after editing early settings.

The exact order is distribution early-init → `user/early.el` →
`user/custom.el` → packages and core modules → enabled extras →
`user/custom.el` again → `user/config.el`. Customize can therefore override
an early value; a late setting wins over modules, extras and Customize.
For a package that has not loaded yet, put the override inside
`with-eval-after-load` in the late file. See [configuration](configuration.md)
for the full option list and precedence details.

## Quieter startup and a notes directory

The early example disables the dashboard and points Org at `~/notes/`.
It does not create that directory. Check `M-: lazyemacs-dashboard RET` returns
`nil` and `M-: lazyemacs-org-directory RET` shows your home’s notes path.
If Customize saved the same option, remove that saved override or deliberately
set the final value in `user/config.el`.

The late example sets `org-log-done` to `time` only when Org loads. Open an Org
file and check `M-: org-log-done RET`: marking a TODO done will record its time.
The recipe does not force Org to load at startup.

## Extras with a final personal adjustment

The early example enables `editor-subword` and `ui-relative-numbers`. CamelCase
word motions stop at component boundaries, and numbered code buffers use
relative lines. `SPC l x` shows both extras enabled. Extras selected in that
browser are **added** to early selections, not substituted for them; remove an
early selection from `user/early.el` and restart to disable it.

The late example hides line numbers in text-derived modes, including Org,
while code retains relative numbers. Open a code buffer and a plain text file;
check `M-: display-line-numbers-mode RET` and the gutter in each. Turning off
the extra alone does not remove the hook you copied into your late file.

## Personal keys that keep the shipped keys

The late example installs a separate **uppercase** `C-c U` prefix:

| Key | Result |
|---|---|
| `C-c U r` | Repeat the last compilation; run `M-x compile` once first |
| `C-c U s` | Save the current session layout |
| `C-c U c` | Open the projects/session picker |

Lowercase `C-c u` already belongs to the distribution’s UI menu. The example
checks the uppercase prefix before binding it and reports a clash rather than
overwriting an existing personal command. Choose another unused prefix in
both places if needed. `C-h k C-c U r` should describe `recompile`; verify in
the major modes you use, since a mode-local keymap can override global keys.
The automated example check resolves all three bindings in Evil normal,
insert and visual states. No distributed leader key changes.

## Use classic Python mode alongside native modes

The late example installs a private `python-mode` → `python-mode` remapping.
New `.py` buffers use classic Python mode even if the Python tree-sitter grammar
is installed; other languages keep their defaults. Reopen an existing Python
buffer or run `M-x normal-mode` and check `M-: major-mode RET`. Running
`M-x lazyemacs-refresh-language-modes` preserves this personal remapping.
Remove the remapping and restart to return to the distribution selection.

This changes the editing mode, not the LSP client: LazyEmacs uses lsp-mode and
can still start it when a suitable Python server is installed. It does not add
Eglot or install any server. [Installation](installation.md) lists external
tools; [troubleshooting](troubleshooting.md) explains the doctor.

## A two-tab notes session

The late example declares `notes` with a writing tab for `README.md` and a
file-browser tab. It creates no files and opens nothing until you connect.
Create `~/notes/README.md` yourself (or change the declared root to an existing
project). `SPC f p`, then choose `notes`: expect the `write` and `files` tabs.
Use `C-c U s` to save. Detach with `M-x lazyemacs-sesh-detach`, then reconnect
to restore the saved layout. A later declaration edit does not replace an
already saved layout: use the picker’s Embark **rebuild** action (`b`) when you
intend to rebuild it. See [session workflows](workflows.md) for trust, locks,
terminals and worktrees.

## Verification and exports

`python3 scripts/test.py` includes `tests/examples-tests.el`. It copies the
actual example files to a disposable user directory and starts a fresh batch
Emacs with installed packages and network installation disabled. Assertions
cover early values, extras, delayed Org settings, binding resolution, the
Python remapping and file mode, and creating/saving the two-tab session.
The Python export regression requires both example files and this guide in
the source archive. Tests do not touch a personal configuration.

Batch checks cannot verify graphical gutters, keyboard layouts or live LSP
traffic. The checks above are the short interactive follow-up for your machine.
