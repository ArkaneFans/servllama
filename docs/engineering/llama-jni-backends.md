# llama.cpp 的 Android JNI 加速后端

## 背景

[Issue #59](https://github.com/ArkaneFans/servllama/issues/59) 和
[Issue #46](https://github.com/ArkaneFans/servllama/issues/46) 涉及骁龙设备上的
Hexagon 不可用。Galaxy S25 上，子进程启动的 `llama-server` 无法发现 NPU，
进程内推理仍可使用。这表明 Android linker namespace 中厂商库的可见性可能
影响 FastRPC 初始化，因此加速后端改为通过 JNI 在应用进程内启动。

## 整体设计

CPU 继续使用 `llama-server` 子进程，Hexagon 使用应用进程内的 JNI worker。
两条路径都提供原有 HTTP 服务，复用 `EngineRuntimeProvider`、
`ResourceCoordinator` 和 `LlamaCppEngineAdapter`；聊天、模型切换和启动配置
使用同一套流程。

```mermaid
flowchart TD
    R[EngineRuntimeProvider / ResourceCoordinator] --> A[LlamaCppEngineAdapter]
    A --> S[LlamaServerService]
    S -->|CPU| P[llama-server 子进程]
    S -->|Hexagon / OpenCL| J[LlamaServerNativeClient → Android JNI host]
    J --> I[libllama-server-impl.so]
    I --> G[GGML 后端 → 系统 OpenCL / FastRPC]
    P --> H[llama-server HTTP]
    I --> H
    H --> C[聊天与 OpenAI 兼容服务]
```

OpenCL 因 Adreno 730 上出现错误推理而隐藏，旧设置在加载时归一化为 CPU；
后端实现、探测和原生库仍保留。Hexagon 继续使用现有卸载层数设置。

## JNI 实现

`AppHost` 在缓存的 FlutterEngine 上注册 `LlamaNativeHost`，Activity 重建时复用。
`LlamaNativeRunController` 串行处理启动、停止、状态查询和探测，另用工作线程
执行推理。C++ 桥接库 `libservllama_llama_jni.so` 负责字符串转换、ABI 检查和
调用 `libllama-server-impl.so` 暴露的 C 接口。

桥接库由 `System.loadLibrary` 加载，再通过 `dlopen` 进入服务实现，使加速后端
使用应用的 linker namespace。应用统一声明可选的 OpenCL / FastRPC / Mali /
Pixel 系统库；探测和运行期间将 `nativeLibraryDir` 前置到 `ADSP_LIBRARY_PATH`，
结束后恢复原值。厂商客户端依赖系统提供，DSP skel 随应用打包。

设备探测通过 GGML registry 枚举设备并返回厂商库加载状态，仅在运行时空闲且
没有待清理资源时执行。启动前重新检查选中的加速器；不可用时沿用 CPU 回退，
实际后端由启动日志中的 `backend` 和 `transport` 标识。

## 生命周期

- 启动线程前先 `prepare` 预留 run ID，保留加载期间收到的停止请求；过期事件
  和停止请求不会影响后续运行。
- Stop 请求推理队列退出，由工作线程停止 HTTP、会话管理和推理线程，释放模型
  与上下文。停止回调清除时等待在途调用，Kotlin 在线程 `join` 后才确认退出。
- 停止超时或状态不明时保留运行时所有权和前台服务，通过状态查询或重试停止
  完成清理；清理完成前禁止启动新的本地 LLM。
- GGML registry、代码库和成功加载的厂商客户端保留到应用进程结束，每次运行
  释放模型及服务资源。JNI 不安装进程信号处理器或修改进程 locale。

JNI 后端与应用共享进程，底层 `abort` 或驱动崩溃可能结束应用；CPU 保留子进程隔离。

## 参数与日志

CPU 和 JNI 共用 `ServerLaunchArgsBuilder`。模型和网络参数由应用管理，其余
启动参数交给所构建版本的上游 parser，无额外原生白名单。CLI 动作在 JNI 中
返回调用方，独立可执行程序保留正常退出行为。配置规则见
[服务器启动配置](llama-server-settings.md)。

JNI 通过 llama.cpp common logger 回调转发 UTF-8 日志，经 Android EventChannel
送入 `AppLogger`。转发层合并分段和续行，日志级别及 `--log-disable` 由上游
解析，页面 Debug 传入 verbosity 5。日志携带 run ID、批量缓冲并在退出事件前
刷新；解绑回调时等待日志线程结束，再释放 Java 引用。

CPU 继续采集 stdout/stderr；JNI 不重定向进程输出，厂商直接写入 logcat 或
stdout/stderr 的内容不属于回调链路。两条路径保留 `Command:` 启动日志，
由统一日志器处理保留、长度限制和凭据遮蔽。

## 构建与维护

`native/llama/source.json` 记录源码及 JNI ABI，补丁和支持头位于
`patches/llama.cpp/`。CI 支持通过 `llama_cpp_tag` 指定 tag、branch 或 commit，
构建对应 Web UI、CPU 和加速库，并记录实际源码版本。本地也可只重建主机库，
保留清单锁定的加速器/DSP 文件。具体命令及产物导入方式见
[原生构建说明](../../patches/llama.cpp/README.md)。

原生清单用于记录构建来源和手动审计；APK 打包直接使用导入的库，不比较库文件
或构建输入的哈希。运行时通过 JNI ABI 和接口检查兼容性。

维护时重点验证提前取消、停止重试、模型切换、日志回调释放和 Activity 重建。
APK 审计检查原生库哈希、JNI 导出、依赖和对齐；设备验证还需检查实际后端、
HTTP 推理结果以及停止后的端口和资源释放。
