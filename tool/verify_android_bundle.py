"""Audit a built ServLlama APK, without installing it or loading native code.

Checks ABI, ELF LOAD alignment, pinned speech/llama.cpp hashes, JNI server/bridge
exports, native dependency closure and unchanged Hexagon DSP kernels. Signing,
Android manifest and device execution need separate checks.
"""

import argparse
import hashlib
import json
from pathlib import Path
import struct
import sys
import zipfile


ROOT = Path(__file__).resolve().parents[1]
REQUIRED_DSP_NAMES = {f"libggml-htp-v{version}.so" for version in (73, 75, 79, 81)}
REQUIRED = REQUIRED_DSP_NAMES | {
    "libflutter.so",
    "libllama-server.so",
    "libllama-server-impl.so",
    "libservllama_llama_jni.so",
    "libMNN.so",
    "libmnn_engine_jni.so",
    "libsherpa-onnx-c-api.so",
    "libonnxruntime.so",
    "libservllama_crispasr.so",
    "libsqlite3.so",
}
JNI_SERVER_EXPORTS = {f"servllama_server_{method}" for method in
                    ("abi", "current_run", "prepare", "abandon", "stop", "run", "probe")}
JNI_EXPORTS = {f"Java_com_arkanefans_servllama_LlamaNativeRuntime_native{method}" for method in
               ("Initialize", "CurrentRun", "Prepare", "Abandon", "Stop", "Run", "Probe")}
# Android public libraries plus the two optional clients declared by the app.
SYSTEM_LIBRARIES = {
    "libc.so", "libm.so", "libdl.so", "liblog.so", "libandroid.so", "libz.so",
    "libjnigraphics.so", "libEGL.so", "libGLESv2.so", "libGLESv3.so",
    "libvulkan.so", "libOpenSLES.so", "libaaudio.so", "libmediandk.so",
    "libOpenCL.so", "libcdsprpc.so", "libnativewindow.so",
}


def sha256_file(path):
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def elf_loads(data):
    if data[:4] != b"\x7fELF" or data[5:6] != b"\x01":
        raise ValueError("Expected a little-endian ELF")
    machine = struct.unpack_from("<H", data, 18)[0]
    if data[4] == 2:
        table = struct.unpack_from("<Q", data, 32)[0]
        stride, count = struct.unpack_from("<HH", data, 54)
        header_format = "<IIQQQQQQ"
        offset_index, address_index, align_index = 2, 3, 7
    elif data[4] == 1:
        table = struct.unpack_from("<I", data, 28)[0]
        stride, count = struct.unpack_from("<HH", data, 42)
        header_format = "<IIIIIIII"
        offset_index, address_index, align_index = 1, 2, 7
    else:
        raise ValueError("Unsupported ELF class")
    if stride < struct.calcsize(header_format) or count == 0:
        raise ValueError("Invalid program header table")
    loads = []
    for index in range(count):
        header = struct.unpack_from(header_format, data, table + index * stride)
        if header[0] == 1:
            loads.append({
                "offset": header[offset_index],
                "address": header[address_index],
                "alignment": header[align_index],
            })
    if not loads:
        raise ValueError("ELF has no LOAD segments")
    return machine, loads


def elf_dynamic(data):
    """Read dynamic names without loading code or requiring a host readelf."""
    if data[4] == 2:
        table = struct.unpack_from("<Q", data, 40)[0]
        stride, count = struct.unpack_from("<HH", data, 58)
        section_format, dynamic_format, symbol_format = "<IIQQQQIIQQ", "<qQ", "<IBBHQQ"
        binding_index, defined_index = 1, 3
    else:
        table = struct.unpack_from("<I", data, 32)[0]
        stride, count = struct.unpack_from("<HH", data, 46)
        section_format, dynamic_format, symbol_format = "<IIIIIIIIII", "<iI", "<IIIBBH"
        binding_index, defined_index = 3, 5
    if stride < struct.calcsize(section_format) or count == 0:
        raise ValueError("Missing ELF section headers")
    sections = [struct.unpack_from(section_format, data, table + index * stride)
                for index in range(count)]
    needed, exports = [], set()
    for section in sections:
        if section[1] not in (6, 11):
            continue
        strings = sections[section[6]]
        string_data = data[strings[4]:strings[4] + strings[5]]

        def name_at(offset):
            end = string_data.find(b"\0", offset)
            if offset >= len(string_data) or end < 0:
                raise ValueError("Invalid ELF dynamic string")
            return string_data[offset:end].decode("utf-8")

        entry_format = dynamic_format if section[1] == 6 else symbol_format
        size = section[9] or struct.calcsize(entry_format)
        if size < struct.calcsize(entry_format):
            raise ValueError("Invalid ELF dynamic entry size")
        for offset in range(section[4], section[4] + section[5], size):
            entry = struct.unpack_from(entry_format, data, offset)
            if section[1] == 6 and entry[0] == 1:
                needed.append(name_at(entry[1]))
            elif section[1] == 11 and entry[defined_index] != 0 and entry[binding_index] >> 4 in (1, 2):
                exports.add(name_at(entry[0]))
    return needed, exports


