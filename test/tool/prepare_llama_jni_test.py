"""Exercise JNI patch preparation with actual Git repositories."""

import importlib.util
import json
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location("prepare_llama_jni", ROOT / "tool/prepare_llama_jni.py")
prepare_tool = importlib.util.module_from_spec(spec)
spec.loader.exec_module(prepare_tool)


class PrepareLlamaJniTest(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name)
        previous_root = prepare_tool.ROOT
        prepare_tool.ROOT = self.root
        self.addCleanup(setattr, prepare_tool, "ROOT", previous_root)
        self.source = self.root / "source"
        self.source.mkdir()
        self.git("init", "-q")
        self.git("config", "user.name", "JNI test")
        self.git("config", "user.email", "jni-test@example.invalid")
        self.git("config", "core.autocrlf", "false")
        self.server = self.source / "tools/server/server.cpp"
        self.server.parent.mkdir(parents=True)
        self.original = ("".join(f"// header {index}\n" for index in range(6)) +
                         "int server() { return 0; }\n" +
                         "".join(f"// footer {index}\n" for index in range(6)))
        self.server.write_bytes(self.original.encode())
        self.git("add", ".")
        self.git("commit", "-qm", "test source")
        self.pin = {
            "commit": self.git("rev-parse", "HEAD").strip(), "jniAbi": 2,
            "patch": "patches/jni.patch", "supportDirectory": "patches/jni",
        }
        self.pin_path = self.root / "native/llama/source.json"
        self.pin_path.parent.mkdir(parents=True)
        self.write_pin()
        support = self.root / self.pin["supportDirectory"]
        support.mkdir(parents=True)
        (support / "servllama-jni.h").write_bytes(b"#pragma once\n")
        self.server.write_bytes(self.original.replace("return 0", "return 2").encode())
        (self.root / self.pin["patch"]).write_bytes(self.git("diff").encode())
        self.git("restore", "tools/server/server.cpp")

    def git(self, *arguments):
        return subprocess.check_output(["git", "-C", str(self.source), *arguments], text=True)

    def write_pin(self):
        self.pin_path.write_text(json.dumps(self.pin), encoding="utf-8")

    def test_applies_patch_and_copies_support_headers(self):
        prepare_tool.prepare(self.source)
        self.assertIn("return 2", self.server.read_text())
        self.assertEqual((self.server.parent / "servllama-jni.h").read_bytes(), b"#pragma once\n")

    def test_prepared_checkout_is_idempotent(self):
        prepare_tool.prepare(self.source)
        before = self.server.read_bytes()
        prepare_tool.prepare(self.source)
        self.assertEqual(self.server.read_bytes(), before)

    def test_accepts_compatible_selected_commit_with_different_patch_offsets(self):
        self.server.write_bytes(("// another upstream revision\n" + self.original).encode())
        self.git("commit", "-qam", "compatible upstream revision")
        self.pin["commit"] = self.git("rev-parse", "HEAD").strip()
        self.write_pin()
        prepare_tool.prepare(self.source)
        self.assertTrue(self.server.read_text().startswith("// another upstream revision\n"))
        self.assertIn("return 2", self.server.read_text())
        prepare_tool.prepare(self.source)

    def test_incompatible_selected_commit_fails_without_modifying_source(self):
        self.server.write_bytes(b"int different_entry() { return 42; }\n")
        self.git("commit", "-qam", "incompatible upstream revision")
        self.pin["commit"] = self.git("rev-parse", "HEAD").strip()
        self.write_pin()
        before = self.server.read_bytes()
        with self.assertRaises(subprocess.CalledProcessError):
            prepare_tool.prepare(self.source)
        self.assertEqual(self.server.read_bytes(), before)


if __name__ == "__main__":
    unittest.main()
