# SQLite 本地模型库设计

## 核心原则

- **SQLite 为唯一索引**：模型库展示、数量统计、筛选以及助手/服务器模型选择器统一读取 `model_assets` 表，只在导入、下载、外部登记、改名和删除时写入。
- **列表查询不扫盘**：刷新列表是纯 SQL 查询，不遍历磁盘目录、不校验模型或 `mmproj` 文件是否存在，也不在读取时自动修补或清理数据。文件丢失或损坏时，等到实际加载或修改时再报错。
- **删除顺序固定**：私有模型（语言模型与语音模型一致）先删磁盘文件与缓存（文件缺失直接跳过），成功后再删 SQL 记录并清空当前选择；外部模型只删 SQL 登记和私有缓存，不碰用户源文件。

## 数据字段与身份约定

表 `model_assets` 通过 `UNIQUE(engine, path)` 去重，扩展信息存在 `manifest` JSON 中：

| 字段 | 说明 |
|---|---|
| `id` | SQLite 资产 UUID，同时作为 `LibraryModel.id`，用于列表定位、更新、删除和助手引用，改名不变 |
| `runtime_id` / `name` | 传给底层引擎的运行 ID 与界面显示名；由名称协调器保证唯一性并同步更新 |
| `kind` / `state` | 资产类型（`llm` / `asr` / `tts`）与状态；语言模型登记为 `ready`，语音模型保留安装状态 |
| `engine` / `storage_owner` | 引擎类型与文件归属：私有 GGUF 为 `app`，私有 MNN 为 `mnn_engine`，外部引用为 `external` |
| `path` | GGUF 文件路径（分片模型登记第一片路径，大小为所有分片之和）或 MNN 模型目录路径 |
| `manifest` | GGUF 保存大小、时间、投影器和下载来源等详情；MNN 保存 `sizeBytes`、`importedAt`、`images`、`tools`、`warnings` |

对外暴露两个纯 SQL 查询：`listLlmAssets()` 只返回 `kind='llm' AND state='ready'`，供模型库和聊天/助手选择器使用；`listAssets()` 返回全部类型和状态，供语音等模块使用。

## 操作闭环

| 操作 | 文件与缓存处理 | SQL 与状态刷新 |
|---|---|---|
| GGUF 导入 / 下载 | 复制或移动到应用私有目录 | `GgufModelStore` 写库后刷新列表并通知助手 |
| MNN 导入 / 下载 | 经 `mnn_engine` 导入并返回最终 `MnnModelInfo` | `UnifiedModelRepository` 登记成功后才宣布完成并刷新 |
| 外部模型登记 | 仅在登记时读取大小和能力元数据，不复制文件 | 写入 `storage_owner='external'`，同 `(engine, path)` 复用原行 |
| 内部 / 外部改名 | 内部改目录名（GGUF 同步投影器路径）；外部不动源文件，外部 MNN 清旧缓存 | 更新 `name`、`runtime_id`（及内部路径），同步运行选择 |
| 内部删除 | 校验无活跃占用后，先删模型目录/附属文件及 MNN 缓存 | 事务内删行并清空当前选择，保留历史对话与已完成结果 |
| 外部移除 | 保留源文件；外部 MNN 清理私有缓存 | 事务内删行并清空当前选择 |
| GGUF 投影器修改 | 通过显式的导入、切换或移除入口操作 | 更新 GGUF `manifest`，列表不自动替补或改选 |

### 失败与补偿

- 写入失败直接向上报错并做即时补偿（如新导入写库失败时尝试删掉刚建的目录，改名写库失败时尝试改回原名）。
- 文件删除失败时不删 SQL 记录；SQL 删除失败时保留记录并报错，用户重试走同一顺序即可（已删文件自动跳过）。
- 刷新联动由 `AppProviderScope` 统一接线：模型库提交后刷新自身并触发助手资产刷新，下载完成走同一回调路径。

## 历史数据一次性迁移

应用启动（`main`）在创建业务 Provider 前按固定顺序执行一次性数据收口，每步都有独立的 `app_metadata` 完成标记，互不干扰：

1. **Hive 迁移**（`LegacyImporter`）：将 1.x 的聊天、GGUF 记录和下载任务迁入 SQLite（用户可选择跳过，仅跳过 Hive 部分）。
2. **旧内部 MNN 登记**（`registerLegacyMnnInventory`，标记 `mnnSqlInventoryComplete`）：通过 `mnn_engine.listImportedModels()` 读取已有私有 MNN 库存（不初始化推理或启动服务），在单事务内补登记到 `model_assets`。
3. **旧软删除清理**（`cleanupLegacyMissingModels`，标记 `legacyMissingLlmAssetsRemoved`）：物理删除早期遗留的 `kind='llm' AND state='missing'` 记录并清理其助手引用，不碰磁盘文件和历史记录。

先登记旧 MNN 再清理旧 `missing` 记录，避免清理后残留目录又被当成新模型重新登记。任一步失败都不写完成标记，通过启动重试入口续跑未完成步骤。
