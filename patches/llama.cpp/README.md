# llama.cpp Android 原生构建

本目录维护 JNI 补丁、桥接头文件和原生构建脚本。`0002-servllama-jni-server.patch` 为 `llama-server` 暴露生命周期、设备探测和日志回调接口；Android JNI 桥接库由 Gradle 编译，在私有 Service 进程内运行，设计见 [llama-jni-backends.md](../../docs/engineering/llama-jni-backends.md)。

当前 JNI 补丁和 CI 默认源码版本为 `v1.2.0`。构建使用所选源码，直接检查补丁是否可应用，不依赖原生构建记录或文件哈希。`assets/bin/llama_server_manifest.json` 只保存应用显示用的版本号。

补丁沿用上游在模型加载前安装关闭回调、推理队列保留停止状态的实现，仅接入 JNI 的运行控制和日志。CPU 的信号线程仍由上游管理；JNI 不安装进程信号处理器。

## CI 构建与导入

触发 `.github/workflows/build-llama-server-android.yml`，填写 `llama_cpp_tag`（支持 tag、branch 或 commit）。CI 构建该源码的 Web UI，在 Snapdragon 工具链镜像中应用 JNI 补丁，并编译 CPU、OpenCL、Hexagon 和 DSP skel。

归档包含原生库、版本号、上游许可证，以及 `build-manifest.json`。该清单仅作 CI 构建记录，包含版本、源码 commit、工具链、构建时间和库文件列表及大小，不参与校验，也不复制到代码库。覆盖到仓库中的以下路径即可：

- `android/app/src/main/jniLibs/arm64-v8a/`
- `assets/bin/llama_server_manifest.json`

## 本地构建

准备源码并构建其 Web UI：

```powershell
git clone https://github.com/ggml-org/llama.cpp.git native-cache/llama.cpp
git -C native-cache/llama.cpp checkout v1.2.0
python tool/build_llama_ui.py
```

只重建主机库时，先准备与源码兼容的 OpenCL、Hexagon 和 DSP 库到 `jniLibs`，再在 Linux 或 WSL 中执行：

```bash
export ANDROID_NDK_ROOT=/path/to/android-ndk-r27d
export BUILD_JOBS=3
bash /path/to/servllama/patches/llama.cpp/build_jni_host_android.sh /path/to/servllama/native-cache/llama.cpp /path/to/servllama/android/app/src/main/jniLibs/arm64-v8a /path/to/native-build
```

全量构建使用 `build_snapdragon_android.sh`：拷贝 `CMakeUserPresets.servllama.json` 为源码目录下的 `CMakeUserPresets.json`，在 Snapdragon 工具链镜像中设置 `DEST_JNI` 后运行脚本。两种构建都会更新版本号；可通过 `LLAMA_CPP_TAG` 指定显示值，否则使用源码的精确 tag 或短 commit。

DSP skel 是 Hexagon ELF，不能用 Android NDK 的 strip 工具裁剪。厂商 OpenCL 和 FastRPC 客户端由手机系统提供。

## 验证

- Flutter：`flutter analyze` 与相关 `flutter test`。
- Android：在 `android/` 中运行 `./gradlew :app:testReleaseUnitTest`。
- 构建脚本：`python -m unittest discover -s test/tool -p '*_test.py'`。
- JNI 原生测试：先在主机上编译应用补丁后的 llama.cpp 共享库，然后配置 `test/native/`，传入 `LLAMA_SOURCE_DIR` 和 `LLAMA_BUILD_DIR`，编译后执行 `ctest --output-on-failure`。覆盖参数、日志、运行控制、队列停止与模型加载失败后的清理。
- APK：`python tool/verify_android_bundle.py <apk>`，检查架构、ELF 对齐、依赖和 JNI 导出接口。
- 真机：验证 CPU / Hexagon 推理、取消、模型切换和进程退出。

`.so` 产物和 `native-cache/` 不提交。`0001-hexagon-skip-unsupported-devices.patch` 仅作早期版本的历史参考，当前流程不应用。
