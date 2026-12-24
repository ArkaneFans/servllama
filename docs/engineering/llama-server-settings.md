# llama.cpp 服务器启动配置

`ServerLaunchSettings` 保存启动配置快照，经 `ServerLaunchSettingsLoader` 读写 `KvStorage`，由 `ServerLaunchArgsBuilder` 生成最终启动参数。所有修改在下次启动时生效，不会打断正在运行的服务。以下配置仅用于 llama.cpp，MNN 使用独立配置。

## Embedding 与 Pooling

- **启用 Embedding**（默认关闭）：添加 `--embeddings`，使服务支持 `/v1/embeddings` 等向量接口。实际能力仍取决于模型本身。
- **Pooling 方式**：默认省略 `--pooling` 以沿用模型元数据；开启 Embedding 时可显式选择 `last`、`mean` 或 `cls`（关闭开关后仍保留原选项）。`none` 与 `/v1/embeddings` 不兼容，`rank` 仅用于重排，因此界面不提供这两项。

## KV Cache 量化

- K 和 V 各自独立选择，对应 `--cache-type-k` 与 `--cache-type-v`，默认值均为 `f16`。
- 可选类型：`f32`、`f16`、`bf16`、`q8_0`、`q4_0`、`q4_1`、`iq4_nl`、`q5_0`、`q5_1`。具体支持情况由模型和后端决定。
- 量化 V 需要开启 Flash Attention（自动或启用），界面给出提示但不强行改写用户选项，最终兼容性交由 llama.cpp 校验。

## 自定义环境变量

- 配置入口位于自定义启动参数上方，每行 `NAME=VALUE`，空行和以 `#` 开头的注释行忽略；重复变量以后者覆盖。值按原文传递，支持空值，不做 Shell 展开或去引号。草稿通过 `KvStorage` 保存，清空或重置后取消覆盖。
- CPU 通过 `Process.start` 的环境映射传入；JNI 在新的独立 Service 进程内先设置环境，再探测和启动后端。修改在下次启动生效，例如 `GGML_HEXAGON_POWER_MODE=balanced`。
- 命令预览包含自定义环境变量；启动日志只记录变量数量，实际功耗模式由 Hexagon 原生日志报告。

## 自定义启动参数

- 配置页提供多行 `customArgs` 输入框（原样保存草稿，清空或重置时清除），并附带上游 [llama-server 参数文档](https://github.com/ggml-org/llama.cpp/tree/master/tools/server) 链接。
- `ServerCustomArgsParser` 支持空格/换行分隔、单双引号、反斜杠转义与折行续接，直接拆分为 `argv` 数组，不做 Shell 展开。
- **优先级与覆盖**：自定义参数拼在所有自动生成参数（含后端卸载参数）之后；重复标量选项以后者覆盖页面值，但不会回写界面控件。
- **受保护参数**：主机、端口、API Key、TLS、模型路径/下载源、别名、`mmproj` 以及 router 模型目录/预设归应用统一管理（包括短参数、下划线和等号写法）。遇到受保护参数、未闭合引号、悬空转义或 NUL 字符时，页面直接报校验错误；每次启动（含从聊天页拉起）都会经由同一构建器校验。

## 命令预览与日志脱敏

- **查看启动命令**：根据当前配置、已选 GGUF 和缓存的设备探测结果生成完整命令供复制，不会触发启动或重新探测（实际启动前会重新探测后端可用性）。
- CPU 和 JNI 两条路径共用参数构建器，并在启动时输出一条 `Command:` 信息日志，由 `AppLogger` 统一做凭据脱敏和长度截断；CPU 子进程的 `stdout/stderr` 还会经进程级脱敏器过滤回显的凭据、路径以及内联模板/语法内容。
- 日志级别为 Debug 时向 JNI 传入 verbosity `5`；原生日志回调与清理细节见 [llama-jni-backends.md](llama-jni-backends.md)。
