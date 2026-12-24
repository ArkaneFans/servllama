# llama.cpp Android JNI 加速后端

## 设计

CPU 使用 `llama-server` 子进程；Hexagon/OpenCL 使用 Android 私有进程 `:llama` 中的 JNI 服务。两条路径复用 `EngineRuntimeProvider`、`ResourceCoordinator` 和同一套启动配置，聊天继续通过 HTTP 调用。

独立 Service 由 Android 以应用 UID 和 ClassLoader 创建，通过 `System.loadLibrary` 加载 JNI，再 `dlopen` 加载 `libllama-server-impl.so`，保留 FastRPC 所需的厂商库可见性。主进程保留 Flutter 业务 isolate、资源协调和前台通知；工作进程不创建 FlutterEngine。OpenCL 当前仍在产品界面隐藏。

```mermaid
flowchart TD
    R[EngineRuntimeProvider / ResourceCoordinator] --> S[LlamaServerService]
    S -->|CPU| P[llama-server 子进程]
    S -->|JNI| C[LlamaServerNativeClient / LlamaNativeHost]
    C -->|Binder Messenger| W[:llama / LlamaRuntimeService]
    W --> N[LlamaNativeRunController / JNI]
    N --> G[llama.cpp / Hexagon FastRPC]
    P --> H[llama-server HTTP]
    G --> H
```

## 通信与通用组件

- `NativeProcessClient` 封装绑定、Messenger 请求/响应、事件和 Binder death；`NativeProcessService` 在初始化消息中设置环境变量，提供任务分发和进程退出。
- `NativeProcessController` 管理一次探测或推理的进程生命周期，关联 `runId`，处理绑定期间取消、停止、退出确认和过期事件。其他原生任务可复用这些组件，提供自己的 Service 请求处理器。
- `LlamaNativeHost` 是 Flutter 的进程代理；`LlamaRuntimeService` 在工作进程内复用现有 JNI 运行控制器与日志缓冲器。接口仍为 `probe`、`start`、`stop`、`snapshot`，正文请求走 HTTP。

## 生命周期

1. 主进程绑定工作进程，传入本次环境变量；工作进程先设置环境，再加载原生库及后端 registry。
2. 探测只枚举设备，完成后退出工作进程。并发探测排队执行，结果可在 Dart 层缓存。启动前重新探测，随后为推理创建新的工作进程。
3. 启动仍通过 `prepare` 预留 `runId`；JNI 在独立线程运行模型和 HTTP 服务。绑定或加载期间的停止请求不会丢失。
4. 停止先通知原生退出并等待清理，再解除绑定并结束工作进程，避免 Android 自动重新拉起服务。原生停止或通信超时也会结束该独立进程；独立的 Binder death 监听确认退出后，主进程才报告资源已释放。
5. 正常退出先发送剩余日志和退出结果，再由主进程要求工作进程结束。原生崩溃通过 Binder death 转为退出事件，不自动重放任务。主进程死亡时，工作进程也结束。

每次推理使用新进程，环境变量和后端静态状态随进程结束清除。`GGML_HEXAGON_POWER_MODE` 等初始化参数因此可以随服务器重启更新，无需重新初始化驻留的 registry。

## 原生库与日志

沿用现有 JNI 补丁和 ABI 2；独立进程通信不改变 llama.cpp 导出接口。Gradle 重建应用 JNI 桥接库，JNI 方法属于工作进程中的 `LlamaNativeRuntime`。DSP 搜索路径仍由现有补丁在探测和运行期间前置应用目录。

原生日志按 `runId` 有界缓冲，经 Messenger 和 Flutter EventChannel 进入 `AppLogger`；退出事件前先发送剩余日志。厂商驱动直接写入 logcat 的消息不经过这条回调链路。

构建与原生补丁见 [patches/llama.cpp/README.md](../../patches/llama.cpp/README.md)，配置见 [llama-server-settings.md](llama-server-settings.md)。独立 Service 的 NPU 可用性、功耗和驱动释放需要在骁龙真机验证。
