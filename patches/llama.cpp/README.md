# llama.cpp Android 原生构建说明

本目录维护 ServLlama 对上游 `llama.cpp` 的补丁、JNI 桥接头文件和 Android 构建脚本：

- `0002-servllama-jni-server.patch` 与 `jni/` 头文件为 `llama-server` 暴露 JNI 生命周期、设备探测和日志回调接口（目标版本 `v1.1.1`）。
- Android 侧桥接库 `libservllama_llama_jni.so` 由 Gradle 独立编译，在私有 Service 进程内运行；运行时机制见 [docs/engineering/llama-jni-backends.md](../../docs/engineering/llama-jni-backends.md)。
- `0001-hexagon-skip-unsupported-devices.patch` 是早期 `v0.4.1` 的历史参考，当前 JNI 流程不再应用。

## CI 全量构建与导入（推荐）

手动触发 `.github/workflows/build-llama-server-android.yml`，通过 `llama_cpp_tag` 指定 tag、branch 或 commit（默认 `v1.1.1`）。CI 会在 Snapdragon 工具链镜像中应用补丁、构建对应版本的 Web UI（兼容 `ui/apps/chat` 与旧版 `tools/ui`），并编译 CPU、OpenCL、Hexagon 与 DSP skel。

构建完成后，将归档中的以下内容覆盖到 ServLlama 仓库对应路径：

- `android/app/src/main/jniLibs/arm64-v8a/`
- `assets/bin/llama_server_manifest.json`（仅记录应用内展示用的 llama.cpp 版本号）
- `native/llama/source.json`、`android-arm64-v8a.json`、`accelerators.android-arm64-v8a.json`

> 原生清单用于记录源码 commit、工具链、ABI 和产物哈希，便于审计；APK 打包直接使用 `jniLibs` 中的 `.so`，运行时通过 JNI ABI 版本校验兼容性。

## 本地仅重建主机库

如果只想重编 `llama-server`、核心库和 CPU 变体，可保留 `native/llama/accelerators.android-arm64-v8a.json` 中已有的 OpenCL / Hexagon / DSP 文件。

1. 先准备好上述加速器文件到 `android/app/src/main/jniLibs/arm64-v8a/`，再拉取对应源码并构建 Web UI：

```powershell
git clone https://github.com/ggml-org/llama.cpp.git native-cache/llama.cpp
$llamaSource = Get-Content native/llama/source.json -Raw | ConvertFrom-Json
git -C native-cache/llama.cpp checkout $llamaSource.commit
python tool/build_llama_ui.py
```

2. 在 Linux 或 WSL 下使用 NDK r27d 执行主机库构建（API 28、静态 `libc++`、多 CPU 变体、16 KiB ELF 对齐）：

```bash
export ANDROID_NDK_ROOT=/path/to/android-ndk-r27d
export BUILD_JOBS=3
bash /path/to/servllama/patches/llama.cpp/build_jni_host_android.sh \
  /path/to/servllama/native-cache/llama.cpp \
  /path/to/servllama/android/app/src/main/jniLibs/arm64-v8a \
  /path/to/native-build
```

脚本会自动打上 JNI 补丁、拷贝头文件、核验保留的加速器库并重新生成 `native/llama/` 清单。

## 全量 Snapdragon 镜像构建

需要同时重建主机库和 OpenCL / Hexagon 加速库时，使用 `build_snapdragon_android.sh`（与 CI 同一套脚本）：将 `CMakeUserPresets.servllama.json` 拷贝为源码目录的 `CMakeUserPresets.json`，先构建好 Web UI，再在 Snapdragon 工具链镜像中设置 `DEST_JNI` 运行脚本。

注意事项：
- DSP skel 是 Hexagon ELF，**不能用 Android NDK 的 strip 工具裁剪**。
- 厂商 OpenCL 与 FastRPC 客户端由手机系统提供，不要打进 APK。

## 验证

改动补丁、构建脚本或导入新产物后，按需跑以下检查：

- Flutter：`flutter analyze` 与相关 `flutter test`
- Android 原生单测：`./gradlew :app:testReleaseUnitTest`（位于 `android/`）
- C++ 与打包脚本单测：`test/native/` 下的测试以及：
  ```powershell
  python -m unittest discover -s test/tool -p '*_test.py'
  ```
- APK 产物检查：Release 打包后运行 `python tool/verify_android_bundle.py <apk>`。真机重点测 CPU / Hexagon 推理、中途取消、切换模型和停止释放。
- 仓库提交时只保留补丁、脚本和清单文件，`.so` 产物与 `native-cache/` 不入库。
