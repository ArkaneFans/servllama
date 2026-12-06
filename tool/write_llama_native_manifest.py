"""Verify and record the JNI bundle from a retained-accelerator or full build."""

import argparse
import hashlib
import json
import os
from pathlib import Path
import subprocess

from verify_android_bundle import JNI_SERVER_EXPORTS, SYSTEM_LIBRARIES, elf_dynamic, elf_loads
from build_llama_ui import ui_directory

ROOT = Path(__file__).resolve().parents[1]
ACCELERATORS = ROOT / "native/llama/accelerators.android-arm64-v8a.json"


def digest(path):
    checksum = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            checksum.update(chunk)
    return checksum.hexdigest()


def verify_accelerators(directory):
    metadata = json.loads(ACCELERATORS.read_text(encoding="utf-8-sig"))
    for library in metadata["libraries"]:
        path = directory / library["name"]
        if (not path.is_file() or path.stat().st_size != library["bytes"] or
                digest(path) != library["sha256"]):
            raise ValueError(f"Retained accelerator differs from its pin: {library['name']}")
    return metadata


def write_manifest(directory, ndk, build_dir, source, accelerators_rebuilt=False):
    retained = None if accelerators_rebuilt else verify_accelerators(directory)
    pin = json.loads((ROOT / "native/llama/source.json").read_text())
    retained_names = {library["name"] for library in retained["libraries"]} if retained else set()
    readelf = ndk / "toolchains/llvm/prebuilt/linux-x86_64/bin/llvm-readelf"
    libraries = []
    for path in sorted(directory.glob("*.so")):
        if not path.name.startswith(("libggml", "libllama", "libmtmd")):
            continue
        dynamic = subprocess.check_output([str(readelf), "-dW", str(path)], text=True)
        needed = [line.split("[")[1].split("]")[0] for line in dynamic.splitlines()
                  if "(NEEDED)" in line]
        data = path.read_bytes()
        machine, loads = elf_loads(data)
        if path.name.startswith("libggml-htp-"):
            if machine != 164:
                raise ValueError(f"Expected Hexagon ELF: {path.name}")
        else:
            if machine != 183 or any(load["alignment"] < 16384 or
                                    (load["address"] - load["offset"]) % 16384 for load in loads):
                raise ValueError(f"Expected 16 KiB-aligned AArch64 ELF: {path.name}")
            _, exports = elf_dynamic(data)
            if path.name == "libllama-server-impl.so" and JNI_SERVER_EXPORTS - exports:
                raise ValueError("Server implementation is missing JNI entry points")
        accelerator = path.name.startswith(("libggml-htp-", "libggml-hexagon", "libggml-opencl"))
        libraries.append({
            "name": path.name, "bytes": path.stat().st_size, "sha256": digest(path),
            "provenance": "retained-accelerator" if path.name in retained_names else (
                "rebuilt-accelerator" if accelerator else "rebuilt-host"),
            "needed": needed,
        })
    names = {library["name"] for library in libraries}
    for library in libraries:
        if library["name"].startswith("libggml-htp-"):
            continue
        missing = set(library["needed"]) - names - SYSTEM_LIBRARIES
        if missing:
            raise ValueError(f"Missing dependencies for {library['name']}: {sorted(missing)}")
    ndk_properties = dict(line.split(" = ", 1) for line in
                          (ndk / "source.properties").read_text().splitlines() if " = " in line)
    ui = ui_directory(source)
    ui_build = json.loads((ui / ".servllama-build.json").read_text(encoding="utf-8-sig"))
    if ui_build["sourceCommit"] != pin["commit"] or ui_build["packageLockSha256"] != digest(ui / "package-lock.json"):
        raise ValueError("Server UI does not match the pinned source/dependencies")
    ui_assets = [{"path": str(path.relative_to(ui / "dist")), "sha256": digest(path)}
                 for path in sorted((ui / "dist").rglob("*")) if path.is_file()]
    ui_build["assetCount"] = len(ui_assets)
    ui_build["assetTreeSha256"] = hashlib.sha256(json.dumps(ui_assets, sort_keys=True).encode()).hexdigest()
    ui_build["svelteVersion"] = json.loads((ui / "dist/_app/version.json").read_text())["version"]
    files = [ROOT / pin["patch"], ROOT / "patches/llama.cpp/build_jni_host_android.sh",
             ROOT / "patches/llama.cpp/build_snapdragon_android.sh",
             ROOT / "patches/llama.cpp/CMakeUserPresets.servllama.json",
             ROOT / "patches/llama.cpp/package_jni_libs.py",
             ROOT / "tool/build_llama_ui.py",
             ROOT / "tool/prepare_llama_jni.py", ROOT / "tool/write_llama_native_manifest.py"]
    files.extend(sorted((ROOT / pin["supportDirectory"]).glob("*.h")))
    cache = (build_dir / "CMakeCache.txt").read_text()
    flags = {}
    for line in cache.splitlines():
        if not line.startswith(("#", "//")) and ":" in line and "=" in line:
            key, value = line.split("=", 1)
            key = key.split(":")[0]
            if key.startswith(("ANDROID_", "GGML_", "LLAMA_")) and not any(
                    word in key for word in ("PATH", "DIR", "ROOT", "FILE", "BINARY", "SOURCE")):
                flags[key] = value
    manifest = {
        "schemaVersion": 1, "source": pin,
        "build": {"abi": "arm64-v8a", "minSdk": 28, "ndk": ndk_properties["Pkg.Revision"],
                  "stl": "c++_static", "pageSize": 16384, "flags": flags, "webUi": ui_build},
        "inputs": [{"path": str(path.relative_to(ROOT)).replace("\\", "/"), "sha256": digest(path)}
                   for path in files],
        "accelerators": {"provenance": "retained", **retained["source"]} if retained else {
            "provenance": "rebuilt-with-host",
            "toolchainImage": os.environ.get("SNAPDRAGON_IMAGE"),
            "toolchainDigest": os.environ.get("SNAPDRAGON_IMAGE_DIGEST"),
            "hexagonSdkRoot": os.environ.get("HEXAGON_SDK_ROOT"),
            "hexagonToolsRoot": os.environ.get("HEXAGON_TOOLS_ROOT"),
        },
        "libraries": libraries,
    }
    target = ROOT / "native/llama/android-arm64-v8a.json"
    target.write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")
    if accelerators_rebuilt:
        ACCELERATORS.write_text(json.dumps({
            "schemaVersion": 1,
            "source": {"bundleVersion": pin["version"].split("+servllama-jni.", 1)[0],
                       "hostBuildCommit": pin["commit"], **manifest["accelerators"]},
            "libraries": [library for library in libraries
                          if library["provenance"] == "rebuilt-accelerator"],
        }, indent=2) + "\n", encoding="utf-8")
    (ROOT / "assets/bin/llama_server_manifest.json").write_text(json.dumps({
        "version": pin["version"].split("+servllama-jni.", 1)[0],
    }, indent=2) + "\n", encoding="utf-8")
    print(f"Recorded {len(libraries)} llama.cpp libraries; accelerator provenance: {'rebuilt' if accelerators_rebuilt else 'retained'}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("--verify-accelerators", action="store_true")
    parser.add_argument("--accelerators-rebuilt", action="store_true",
                        help="Record a full CI build instead of retaining existing accelerator files")
    parser.add_argument("--ndk", type=Path)
    parser.add_argument("--build-dir", type=Path)
    parser.add_argument("--source", type=Path)
    args = parser.parse_args()
    try:
        if args.verify_accelerators:
            verify_accelerators(args.directory)
            print("Retained accelerator and DSP hashes verified")
        else:
            if args.ndk is None or args.build_dir is None or args.source is None:
                parser.error("--ndk, --build-dir and --source are required for manifest generation")
            write_manifest(args.directory, args.ndk, args.build_dir, args.source, args.accelerators_rebuilt)
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        parser.exit(1, f"Native manifest failed: {error}\n")


if __name__ == "__main__":
    main()
