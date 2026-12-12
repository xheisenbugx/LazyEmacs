"""Test the runner's process boundary without starting Emacs."""
import os
from pathlib import Path
import runpy
import sys
import tempfile
import unittest
from unittest.mock import patch
from subprocess import CompletedProcess

ROOT = Path(__file__).resolve().parent.parent


class RunnerTests(unittest.TestCase):
    def test_emacs_gets_disposable_home_and_clean_controls(self):
        calls = []

        def run(command, **kwargs):
            if "--batch" in command:
                env = kwargs["env"]
                calls.append(env)
                for name in ("HOME", "XDG_CONFIG_HOME", "XDG_CACHE_HOME",
                             "XDG_DATA_HOME", "XDG_STATE_HOME"):
                    self.assertNotEqual(env[name], inherited[name])
                    self.assertTrue(Path(env[name]).is_dir())
                for name in ("LAZYEMACS_BYTE_COMPILE", "LAZYEMACS_TEST_SUITE",
                             "LAZYEMACS_UPDATE_DOCS", "EMACSLOADPATH"):
                    self.assertNotIn(name, env)
            return CompletedProcess(command, 0)

        with tempfile.TemporaryDirectory() as directory:
            inherited = {name: directory for name in
                         ("HOME", "XDG_CONFIG_HOME", "XDG_CACHE_HOME",
                          "XDG_DATA_HOME", "XDG_STATE_HOME")}
            inherited.update({"LAZYEMACS_BYTE_COMPILE": "1",
                              "LAZYEMACS_TEST_SUITE": "unwanted.el",
                              "LAZYEMACS_UPDATE_DOCS": "1",
                              "EMACSLOADPATH": directory})
            with patch.dict(os.environ, inherited), patch.object(
                    sys, "argv", ["scripts/test.py", "--offline-only"]), patch(
                    "subprocess.run", side_effect=run):
                runpy.run_path(str(ROOT / "scripts/test.py"), run_name="__main__")
            self.assertTrue(calls)
            self.assertTrue(all(not Path(env["HOME"]).exists() for env in calls))


if __name__ == "__main__":
    unittest.main()
