# 聊天思考深度

## 配置与生效范围

- 思考深度固定七档：**关闭、自动、低、中、高、超高、最大**，默认为**自动**。
- 档位保存在 `Assistant.reasoningLevel`（写入现有 SQLite `assistants.config` JSON）。助手设置页与聊天输入栏共用同一个滑块，拖动时预览、松手后提交，直接修改当前助手配置（不做单会话覆盖或按模型记忆）。
- 云端模型在能力配置中提供 `supportsThinking` 开关；未勾选时，聊天输入栏隐藏思考深度入口，发请求时也省略相关字段，但助手原本保存的档位不会被清除。旧配置缺省时，助手按“自动”、云端模型按“未声明支持”读取。
- 本地模型聊天直接按通用 OpenAI 兼容格式透传参数，不做额外能力探测。

## 请求链路与协议映射

流转路径：`Assistant.reasoningLevel` → `ChatRunConfig` 快照 → `ChatRunner` → `ChatProtocolClient.requestBody`。

单次 Run 开始时会冻结助手配置，首次请求与工具调用续轮共用同一档位；运行中修改配置会在下一次 Run 生效。

所有协议映射集中在 `reasoning_request.dart`（只按三种协议区分，不按供应商域名或模型名做特判）：

| 协议 | 请求参数转换 |
|---|---|
| OpenAI 兼容 | 传 `reasoning_effort`：关闭为 `none`，自动省略字段，其余档位直接传等级名（`low` / `medium` / `high` / `xhigh` / `max`） |
| Anthropic | 关闭传 `thinking.type: disabled`；自动开启 `adaptive` 并请求 `summarized`（此时省略 `temperature`）；其余档位额外传 `output_config.effort` |
| Gemini | 传 `generationConfig.thinkingConfig`：关闭预算为 `0`，自动省略预算，其余档位传固定预算并开启思考内容返回 |

Gemini 各档位对应的 token 预算依次为 `1,000` / `2,000` / `8,000` / `16,000` / `32,000`。不同服务端与模型对字段或档位的实际支持情况由对应接口决定。
