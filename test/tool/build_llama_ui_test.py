"""Check Web UI source discovery across llama.cpp directory layouts."""

import importlib.util
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location("build_llama_ui", ROOT / "tool/build_llama_ui.py")
build_tool = importlib.util.module_from_spec(spec)
spec.loader.exec_module(build_tool)


class BuildLlamaUiTest(unittest.TestCase):
    def test_build_uses_the_checkout_without_build_metadata(self):
        for layout in ("tools/ui", "ui/apps/chat"):
            with self.subTest(layout=layout), tempfile.TemporaryDirectory() as directory:
                source = Path(directory)
                ui = source / layout
                (ui / "dist").mkdir(parents=True)
                (ui / "package.json").write_text("{}")
                (ui / "dist/index.html").write_text("<html></html>")
                with patch.object(build_tool.subprocess, "check_output", return_value="123456789abcdef\n"), \
                     patch.object(build_tool.subprocess, "run") as run:
                    build_tool.build(source)
                self.assertEqual(run.call_count, 2)
                self.assertEqual(run.call_args_list[0].kwargs["cwd"], ui)
                self.assertEqual(run.call_args_list[0].kwargs["env"]["LLAMA_BUILD_NUMBER"], "1234567")
                self.assertIn("ci", run.call_args_list[0].args[0])
                self.assertEqual(run.call_args_list[1].args[0][1:], ["run", "build"])
                self.assertFalse((ui / ".servllama-build.json").exists())

    def test_previous_layout(self):
        with tempfile.TemporaryDirectory() as directory:
            source = Path(directory)
            ui = source / "tools/ui"
            ui.mkdir(parents=True)
            (ui / "package.json").write_text("{}")
            self.assertEqual(build_tool.ui_directory(source), ui)

    def test_chat_layout(self):
        with tempfile.TemporaryDirectory() as directory:
            source = Path(directory)
            ui = source / "ui/apps/chat"
            ui.mkdir(parents=True)
            (ui / "package.json").write_text("{}")
            self.assertEqual(build_tool.ui_directory(source), ui)


if __name__ == "__main__":
    unittest.main()
