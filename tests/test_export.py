"""Check that a source archive can provide the documented distribution."""
from pathlib import Path, PureWindowsPath
import runpy
import shutil
import subprocess
import sys
import tarfile
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parent.parent


class ExportTests(unittest.TestCase):
    def export_fixture(self, directory, windows_paths=False):
        root = Path(directory) / "source"
        (root / "scripts").mkdir(parents=True)
        shutil.copy2(ROOT / "scripts/export.py", root / "scripts/export.py")
        for name in ("init.el", "early-init.el", "README.md", ".gitignore",
                     "CONTRIBUTING.md", "CHANGELOG.md", "AGENTS.md",
                     "LICENSE", "lazyemacs-lock.eld", "bin/lazyemacs-connect", "lisp/extras/example.el"):
            file = root / name
            file.parent.mkdir(parents=True, exist_ok=True)
            file.write_text("fixture\n")
            file.chmod(0o644)
        (root / "README.md").chmod(0o640)
        output = Path(directory) / "release.tar.gz"
        relative_to = Path.relative_to

        def relative(path, other):
            result = relative_to(path, other)
            return PureWindowsPath(result) if windows_paths else result

        with patch.object(sys, "argv", ["export.py", str(output)]), patch.object(
                Path, "relative_to", relative), patch(
                "pathlib.Path", side_effect=lambda *args:
                PureWindowsPath(*args) if windows_paths and args == ("LazyEmacs",)
                else Path(*args)):
            runpy.run_path(str(root / "scripts/export.py"), run_name="__main__")
        return output

    def test_windows_style_relative_paths_have_posix_archive_names(self):
        with tempfile.TemporaryDirectory() as directory:
            with tarfile.open(self.export_fixture(directory, windows_paths=True)) as archive:
                self.assertIn("LazyEmacs/lisp/extras/example.el", archive.getnames())
                self.assertFalse(any("\\" in name for name in archive.getnames()))

    def test_launcher_without_execute_bits_is_portable(self):
        with tempfile.TemporaryDirectory() as directory:
            with tarfile.open(self.export_fixture(directory)) as archive:
                self.assertEqual(archive.getmember("LazyEmacs/bin/lazyemacs-connect").mode, 0o755)
                # Windows does not preserve Unix group permission distinctions.
                if sys.platform != "win32":
                    self.assertEqual(archive.getmember("LazyEmacs/README.md").mode, 0o640)

    def test_archive_contains_extras_lock_and_launcher(self):
        with tempfile.TemporaryDirectory() as directory:
            output = Path(directory) / "release.tar.gz"
            subprocess.run([sys.executable, str(ROOT / "scripts/export.py"), str(output)],
                           check=True, capture_output=True)
            with tarfile.open(output) as archive:
                names = set(archive.getnames())
                required = ["LICENSE", "lazyemacs-lock.eld", "bin/lazyemacs-connect", "AGENTS.md"]
                required += [path.relative_to(ROOT).as_posix()
                             for path in (ROOT / "lisp/extras").glob("*.el")]
                required += [path.relative_to(ROOT).as_posix()
                             for path in (ROOT / "tests").glob("test_*.py")]
                required += ["examples/workflow-early.el", "examples/workflow-config.el",
                             "docs/examples.md", "tests/examples-tests.el"]
                self.assertFalse({"LazyEmacs/" + name for name in required} - names)
                self.assertTrue(archive.getmember("LazyEmacs/bin/lazyemacs-connect").mode & 0o111)
                self.assertFalse(any(name.startswith("LazyEmacs/" + private + "/")
                                     for name in names
                                     for private in ("user", "var", "etc", "elpa", ".git")))


if __name__ == "__main__":
    unittest.main()
