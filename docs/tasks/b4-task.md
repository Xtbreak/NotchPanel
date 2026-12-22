# Task B4：实时转写与智能命名网络服务（CloudAI）

## 目标
在 `NotchPanelBackend/CloudAI/` 基于原生 `URLSession`（WebSocket + HTTP）实现通义百炼实时转写客户端（含 30 秒断线音频环缓存与最多 5 次指数退避重连）、OpenAI 兼容智能命名与分组客户端、SSRF 公共地址校验以及脱敏连接测试。

## 严格范围与文件边界
- **只允许创建/修改以下文件**：
  - `Sources/NotchPanelBackend/CloudAI/PublicURLValidator.swift`
  - `Sources/NotchPanelBackend/CloudAI/DashScopeRealtimeASRClient.swift`
  - `Sources/NotchPanelBackend/CloudAI/SmartNamingClient.swift`
  - `Sources/NotchPanelBackend/CloudAI/CloudAIService.swift`
  - `Tests/NotchPanelBackendTests/CloudAITests.swift`
- **绝对禁止修改**：`Sources/NotchPanelUI/`、`Sources/NotchPanelCore/`、`Sources/NotchPanelApp/`、`Package.swift`、`scripts/`、`docs/`、`Sources/NotchPanelBackend/Storage/`、`Sources/NotchPanelBackend/SystemInput/`、`Sources/NotchPanelBackend/Audio/`。
- **单文件行数上限**：每个 `.swift` 文件严格不超过 420 行（门禁 450 行硬拦截）。
- **静态红线**：所有网络请求必须设置超时；**严禁在任何日志或报错信息中打印、拼接 API 密钥**，对外仅暴露 `APIConnectionErrorCode` 及清晰中文说明。

## 必须实现的协议与规格（先只读核对 `Sources/NotchPanelCore/Protocols/ServiceProtocols.swift` 与 `Models/RecordingModels.swift`、`Models/SettingsModels.swift`）

### 1. `PublicURLValidator.swift`
- 校验 OpenAI 兼容服务地址：仅允许 `https://`、必须含合法公网主机名；拒绝 `localhost`、`*.local`、`127.0.0.0/8`、`10.0.0.0/8`、`172.16.0.0/12`、`192.168.0.0/16`、`169.254.0.0/16`、`0.0.0.0`、`::1`、`fc00::/7`、`fe80::/10` 等内网/回环地址，防止 SSRF。

### 2. `DashScopeRealtimeASRClient.swift`
- 精确对齐通义百炼实时转写协议：
  - URL：`wss://\(config.region.host)/api-ws/v1/realtime?model=\(config.model)&heartbeat=true`
  - Header：`Authorization: Bearer <key>`、`OpenAI-Beta: realtime=v1`，当 `config.workspaceID` 非空时附加 `X-DashScope-WorkSpace`。
  - 建连后发送 `session.update`（配置 `pcm` / `16000` Hz），收到 `session.updated` 后开始刷新发送队列。
  - 发送音频：`input_audio_buffer.append`（base64 编码 16kHz Int16 PCM）；音频流结束时发送收尾事件。
  - 解析事件：`conversation.item.input_audio_transcription.text`（`text + stash` 作为 `interimText`）、`conversation.item.input_audio_transcription.completed`（按 `item_id` 去重追加到 `finalSegments`）、`session.finished` 与 `error` / `failed`。
  - **断线保护**：重连期间最多缓冲 `16000 * 2 * 30 = 960_000` 字节音频，超出上限丢弃最旧分片并发出 `.audioGap`；保留断线前最后一条 interim 文本；指数退避最多重连 5 次（1s, 2s, 4s, 8s, 15s；支持注入退避时长便于单测秒跑）。
  - **连接测试 `testASRConnection`**：10 秒超时；仅握手 `session.update` → `session.updated`，绝不采集麦克风或发送音频。
  - 抽象可注入 WebSocket 传输层协议，默认实现走 `URLSessionWebSocketTask`。

### 3. `SmartNamingClient.swift`
- OpenAI 兼容 `POST`（若 `baseURL` 未以 `/chat/completions` 结尾则自动补全），经过 `PublicURLValidator` 校验，禁止自动重定向，设置请求超时（普通请求 15s、连接测试 10s）。
- 请求体：`response_format: {"type":"json_object"}`；当主机域名以 `.deepseek.com` 结尾时自动附带 `"thinking": {"type": "disabled"}`。
- 解析返回内容中的 JSON `{"title": "...", "group": "..."}`（兼容去掉 Markdown 代码块围栏）。
- 连接测试 `testNamingConnection`：发送极短 `max_tokens: 32` 请求 `只返回 JSON：{"title":"OK"}`，按状态码与错误正文准确映射 `APIConnectionErrorCode`（401→`.auth`、402/余额不足→`.quota`、模型不存在→`.model`、403→`.denied`、429→`.rate`、408/504/超时→`.timeout`、404→`.notFound` 等）。
- 抽象可注入 HTTP 传输闭包，便于单测 100% 离线验证。

### 4. `CloudAIService.swift`
- `public final class LiveCloudAIService: CloudAIServiceProtocol, @unchecked Sendable`，通过注入 `@Sendable (SecretAccount) async -> String?` 读取 Keychain 密钥（优先使用测试时传入的 `overrideKey`，留空回退 Keychain）。

## 测试与执行约束
- **不要加载流程型技能，直接编码并测试。**
- **必须使用 Swift 6 原生 `import Testing`（`@Suite("CloudAITests")` / `@Test` / `#expect`），严禁 `import XCTest`。**
- 全部测试 100% 离线运行，严禁访问真实外网：
  1. `PublicURLValidator` 拦截内网/回环/明文 HTTP，放行合法 HTTPS；
  2. DashScope ASR 模拟 WebSocket：正常握手与增量/去重终稿、断线 30 秒缓存溢出触发 `.audioGap` 与重连续传、最多 5 次重试后失败、`testASRConnection` 成功与错误码映射；
  3. SmartNaming 模拟 HTTP：JSON 与代码围栏解析、DeepSeek `thinking: disabled` 字段校验、`testNamingConnection` 错误码映射并断言报错文本不含原始密钥。
- **唯一允许运行的测试命令**：
  `CLANG_MODULE_CACHE_PATH=$PWD/.build/clang-cache swift test --disable-sandbox --filter CloudAITests`
