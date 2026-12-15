# 外部本地模型

模型库右上角的添加按钮提供两种本地导入方式：

- **复制到 ServLlama**：沿用原有流程，将 GGUF 或经 SAF 选择的 MNN 目录复制到应用私有目录。
- **使用外部模型**：直接登记手机存储中的真实路径，不复制模型文件。GGUF 选择单个文件，MNN 选择完整模型目录。

## 文件选择与存储权限

- 内置轻量浏览器 `ModelFileBrowser` / `ModelFilePickerPage` 用于浏览主共享存储，只展示直接子目录和 `.gguf` 文件，并提供根目录快捷跳转和“选择当前目录”（MNN 用）按钮。
- **不要拿 `file_picker` 返回的路径当外部模型路径**：Android 下 `file_picker` 会把选中文件拷贝到应用缓存目录。
- 仅在打开外部选择器时按需申请存储权限：Android 11+（API 30+）申请 `MANAGE_EXTERNAL_STORAGE`（所有文件访问），Android 9–10（API 28–29）申请旧版读取权限（Android 10 配合 `requestLegacyExternalStorage`）。复制导入不需要这项权限。

## 登记与管理规则

- 外部模型复用 `model_assets` 表，通过 `storage_owner = 'external'` 区分，按 `(engine, path)` 去重。
- 仅在登记时读取必要元数据（GGUF 文件大小，MNN 目录大小与能力标记）；启动和列表刷新直接读 SQL，不检查外部文件是否存在。源文件被外部移动或删掉时，会在实际加载时由引擎报错。
- **不修改用户源文件**：
  - 外部改名只更新 SQL 中的 `name` 和 `runtime_id`，保持资产 `id` 和源路径不变。
  - 移除外部模型只删 SQL 登记并清空当前选中引用，保留源文件和聊天历史。
  - 外部 GGUF 投影器（`mmproj`）复用同一外部选择器，更换或移除时只解除引用，不删文件。
  - 外部 MNN 改名或移除时会顺手清理 `mnn_engine` 私有目录下的运行缓存（mmap/GPU 缓存），缓存清理失败不影响已提交的记录变更。

## 引擎加载

- **llama.cpp**：直接将登记的 GGUF 和 `mmproj` 路径作为启动参数传入。
- **MNN**：调用 `mnn_engine` 的 `loadModelFromPath` 接口，与私有导入模型共用同一套加载与会话管线。由于插件默认用目录名作为模型 ID，ServLlama 会显式传入 SQL 中的 `runtime_id`，使外部模型支持自定义重命名而不改源目录名；生成的 mmap/GPU 缓存仍保存在插件私有目录下并按该 ID 索引。
