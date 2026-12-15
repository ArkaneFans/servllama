# 离线语音模型与任务

## 模型目录与校验

- 预设语音模型目录定义在 `assets/speech/catalog.json`，每个下载包都锁定仓库 revision、精确字节数和 SHA-256。
- 在线下载与本地 ZIP 导入共用 `SpeechModelService` 的包校验逻辑，并统一登记到 SQLite `model_assets` 表（与语言模型库共用同一索引）。
- 刷新语音模型列表只读 SQL，不逐个扫盘校验文件；实际执行语音任务前再校验所选模型包完整性。中断的安装任务保留手动继续流程。

## CrispASR TTS 预设

当前内置 TTS 预设为 **CosyVoice3 0.5B Q4_K**（来源：[cstr/cosyvoice3-0.5b-2512-GGUF](https://huggingface.co/cstr/cosyvoice3-0.5b-2512-GGUF)，约 750.5 MiB，包含 Q4_K LLM、Q8_0 flow、F16 HiFT vocoder 及内置音色库，支持中/英/日/韩/德/法/西等多语种）。

- 对应 recipe 为 `SpeechRecipe.crispCosyVoiceTts`，直接走固定版本 `CrispASR 0.8.37` 原生库中的 `cosyvoice3-tts` 后端（原生构建清单见 `native/speech/android-arm64-v8a.json`）。
- CrispASR 会按固定文件名在 LLM 同级目录自动查找 flow、HiFT 和音色库，因此包校验会严格检查这些文件名、大小、GGUF 魔数和哈希。该预设使用默认内置音色，不调用 `setCodecPath()` / `setVoice()`，不提供音色克隆和语速调节。
- 保留常规合成水印与输出 WAV 的 C2PA 签名，界面仍展示 CrispASR 标记提示。
- **旧预设兼容**：已安装的 `crispQwenTts` 包和历史任务快照继续受支持，更新目录不会删掉用户已有权重或改选当前 TTS 模型。

## 删除与聊天联动

- **删除规则**：与语言模型库一致（见 [model-library-sql-design.md](model-library-sql-design.md)）。确认无驻留和活跃任务后，先删模型目录，再删 SQL 记录；已完成的历史任务快照和输出音频会保留，音频任务和结果有单独的删除清理流程。
- **ASR 插入聊天草稿**：转写结果插入聊天输入框前需要用户确认，只写入当前内存草稿而不直接发送；如果确认时用户已切到别的会话或助手，弹窗会明确提示并重新核对目标上下文。
