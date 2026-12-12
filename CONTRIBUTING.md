# Contributing to LazyEmacs

Thank you for helping! Bug reports, platform testing (especially Linux and
Windows), documentation, and features are all welcome.

## Ground rules

- **LazyVim first.** If LazyVim has a key for something, use the same key and
  label. Document any unavoidable difference in `docs/keymaps.md` under
  "Intentional differences".
- **Portable defaults.** Nothing may depend on a username, home-directory
  layout, mail account, credentials, or a locally installed package. Guard
  platform-specific code with `system-type` and explain the fallback.
- **Never commit private state:** `user/`, `var/`, `etc/`, and `elpa/` are ignored
  for a reason.
- **Keep modules readable.** One feature area per `lisp/init-*.el` file, a
  Commentary section explaining why, and comments on non-obvious choices.
  Match the surrounding style: `my/` for commands, `lazyemacs-` for public
  options and functions, `use-package` for every package.

## Development workflow

```sh
emacs --init-directory /path/to/your/checkout    # try your change
python3 scripts/test.py                           # every suite, plus a warning-free byte compile
python3 scripts/test.py --offline-only            # no packages needed
python3 scripts/test.py --benchmark               # include isolated workflow timings
emacs -Q --batch --load scripts/verify-lock.el    # compare versions and Git commits
LAZYEMACS_TEST_SUITE=lazyvim-keymap-tests.el emacs -Q --batch --load scripts/integration.el
```

The runner uses disposable home, XDG, and editor state directories and refuses
to download packages. The Python tooling regressions run in both modes; run them
alone with `python3 -m unittest discover -s tests -p 'test_*.py'`.
Install packages once with `emacs --batch --load scripts/bootstrap.el --grammars`.
The full suite uses the TypeScript grammar. The optional Ghostel tests also
need the matching native module. The benchmark includes cache misses and
hits, local picker assembly, a file visit, symbol completion, search when
ripgrep is installed, session restore and repeated previews. Measure startup
and interactive latency separately in a real frame.

### Changing keys

1. Edit the tables in `lisp/init-keymaps.el`. Every binding is
   `(KEY DESCRIPTION COMMAND)`.
2. Regenerate the reference:

   ```sh
   LAZYEMACS_UPDATE_DOCS=1 LAZYEMACS_TEST_SUITE=lazyvim-keymap-tests.el \
     emacs -Q --batch --load scripts/integration.el
   ```

3. If the key comes from LazyVim, add it to `my/lazyvim-reference-keys` in
   `tests/lazyvim-keymap-tests.el`.

### Adding a package

Declare it with `use-package` in the module it belongs to, defer it with
`:commands`, `:hook`, or `:defer` unless it must run at startup, and mention
new external tools in `docs/installation.md` and the doctor
(`lazyemacs-doctor` in `lisp/init-distribution.el`).

## Pull requests

Describe the user-visible problem, the new behavior, any migration effect for
existing users, and how you verified it: Emacs version, OS, graphical or
terminal, and which checks you ran or skipped. A passing batch run does not
prove graphical, cross-platform, or first-install behavior, so say what you
checked by hand. Changes to package sources, installation, native modules, or
command execution deserve an explicit note for reviewers.

## License

LazyEmacs uses [GPL-3.0-or-later](LICENSE). Keep third-party dependencies
separate and preserve their license notices.
