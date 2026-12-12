"""Check that a source archive can provide the documented distribution."""
from pathlib import Path
import subprocess
import sys
import tarfile
import tempfile
import unittest

ROOT = Path(__file__).resolve().parent.parent


class ExportTests(unittest.TestCase):
    def test_archive_contains_extras_lock_and_launcher(self):
        with tempfile.TemporaryDirectory() as directory:
            output = Path(directory) / "release.tar.gz"
            subprocess.run([sys.executable, str(ROOT / "scripts/export.py"), str(output)],
                           check=True, capture_output=True)
            with tarfile.open(output) as archive:
                names = set(archive.getnames())
                required = ["lazyemacs-lock.eld", "bin/lazyemacs-connect", "AGENTS.md"]
                required += [str(path.relative_to(ROOT))
                             for path in (ROOT / "lisp/extras").glob("*.el")]
                required += [str(path.relative_to(ROOT))
                             for path in (ROOT / "tests").glob("test_*.py")]
                self.assertFalse({"LazyEmacs/" + name for name in required} - names)
                self.assertTrue(archive.getmember("LazyEmacs/bin/lazyemacs-connect").mode & 0o111)
                self.assertFalse(any(name.startswith("LazyEmacs/" + private + "/")
                                     for name in names
                                     for private in ("user", "var", "etc", "elpa", ".git")))


if __name__ == "__main__":
    unittest.main()
