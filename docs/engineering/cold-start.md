# 冷启动与空闲预热

## 启动流程

应用启动分为三个阶段，尽量不阻塞首帧渲染：

1. **启动前数据准备**（`main`）：创建业务 Provider 之前先完成一次性迁移和恢复，包括旧凭据迁移、1.x Hive 数据导入、旧内部 MNN 模型登记、旧 `missing` 记录清理、搜索配置初始化，以及中断 Run/工具状态恢复。若检测到待导入的 Hive 数据或初始化失败，通过 `BootstrapGate` 进入迁移/重试界面。
2. **首帧展示与独立恢复**（`ServLlamaApp`）：直接渲染 `MainScaffold`，语言、主题、超时、运行时状态和助手元数据各自异步加载，互相不阻塞。`ChatPage` 在首帧绘制后再拉取会话历史（`preloadMessages: false`）。
3. **后台恢复与空闲预热**：首帧绘制后，下载任务恢复与 MCP 连接立即在后台启动；随后由挂在 `Navigator` 上层的 `AppIdleWarmup` 依次执行轻量的空闲预热任务。

常规启动只检查持久化的完成标记。应用不额外延迟首帧或拉长启动屏；首帧可能短暂使用系统默认主题/语言，恢复持久化主题时不播放切换动画。

## 异步恢复与早期交互

- **避免覆盖早期操作**：各 Provider 的初始读取与按需读取共享同一个 Future，用户在恢复完成前修改设置时会挂接在该读取之后，避免被旧数据覆盖。
- **不自动触发重操作**：运行时恢复（`EngineRuntimeProvider.ensureRestored`）只同步已有服务状态，不会加载权重、自动起服务或重放中断任务；本地服务选中的模型和助手绑定的聊天模型各自独立。
- **聊天输入保留**：初始元数据恢复完成后保留用户刚输入到输入框的内容；切换助手或会话时才清空草稿。
- **按需加载**：模型目录扫描、模型发现列表、语音初始化、历史消息正文和历史日志均在进入对应页面时加载。

## 空闲预热与 SVG 缓存

`ServLlamaApp._warmupTasks` 按顺序执行三类轻量任务：

1. 读取服务器配置、Skill 列表和关于页元数据；
2. 按当前亮/暗配色预编译内置 AI / MCP / 应用图标的 SVG 字节码（每个空闲时间片编一个）；
3. 尝试清理待删除的应用自有文件（失败保留记录，留待下次重试）。

预热让位于手势、动画、聊天生成、消息加载、引擎切换、模型变更以及活跃的语音/音频任务；应用退到后台时暂停，回到前台继续。单步预热失败只记录日志，不影响主流程。

### BundledSvgCache 注意事项

- `BundledSvgCache` 缓存编译后的 `ByteData`，渲染和 GPU 资源释放由 `SvgPicture` 负责。MCP 图标共用一份中性编译结果并在绘制时着色，其他图标按主题色编译。
- **必须先在 UI isolate 读取资源字节，再通过 `SvgBytesLoader` 传入编译**。如果直接把 `AssetBundle` 交给 `SvgAssetLoader`，`flutter_svg` 在 Release 模式下经 `compute` 跨 isolate 编译时会捕获不可发送的缓存 Future 导致崩溃。

## 核心代码位置

| 职责 | 文件 |
|---|---|
| 启动初始化与门控 | [lib/main.dart](../../lib/main.dart)、[bootstrap_gate.dart](../../lib/app/bootstrap/bootstrap_gate.dart) |
| 数据迁移与旧库存整理 | [credential_migration.dart](../../lib/core/database/credential_migration.dart)、[legacy_importer.dart](../../lib/core/database/legacy_importer.dart)、[unified_model_repository.dart](../../lib/core/repositories/unified_model_repository.dart) |
| 全局装配、后台启动与预热计划 | [app.dart](../../lib/app/app.dart)、[app_provider_scope.dart](../../lib/app/providers/app_provider_scope.dart) |
| 空闲调度与任务包装 | [app_idle_warmup.dart](../../lib/app/bootstrap/app_idle_warmup.dart)、[startup_task.dart](../../lib/app/bootstrap/startup_task.dart) |
| 助手与运行时恢复 | [assistant_provider.dart](../../lib/features/assistants/providers/assistant_provider.dart)、[engine_runtime_provider.dart](../../lib/core/providers/engine_runtime_provider.dart) |
| SVG 字节码缓存 | [bundled_svg_asset.dart](../../lib/shared/widgets/bundled_svg_asset.dart) |

## Release SVG 真机验证

主机测试不会触发 `flutter_svg` 的 Release isolate 编译路径，涉及图标缓存改动时需在真机跑一次校验包：

```bash
flutter build apk --release --target-platform android-arm64 --target tool/verify_bundled_svg.dart
```

用相同签名 `adb install -r` 安装运行，在 `logcat` 确认出现 `SVG_VERIFY PASS` 后，再装回正常 `lib/main.dart` 的 Release APK（全程可保留应用数据）。
