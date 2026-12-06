"""Check Web UI source discovery across llama.cpp directory layouts."""

import importlib.util
from pathlib import Path
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location("build_llama_ui", ROOT / "tool/build_llama_ui.py")
build_tool = importlib.util.module_from_spec(spec)
spec.loader.exec_module(build_tool)


class BuildLlamaUiTest(unittest.TestCase):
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
