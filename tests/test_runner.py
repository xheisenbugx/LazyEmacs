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
            if "--batch" in command or "unittest" in command:
                env = kwargs["env"]
                calls.append(env)
                for name in ("HOME", "XDG_CONFIG_HOME", "XDG_CACHE_HOME",
                             "XDG_DATA_HOME", "XDG_STATE_HOME", "USERPROFILE",
                             "APPDATA", "LOCALAPPDATA", "GNUPGHOME"):
                    self.assertNotEqual(env[name], inherited[name])
                    self.assertTrue(Path(env[name]).is_dir())
                for name in ("LAZYEMACS_PREFLIGHT", "LAZYEMACS_BYTE_COMPILE", "LAZYEMACS_TEST_SUITE",
                             "LAZYEMACS_UPDATE_DOCS", "EMACSLOADPATH",
                             "LAZYEMACS_USER_DIR", "EMACSDATA", "EMACSDOC"):
                    self.assertNotIn(name, env)
                if "unittest" in command:
                    self.assertIn("-B", command)
                    self.assertEqual(env.get("PYTHONDONTWRITEBYTECODE"), "1")
            return CompletedProcess(command, 0)

        with tempfile.TemporaryDirectory() as directory:
            inherited = {name: directory for name in
                         ("HOME", "XDG_CONFIG_HOME", "XDG_CACHE_HOME",
                          "XDG_DATA_HOME", "XDG_STATE_HOME", "USERPROFILE",
                          "APPDATA", "LOCALAPPDATA", "GNUPGHOME")}
            inherited.update({"LAZYEMACS_PREFLIGHT": "1", "LAZYEMACS_BYTE_COMPILE": "1",
                              "LAZYEMACS_TEST_SUITE": "unwanted.el",
                              "LAZYEMACS_UPDATE_DOCS": "1",
                              "EMACSLOADPATH": directory,
                              "LAZYEMACS_USER_DIR": directory,
                              "EMACSDATA": directory, "EMACSDOC": directory})
            with patch.dict(os.environ, inherited), patch.object(
                    sys, "argv", ["scripts/test.py", "--offline-only"]), patch(
                    "subprocess.run", side_effect=run):
                runpy.run_path(str(ROOT / "scripts/test.py"), run_name="__main__")
            self.assertEqual(len(calls), 2)
            self.assertNotEqual(calls[0]["HOME"], calls[1]["HOME"])
            self.assertTrue(all(not Path(env["HOME"]).exists() for env in calls))


if __name__ == "__main__":
    unittest.main()
