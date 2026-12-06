"""Apply the app's JNI server patch to the recorded llama.cpp revision."""

import json
from pathlib import Path
import shutil
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]


def prepare(source):
    pin = json.loads((ROOT / "native/llama/source.json").read_text())
    commit = subprocess.check_output(
        ["git", "-C", str(source), "rev-parse", "HEAD"], text=True).strip()
    if commit != pin["commit"]:
        raise ValueError(f"Expected llama.cpp {pin['commit']}, found {commit}")
    patch = ROOT / pin["patch"]
    command = ["git", "-C", str(source), "apply"]
    # Reapplying on a prepared checkout is a no-op. Git checks patch context,
    # allowing compatible revisions whose blob IDs or line numbers differ.
    applied = subprocess.run(command + ["--reverse", "--check", str(patch)],
                             stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    if applied.returncode != 0:
        subprocess.run(command + ["--check", str(patch)], check=True)
        subprocess.run(command + [str(patch)], check=True)
    for header in sorted((ROOT / pin["supportDirectory"]).glob("*.h")):
        shutil.copy2(header, source / "tools/server" / header.name)
    print(f"Prepared llama.cpp {commit} with JNI ABI {pin['jniAbi']}")


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit("usage: prepare_llama_jni.py <llama.cpp-source>")
    try:
        prepare(Path(sys.argv[1]).resolve())
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        sys.exit(str(error))
