# ServLlama 开发指南

## 项目简介

ServLlama 是一款 Android（`arm64-v8a`）AI 应用，集成了本地大模型服务、本地/云端聊天客户端、Agent 工具和离线语音。

Flutter 负责 UI、业务数据管理和运行时编排，具体推理交给底层引擎；云端聊天完全独立，不依赖本地服务器。具体版本号、依赖和构建参数以源码与清单文件为准。

## 核心功能

- **聊天**：支持本地/云端模型、流式正文与思考链、图片输入、会话历史、消息编辑与多版本回复。
- **助手与供应商**：自定义助手指令、参数和模型绑定；支持 OpenAI 兼容、Anthropic、Gemini 协议与模型级能力标记。
- **本地模型与服务**：GGUF / MNN 模型的发现、下载、导入与外部目录引用；提供 OpenAI 兼容 HTTP 服务及前台保活控制。
- **工具与扩展**：内置工具（联网搜索、时间、向用户提问、读取技能）、静态 Skill 包和远程 HTTP/SSE MCP，支持用户审批与工具状态持久化。
- **离线语音**：本地 ASR / TTS、录音与音频导入、任务队列和结果管理。
- **诊断日志**：统一采集应用与引擎运行日志，支持筛选与导出。

## 技术栈

| 模块 | 实现 |
|---|---|
| 应用框架 | Dart / Flutter / Material 3（Android `arm64-v8a`） |
| 状态与网络 | `Provider`、`Dio` |
| 数据存储 | `Drift` / SQLite；`Hive` 仅用于 1.x 旧数据只读导入 |
| 配置与凭据 | `SharedPreferences` + 业务 SQLite；`flutter_secure_storage` 仅在启动迁移时读取并清理旧版凭据 |
| 本地 LLM | `llama.cpp`（CPU 走独立子进程，Hexagon/OpenCL 走独立应用进程中的 JNI worker）；MNN 通过 `mnn_engine` 插件调用 |
| 离线语音 | `sherpa-onnx`、`CrispASR` 及录音/播放插件 |
| 平台集成 | Kotlin 桥接、原生动态库与 Android 前台服务 |

## 目录结构

项目按功能分模块组织：

```text
lib/
  main.dart     入口与数据初始化
  app/          启动门控、导航框架与全局 Provider 装配
  features/     业务模块（chat、assistants、agent、search、server、downloads、speech、logs、settings 等）
  core/         数据库、模型仓库、运行时编排、日志与脱敏工具
  shared/       与业务解耦的通用 UI 组件与主题
  l10n/         中英文 ARB 文案与生成代码
android/        Android 宿主、Kotlin 桥接与原生打包配置
assets/         内置模型目录、图标与开源许可
docs/           工程文档与 README 配图
  engineering/  各核心模块的设计说明
native/         原生构建定义与产物清单
patches/        llama.cpp 补丁与构建脚本
test/           单元测试、Widget 测试与原生测试
tool/           构建、打包、校验与辅助脚本
```

分层约定：Page 管界面与交互，Provider/Controller 管流程协调，Service/Repository 管 I/O 与持久化，Model 定义数据结构。`lib/shared/` 保持纯通用，不耦合具体业务。

## 开发约定

### 引擎与运行时
- **调用边界**：GGUF 统一经 `llama-server` HTTP 接口交互（CPU 保持子进程隔离，加速后端走独立应用进程中的 JNI），对上游的修改放在 `patches/llama.cpp/`；MNN 只通过 `mnn_engine` 公开 API 调用。
- **核心单例**：本地运行时、模型库、聊天执行、资源协调和语音队列分别由 `EngineRuntimeProvider`、`UnifiedModelRepository`、`ChatRunner`、`ResourceCoordinator`、`SpeechJobService` 统一管理，不要另起平行的目录或调度器。运行与恢复归应用级管理，不绑在单个页面上。
- **资源共存与清理**：同一时间只运行一个本地 LLM，但可以与离线语音同时存在；ASR 和 TTS 共用语音队列，且语音不能为了抢资源而停掉 LLM。取消 HTTP 请求不等于底层已释放，必须等引擎确认停止/卸载后再归还资源；清理失败时阻止同域新任务启动并支持重试。
- **模型选择隔离**：助手绑定的聊天模型与服务器页面选中的本地模型分开保存；切回历史会话不能改动选择或自动拉起引擎。目标缺失或已禁用时直接提示，不做静默回退。

