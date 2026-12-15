# llama.cpp Android JNI 加速后端

## 背景

在骁龙设备（如 Galaxy S25，见 [Issue #59](https://github.com/ArkaneFans/servllama/issues/59)、[Issue #46](https://github.com/ArkaneFans/servllama/issues/46)）上，通过独立子进程启动 `llama-server` 往往无法发现 Hexagon NPU，但在应用进程内调用却能正常工作。原因是 Android linker namespace 对厂商库可见性的限制会影响 FastRPC 初始化。

因此 ServLlama 对 llama.cpp 采用双路径方案：CPU 继续用子进程保持隔离，加速后端改由应用进程内的 JNI worker 启动。

## 整体架构

两条路径都对外提供相同的 `llama-server` HTTP 服务，共用 `EngineRuntimeProvider`、`ResourceCoordinator`、`LlamaCppEngineAdapter` 和 `ServerLaunchArgsBuilder`，上层聊天、模型切换和配置逻辑完全一致：

```mermaid
flowchart TD
    R[EngineRuntimeProvider / ResourceCoordinator] --> A[LlamaCppEngineAdapter]
    A --> S[LlamaServerService]
    S -->|CPU| P[llama-server 子进程]
    S -->|Hexagon / OpenCL| J[LlamaServerNativeClient → Android JNI Host]
    J --> I[libllama-server-impl.so]
    I --> G[GGML 后端 → 系统 OpenCL / FastRPC]
    P --> H[llama-server HTTP]
    I --> H
    H --> C[聊天与 OpenAI 兼容服务]
```

> OpenCL 因在 Adreno 730 上出现推理结果异常，目前在配置界面隐藏（旧配置加载时自动回退为 CPU），但底层实现、探测和原生库仍保留。Hexagon 复用现有的 GPU/加速器卸载层数配置。

## JNI 桥接与设备探测

- **宿主与线程**：`AppHost` 在进程级缓存的 `FlutterEngine` 上注册 `LlamaNativeHost`，Activity 重建时直接复用。`LlamaNativeRunController` 串行管理启动、停止、状态查询和探测，推理本身运行在独立工作线程。
- **动态库加载**：`System.loadLibrary("servllama_llama_jni")` 加载桥接库，再由它通过 `dlopen` 打开 `libllama-server-impl.so`，确保加速后端处在应用的 linker namespace 内。探测和运行期间会把 `nativeLibraryDir` 前置到 `ADSP_LIBRARY_PATH`，结束后恢复原值。OpenCL / FastRPC 等厂商客户端由系统提供，Hexagon DSP skel 随 APK 打包。
- **设备探测与回退**：探测经 GGML registry 枚举设备并返回厂商库状态，仅在运行时空闲且无待清理资源时执行。启动加速后端前会重新探测一次，不可用则回退到 CPU；实际生效的后端和传输方式记录在启动日志的 `backend` / `transport` 字段中。

## 生命周期与稳定性

- **防竞态**：启动工作线程前先 `prepare` 预留 `runId`，加载期间收到的停止请求会被记下，过期的退出事件或停止请求不会误伤后续运行。
- **确认释放**：`stop` 通知推理队列退出后，由工作线程关闭 HTTP 服务并释放模型和上下文，Kotlin 侧等线程 `join` 结束才确认已停止。如果停止超时或状态不明，运行时会继续占着资源锁和前台服务，直到状态查询或重试停止确认清理完成，期间禁止启动新模型。
- **进程内风险**：GGML registry 和已加载的厂商库会驻留到进程结束，单次运行只释放模型与服务资源；JNI 不接管进程信号也不改进程 locale。因为和应用共用进程，底层 `abort` 或驱动崩溃会直接带崩应用（这也是 CPU 仍保留子进程隔离的原因）。

## 参数与日志

- 启动参数构造、受保护选项和命令预览见 [llama-server-settings.md](llama-server-settings.md)。JNI 直接调用上游参数解析器，遇到 CLI 类动作时返回给调用方而不退出整个应用进程。
- JNI 通过 llama.cpp common logger 回调接收 UTF-8 日志，按 `runId` 批量缓冲并经 Android `EventChannel` 送入 `AppLogger`（退出事件前会先刷完日志，解绑回调时等待日志线程结束再释放 Java 引用）。厂商驱动直接打到 `logcat` 或 `stdout/stderr` 的内容不走这条回调链路。

## 构建与维护

补丁、CI 打包和本地重建步骤见 [patches/llama.cpp/README.md](../../patches/llama.cpp/README.md)。源码版本与 JNI ABI 记录在 `native/llama/source.json`，运行时通过 ABI 版本校验兼容性。
