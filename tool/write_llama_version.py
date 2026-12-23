"""Write only the llama.cpp version displayed by the application."""

import argparse
import json
import os
from pathlib import Path
import subprocess

ROOT = Path(__file__).resolve().parents[1]


def write_version(source, target, version=None):
    if not version:
        tag = subprocess.run(["git", "-C", str(source), "describe", "--tags", "--exact-match", "HEAD"],
                             capture_output=True, text=True)
        version = tag.stdout.strip() if tag.returncode == 0 else subprocess.check_output(
            ["git", "-C", str(source), "rev-parse", "--short", "HEAD"], text=True).strip()
    target.parent.mkdir(parents=True, exist_ok=True)
    target.write_text(json.dumps({"version": version}, indent=2) + "\n", encoding="utf-8")
    print(f"llama.cpp version: {version}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("--output", type=Path, default=ROOT / "assets/bin/llama_server_manifest.json")
    parser.add_argument("--version", default=os.environ.get("LLAMA_CPP_TAG"))
    args = parser.parse_args()
    write_version(args.source, args.output, args.version)