### 数据、权限与隐私
- **单一数据库**：业务数据统一存在一个 SQLite 库里，升级已有发布版本时保持数据兼容（未发布的迭代可直接改 schema）。消息、修订版本和 Run 状态一起提交，不破坏已有历史记录。
- **删除顺序**：删除私有模型时先删权重和缓存（文件不存在直接跳过），再删 SQL 记录并清空当前引用；外部模型只删登记，不动用户源文件。
- **执行与权限**：一次 Run 开始前冻结配置快照，执行有副作用的工具前重新校验当前权限；被中断的请求或结果不明的工具不要自动重放。
- **产品边界**：Skill 是只读文本资源，MCP 只支持远程 HTTP/SSE，不引入本地 Shell 或 stdio 子进程；离线语音仅限应用内使用，不对外暴露 HTTP 接口，保留 CrispASR 原生水印。
- **日志与凭据**：统一使用 `AppLogger` / `FileLogSink`。日志只记录事件元数据，不落盘正文、思考内容、工具参数、文件路径或 API Key。凭据随所属配置保存在应用私有存储中，不写入 Run 快照和导出日志。

### 生成代码与验证
- 不要手改生成文件（`.g.dart`、l10n 绑定）；数据库生成受 `build.yaml` 约束，保留旧 Hive adapter 不动。
- 修改代码后运行 `flutter analyze` 和相关 `flutter test`，业务逻辑补单元测试，交互改动补 Widget 测试。
- 打包 APK 后用 `tool/verify_android_bundle.py` 检查包名、版本、签名与原生库。主机测试和构建通过不代表真机、硬件后端或云端接口没问题，未实测的部分如实说明。
- `pubspec_overrides.yaml`、应用 `.so`、模型权重和构建缓存不入库。

## 延伸阅读

以下路径均相对仓库根目录。改动对应机制前先看相关文档，行为或边界变化时同步更新：

- [docs/engineering/cold-start.md](docs/engineering/cold-start.md)：冷启动流程、异步恢复、空闲预热与 SVG 编译校验
- [docs/engineering/model-library-sql-design.md](docs/engineering/model-library-sql-design.md)：基于 SQLite 的本地模型库设计与数据迁移
- [docs/engineering/external-models.md](docs/engineering/external-models.md)：外部本地模型引用、权限与加载方式
- [docs/engineering/llama-jni-backends.md](docs/engineering/llama-jni-backends.md)：llama.cpp Android JNI 加速后端与生命周期
- [docs/engineering/llama-server-settings.md](docs/engineering/llama-server-settings.md)：llama.cpp 启动参数、KV Cache、Embedding 与自定义参数
- [docs/engineering/chat-reasoning.md](docs/engineering/chat-reasoning.md)：聊天思考深度配置与三协议参数映射
- [docs/engineering/web-search.md](docs/engineering/web-search.md)：联网搜索配置、搜索源与执行链路
- [docs/engineering/speech.md](docs/engineering/speech.md)：离线语音模型目录、CrispASR 预设与任务联动
- [patches/llama.cpp/README.md](patches/llama.cpp/README.md)：llama.cpp 补丁与 Android 原生库构建说明
- `lib/core/database/app_database.dart`：SQLite 表结构定义
- `native/speech/` 与 `tool/build_speech_native.ps1`：离线语音原生库构建与校验
