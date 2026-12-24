"""The displayed version follows the selected source without build records."""

import importlib.util
import json
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location("write_llama_version", ROOT / "tool/write_llama_version.py")
version_tool = importlib.util.module_from_spec(spec)
spec.loader.exec_module(version_tool)


class WriteLlamaVersionTest(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.source = Path(self.temporary.name) / "source"
        self.source.mkdir()
        self.target = Path(self.temporary.name) / "assets/bin/llama_server_manifest.json"
        self.git("init", "-q")
        self.git("config", "user.name", "Version test")
        self.git("config", "user.email", "version@example.invalid")
        self.git("commit", "--allow-empty", "-qm", "source")

    def git(self, *arguments):
        return subprocess.check_output(["git", "-C", str(self.source), *arguments], text=True).strip()

    def result(self):
        return json.loads(self.target.read_text(encoding="utf-8"))

    def test_exact_source_tag(self):
        self.git("tag", "v1.1.1")
        version_tool.write_version(self.source, self.target)
        self.assertEqual(self.result(), {"version": "v1.1.1"})

    def test_untagged_source_uses_short_commit(self):
        version_tool.write_version(self.source, self.target)
        self.assertEqual(self.result(), {"version": self.git("rev-parse", "--short", "HEAD")})

    def test_selected_ref_is_preserved_without_extra_metadata(self):
        version_tool.write_version(self.source, self.target, "feature/search")
        self.assertEqual(self.result(), {"version": "feature/search"})


if __name__ == "__main__":
    unittest.main()
