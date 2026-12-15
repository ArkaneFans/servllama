# 联网搜索

## 交互与配置

- **聊天快捷入口**：点击聊天输入框的搜索按钮可开关当前助手的联网搜索，并切换全局搜索源（附带跳转设置页的入口）。关闭时隐藏搜索源列表但保留上次选中的服务；开启且有可用服务时，输入栏图标显示对应搜索源 Logo。
- **生效范围**：搜索开关挂在助手上，同一助手下的会话共享；尚未选定模型时也可以预先开启。
- **服务管理**：在 **设置 → 搜索服务** 中增删、排序、配置和测试各搜索服务，并设置全局结果条数（默认 `5`，范围 `1–10`）。编辑页支持在不进入聊天的情况下直接测试当前草稿配置。

## 支持的搜索源

| 搜索源 | 配置与请求要点 |
|---|---|
| Bing | 公共 HTML 搜索，无需 API Key |
| DuckDuckGo | 公共 HTML 搜索；可选区域参数 `kl`，默认 `us-en` |
| Tavily | JSON API；可配接口地址、API Key 和搜索深度（`basic` / `advanced`） |
| SearXNG | 自建实例地址；可选逗号分隔的引擎列表与语言；同时填写用户名和密码时启用 HTTP Basic Auth（密码原样透传） |
| DeepSeek | 需 API Key；请求 `/v1/tools/search`（传 query、count、`need_content: false`），query 上限 128 个 Unicode 字符，摘要优先取 `summary` 再回退 `snippet` |

## 存储与执行

| 数据 | 存储位置 |
|---|---|
| 助手搜索开关 | SQLite `assistants.config` 中的 `searchEnabled` |
| 搜索服务配置、排序与凭据 | SQLite `search_services` 表 |
| 全局当前选中的服务 ID 与结果条数 | `SharedPreferences`（经 `KvStorage`） |

- 发送消息时，`ChatRunner` 在内存中捕获当前搜索服务配置和条数限制；如果模型支持工具调用且助手开启了搜索，`AgentToolService` 会注入 `web_search` 工具，由模型决定是否调用。
- 配置修改在下一次 Run 生效；运行中关闭搜索会取消当前 Run；删除正在使用的服务会清空全局选中并阻止后续搜索调用。
- 工具卡片（`ToolPart`）仅保存查询词、来源 URL、标题、摘要、检索时间和执行状态，删除服务后历史记录依然可读；服务配置和 API Key / 密码不进入 Run 快照、工具回执或日志。
- 首次初始化时默认写入 Bing 和 DuckDuckGo，并一次性迁移旧版助手的搜索权限（通过 SQLite 标记记录，避免用户删除默认服务后被重复重建）。