def audit(apk, manifest_path, jni_directory, llama_manifest_path):
    manifest = json.loads(manifest_path.read_text(encoding="utf-8-sig"))
    pinned = manifest["library"]
    llama = json.loads(llama_manifest_path.read_text(encoding="utf-8-sig"))
    llama_pins = {library["name"]: library for library in llama["libraries"]}
    errors, libraries = [], []
    source_pin = json.loads((ROOT / "native/llama/source.json").read_text(encoding="utf-8-sig"))
    if llama["source"] != source_pin:
        errors.append("llama.cpp source/ABI differs from its pin")
    for entry in llama["inputs"]:
        source = ROOT / entry["path"]
        if not source.is_file() or sha256_file(source) != entry["sha256"]:
            errors.append(f"llama.cpp build input changed: {entry['path']}")
    with zipfile.ZipFile(apk) as archive:
        entries = [entry for entry in archive.infolist()
                   if entry.filename.startswith("lib/") and not entry.is_dir()]
        names = [entry.filename for entry in entries]
        abis = sorted({name.split("/")[1] for name in names})
        if abis != ["arm64-v8a"]:
            errors.append(f"Unexpected APK ABIs: {abis}")
        if len(names) != len(set(names)):
            errors.append("Duplicate native ZIP entries")
        bundled_names = {name.split("/")[-1] for name in names}
        missing = (REQUIRED | set(llama_pins)) - bundled_names
        if missing:
            errors.append(f"Missing libraries: {sorted(missing)}")
        for entry in entries:
            name = entry.filename.split("/")[-1]
            data = archive.read(entry)
            digest = hashlib.sha256(data).hexdigest()
            record = {"path": entry.filename, "bytes": len(data), "sha256": digest,
                      "zip_compression": entry.compress_type}
            try:
                machine, loads = elf_loads(data)
                record.update(machine=machine, load_segments=loads)
                if name.startswith("libggml-htp-") and name.endswith(".so"):
                    original = jni_directory / name
                    if machine != 164:
                        errors.append(f"{name}: expected Hexagon ELF")
                    if not original.is_file() or sha256_file(original) != digest:
                        errors.append(f"{name}: missing source or DSP bytes changed")
                    record["dsp_source_matches"] = original.is_file() and (
                        sha256_file(original) == digest)
                else:
                    if machine != 183:
                        errors.append(f"{name}: expected AArch64 ELF")
                    if any(load["alignment"] < 16384 or
                           (load["address"] - load["offset"]) % 16384
                           for load in loads):
                        errors.append(f"{name}: LOAD segments are not 16 KiB aligned")
                    needed, exports = elf_dynamic(data)
                    record["needed"] = needed
                    unresolved = set(needed) - bundled_names - SYSTEM_LIBRARIES
                    if unresolved:
                        errors.append(f"{name}: unbundled dependencies {sorted(unresolved)}")
                    required_exports = (JNI_SERVER_EXPORTS if name == "libllama-server-impl.so" else
                                        JNI_EXPORTS if name == "libservllama_llama_jni.so" else set())
                    if required_exports:
                        record["checked_exports"] = sorted(required_exports & exports)
                        if required_exports - exports:
                            errors.append(f"{name}: missing exports {sorted(required_exports - exports)}")
                if name == pinned["name"] and (
                        digest != pinned["sha256"] or len(data) != pinned["bytes"]):
                    errors.append(f"{name}: differs from pinned build manifest")
                expected_llama = llama_pins.get(name)
                if expected_llama and (digest != expected_llama["sha256"] or
                                       len(data) != expected_llama["bytes"]):
                    errors.append(f"{name}: differs from pinned llama.cpp build manifest")
            except (IndexError, ValueError, struct.error) as error:
                errors.append(f"{name}: {error}")
            libraries.append(record)
    return {"apk": str(apk), "bytes": apk.stat().st_size,
            "sha256": sha256_file(apk), "abis": abis,
            "llama_source": llama["source"], "llama_web_ui": llama["build"]["webUi"],
            "libraries": libraries, "errors": errors, "passed": not errors}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("apk", type=Path)
    parser.add_argument("--manifest", type=Path,
                        default=ROOT / "native/speech/android-arm64-v8a.json")
    parser.add_argument("--jni-dir", type=Path,
                        default=ROOT / "android/app/src/main/jniLibs/arm64-v8a")
    parser.add_argument("--llama-manifest", type=Path,
                        default=ROOT / "native/llama/android-arm64-v8a.json")
    parser.add_argument("--output", type=Path, help="Save the full audit JSON and print a compact result")
    args = parser.parse_args()
    try:
        report = audit(args.apk, args.manifest, args.jni_dir, args.llama_manifest)
        if args.output:
            args.output.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    except (OSError, ValueError, KeyError, zipfile.BadZipFile) as error:
        parser.exit(2, f"Cannot audit APK: {error}\n")
    if args.output:
        summary = {key: report[key] for key in ("apk", "bytes", "sha256", "abis", "errors", "passed")}
        summary.update(library_count=len(report["libraries"]), output=str(args.output))
        print(json.dumps(summary, indent=2))
    else:
        print(json.dumps(report, indent=2))
    return 0 if report["passed"] else 1


if __name__ == "__main__":
    sys.exit(main())
