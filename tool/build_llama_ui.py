"""Build llama-server's UI from the selected checkout and its lockfile."""

import argparse
import os
from pathlib import Path
import subprocess

ROOT = Path(__file__).resolve().parents[1]


def ui_directory(source):
    chat = source / "ui/apps/chat"
    return chat if (chat / "package.json").is_file() else source / "tools/ui"


def build(source):
    commit = subprocess.check_output(["git", "-C", str(source), "rev-parse", "HEAD"], text=True).strip()
    ui = ui_directory(source)
    npm = "npm.cmd" if os.name == "nt" else "npm"
    environment = {**os.environ, "LLAMA_BUILD_NUMBER": commit[:7], "LLAMA_UI_OUT_DIR": str(ui / "dist")}
    # The chat app uses SvelteKit 3 while some tooling still declares Kit 2
    # peers. Install the committed lockfile without resolving extra peers.
    peer_args = ["--legacy-peer-deps"] if ui == source / "ui/apps/chat" else []
    subprocess.run([npm, "ci", "--no-audit", "--no-fund", *peer_args], cwd=ui, env=environment, check=True)
    subprocess.run([npm, "run", "build"], cwd=ui, env=environment, check=True)
    if not (ui / "dist/index.html").is_file():
        raise ValueError("UI build produced no index.html")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", nargs="?", type=Path, default=ROOT / "native-cache/llama.cpp")
    args = parser.parse_args()
    build(args.source.resolve())
