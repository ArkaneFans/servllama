# llama.cpp Android JNI server

`0002-servllama-jni-server.patch` and the headers in `jni/` expose the server's
JNI lifecycle, device probe and logging interfaces. Android/Gradle builds the
application bridge separately. See [the integration design](../../docs/engineering/llama-jni-backends.md)
for runtime ownership and backend behavior.

The patch targets v1.1.1 and preserves the upstream model-state SSE cleanup.
The UI build supports `ui/apps/chat` and the earlier `tools/ui` layout.

## CI build and import

Run `.github/workflows/build-llama-server-android.yml` manually with
`llama_cpp_tag`: a tag, branch or commit, defaulting to `v1.1.1`. CI records the
requested ref and actual commit, applies the JNI patch, builds the matching Web
UI from its lockfile, then builds CPU, OpenCL, Hexagon and DSP skels in the
Snapdragon toolchain image. The workflow and native manifest define the runtime
and toolchain versions.

The requested revision must work with the JNI patch and toolchain; failures
report patch or compiler diagnostics. Unpatched upstream libraries do not
expose the interfaces required by the application.

Copy these archive directories over the matching ServLlama checkout:

- `android/app/src/main/jniLibs/arm64-v8a/`
- `assets/bin/llama_server_manifest.json`
- `native/llama/source.json`, `android-arm64-v8a.json` and `accelerators.android-arm64-v8a.json`

`assets/bin/llama_server_manifest.json` contains only the llama.cpp version for
display in the application. Update it when importing a new bundle. The native manifest
records source, ABI, build inputs, toolchain, Web UI fingerprint and library
hashes for build records and manual audits. APK builds package the libraries
without comparing their hashes or local build inputs to these records. The
archive also includes `SHA256SUMS` and the upstream license.

## Local host build

This recipe rebuilds the server, core libraries and CPU variants while retaining
OpenCL / Hexagon / DSP files pinned by
`native/llama/accelerators.android-arm64-v8a.json`. Prepare those files in the
application's JNI directory, then check out the recorded source and build its UI:

```powershell
git clone https://github.com/ggml-org/llama.cpp.git native-cache/llama.cpp
$llamaSource = Get-Content native/llama/source.json -Raw | ConvertFrom-Json
git -C native-cache/llama.cpp checkout $llamaSource.commit
python tool/build_llama_ui.py
```

Run the host build in Linux or WSL with NDK r27d:

```bash
export ANDROID_NDK_ROOT=/path/to/android-ndk-r27d
export BUILD_JOBS=3
bash /path/to/servllama/patches/llama.cpp/build_jni_host_android.sh \
  /path/to/servllama/native-cache/llama.cpp \
  /path/to/servllama/android/app/src/main/jniLibs/arm64-v8a \
  /path/to/native-build
```

The script applies the JNI patch, copies support headers, verifies retained
accelerators and regenerates the native manifests. It uses API 28, static libc++,
runtime CPU variants and 16 KiB ELF alignment.

## Full Snapdragon build

`build_snapdragon_android.sh` is the CI recipe for rebuilding host and accelerator
libraries together. Install `CMakeUserPresets.servllama.json` as the source's
`CMakeUserPresets.json`, build its Web UI, and run the script in the workflow's
Snapdragon image with `DEST_JNI` set to the output directory.

Keep llama.cpp compatible with the image's Hexagon SDK/tools. DSP skels are
Hexagon ELFs and must not be stripped with the Android NDK. Vendor OpenCL and
FastRPC clients come from the device and are not bundled. The historical
`0001-hexagon-skip-unsupported-devices.patch` is a reference for v0.4.1 and is not
applied by the JNI workflow.

## Verification

Run Flutter analysis and relevant tests, Android `:app:testReleaseUnitTest`,
the C++ tests in `test/native/`, and the patch preparation tests:

```powershell
python -m unittest discover -s test/tool -p '*_test.py'
```

After a Flutter Release build, run `python tool/verify_android_bundle.py <apk>`
and verify manifest/version, signing and ZIP alignment. Device checks should
cover CPU/Hexagon inference, cancellation, model switching and stopping.
Application `.so` files, source caches and local dependency overrides remain
ignored; source patches and native manifests belong in the repository.
