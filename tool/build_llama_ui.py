"""Build llama-server's UI from the application's pinned source and lockfile."""

import argparse
import hashlib
import json
import os
from pathlib import Path
import subprocess

ROOT = Path(__file__).resolve().parents[1]


def build(source):
    pin = json.loads((ROOT / "native/llama/source.json").read_text(encoding="utf-8"))
    commit = subprocess.check_output(["git", "-C", str(source), "rev-parse", "HEAD"], text=True).strip()
    if commit != pin["commit"]:
        raise ValueError("UI source does not match the pinned llama.cpp revision")
    ui = source / "tools/ui"
    npm = "npm.cmd" if os.name == "nt" else "npm"
    environment = {**os.environ, "LLAMA_BUILD_NUMBER": commit[:7], "LLAMA_UI_OUT_DIR": str(ui / "dist")}
    subprocess.run([npm, "ci", "--no-audit", "--no-fund"], cwd=ui, env=environment, check=True)
    subprocess.run([npm, "run", "build"], cwd=ui, env=environment, check=True)
    if not (ui / "dist/index.html").is_file():
        raise ValueError("UI build produced no index.html")
    metadata = {
        "sourceCommit": commit,
        "node": subprocess.check_output(["node", "--version"], text=True).strip(),
        "npm": subprocess.check_output([npm, "--version"], text=True).strip(),
        "packageLockSha256": hashlib.sha256((ui / "package-lock.json").read_bytes()).hexdigest(),
    }
    (ui / ".servllama-build.json").write_text(json.dumps(metadata, indent=2) + "\n", encoding="utf-8")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", nargs="?", type=Path, default=ROOT / "native-cache/llama.cpp")
    args = parser.parse_args()
    build(args.source.resolve())
