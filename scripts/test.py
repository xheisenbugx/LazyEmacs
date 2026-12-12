#!/usr/bin/env python3
"""Run every LazyEmacs ERT suite, with no package downloads or user state writes."""
import argparse
import os
from pathlib import Path
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parent.parent
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--offline-only", action="store_true", help="Check syntax and startup contracts without installed packages")
parser.add_argument("--benchmark", action="store_true", help="Measure an isolated editing workflow after validation")
parser.add_argument("--emacs", default=os.environ.get("EMACS", "emacs"), help="Emacs executable (default: EMACS or emacs)")
args = parser.parse_args()
if args.benchmark and args.offline_only:
    parser.error("--benchmark needs installed packages")
environment = {**os.environ, "LAZYEMACS_OFFLINE": "1", "PYTHONDONTWRITEBYTECODE": "1"}
# Shell settings must not silently change which checks run or rewrite docs.
for name in ("LAZYEMACS_PREFLIGHT", "LAZYEMACS_TEST_SUITE", "LAZYEMACS_BYTE_COMPILE", "LAZYEMACS_UPDATE_DOCS",
             "LAZYEMACS_USER_DIR", "EMACSLOADPATH", "EMACSDATA", "EMACSDOC"):
    environment.pop(name, None)
# Keep going after a failing suite so one run reports every failure.
failures = []


def isolated_run(command, extra=None):
    """Run Python or Emacs with disposable home and platform state paths."""
    env = {**environment, **(extra or {})}
    # user-emacs-directory alone does not isolate Org, tools, or XDG caches.
    # Give every process its own home, including on Windows, and clean it even
    # when startup fails.  The Lisp harness still reads ROOT/elpa for packages.
    with tempfile.TemporaryDirectory(prefix="lazyemacs-home-") as directory:
        for name, child in (("HOME", "home"), ("USERPROFILE", "home"),
                            ("XDG_CONFIG_HOME", "config"), ("XDG_CACHE_HOME", "cache"),
                            ("XDG_DATA_HOME", "data"), ("XDG_STATE_HOME", "state"),
                            ("APPDATA", "config"), ("LOCALAPPDATA", "data"),
                            ("GNUPGHOME", "gnupg")):
            path = Path(directory) / child
            path.mkdir(exist_ok=True)
            env[name] = str(path)
        return subprocess.run(command, cwd=ROOT, env=env)


def run(script, suite=None, label=None, extra=None):
    extra = dict(extra or {})
    if suite:
        extra["LAZYEMACS_TEST_SUITE"] = suite.name
    print(f"Checking {label or (suite.name if suite else script)}", flush=True)
    result = isolated_run([args.emacs, "-Q", "--batch", "--eval",
                                 "(setq native-comp-jit-compilation nil "
                                 "native-comp-enable-subr-trampolines nil)",
                                 "--load", script], extra)
    if result.returncode:
        failures.append(label or (suite.name if suite else script))


print("Checking Python tooling", flush=True)
if isolated_run([sys.executable, "-B", "-m", "unittest", "discover", "-s", "tests",
                 "-p", "test_*.py"]).returncode:
    failures.append("Python tooling")
run("scripts/check.el")
if failures:
    # Syntax or startup contracts are broken; the suites would only repeat it.
    raise SystemExit(f"Failed: {', '.join(failures)}")
if not args.offline_only:
    run("scripts/check.el", label="package preflight", extra={"LAZYEMACS_PREFLIGHT": "1"})
    if failures:
        raise SystemExit("Install dependencies once with emacs --batch --load scripts/bootstrap.el --grammars")
    # Needs installed packages; compiles into a temporary directory.
    run("scripts/check.el", label="byte compilation", extra={"LAZYEMACS_BYTE_COMPILE": "1"})
    for suite in sorted((ROOT / "tests").glob("*-tests.el")):
        if suite.name != "distribution-tests.el":
            run("scripts/integration.el", suite)
    if args.benchmark:
        run("scripts/integration.el", label="workflow timings",
            extra={"LAZYEMACS_TEST_SUITE": "../scripts/benchmark.el"})
if failures:
    raise SystemExit(f"Failed: {', '.join(failures)}")
print("All requested checks passed.", flush=True)
