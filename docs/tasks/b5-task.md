# Task B5：多源 AI 会话监控引擎（Codex / Claude Code / Antigravity）

## 目标
在 `Sources/NotchPanelBackend/AgentMonitor/` 实现 `AgentMonitorServiceProtocol` 的生产版本 `LiveAgentMonitorService` 及三源只读日志适配器，并补齐完整离线单元测试 `Tests/NotchPanelBackendTests/AgentMonitorTests.swift`。

## 严格修改边界
- **仅允许新增或修改以下文件**：
  - `Sources/NotchPanelBackend/AgentMonitor/AgentLogSupport.swift`
  - `Sources/NotchPanelBackend/AgentMonitor/CodexLogAdapter.swift`
  - `Sources/NotchPanelBackend/AgentMonitor/ClaudeLogAdapter.swift`
  - `Sources/NotchPanelBackend/AgentMonitor/AntigravityLogAdapter.swift`
  - `Sources/NotchPanelBackend/AgentMonitor/AgentMonitorService.swift`
  - `Tests/NotchPanelBackendTests/AgentMonitorTests.swift`
- **禁止**修改 `Sources/NotchPanelUI/`、`Sources/NotchPanelCore/`、`Sources/NotchPanelApp/`、`Package.swift` 及其他后端子模块。
- **文件行数红线**：每个 Swift 源文件必须 `<= 420` 行（CI 硬上限 450 行）。
- **静态红线**：不得在代码或注释中出现被禁止的 Web 视图或语音闪避关键词；所有测试使用 Swift 6 原生 `import Testing`（`@Suite`、`@Test`、`#expect`），禁止 `import XCTest`。
- **禁止测试绑定固定端口**：单元测试必须完全离线且不得绑定真实监听端口（测试中传入 `claudeStatuslinePort: nil`）。

## 协议与公开入口
严格遵循 `Sources/NotchPanelCore/Protocols/ServiceProtocols.swift` 中的 `AgentMonitorServiceProtocol` 与 `Sources/NotchPanelCore/Models/AgentMonitorModels.swift`、`SettingsModels.swift` 模型定义。

公开类型：
```swift
public final class LiveAgentMonitorService: AgentMonitorServiceProtocol, @unchecked Sendable
```
提供两类初始化器：
1. 生产默认初始化器 `public convenience init()`：默认根目录为 `~/.codex/sessions`、`~/.claude/projects`、`~/.gemini/antigravity/brain`，默认 Claude 状态栏本地上报端口 `43821`。
2. 可注入初始化器（供 `LiveServiceContainer` 与单测使用）：允许注入 `codexRoot: URL`、`claudeRoot: URL`、`antigravityRoot: URL`、`claudeStatuslinePort: UInt16?`、`debounceNanoseconds: UInt64`、`discoveryIntervalSeconds: TimeInterval`、`now: @escaping @Sendable () -> Date`。

## 核心功能规格

### 1. 通用 JSONL 尾部读取与可见性规则（`AgentLogSupport.swift`）
- 仅读取每个 JSONL 文件最后 `512 * 1024` 字节（512 KB），若从文件中段截取则跳过首条不完整行，容错忽略坏行。
- 仅跟踪最近 12 小时内修改过的会话文件，每源最多保留最近 6 个活跃文件。
- 停滞判定：若解析出的会话状态为 `.running`，但文件最后修改时间距离 `now` 超过 15 分钟（900 秒），有效状态降级为 `.idle`。
- 通用 `DirectoryAndFileWatcher`：基于 `DispatchSource.makeFileSystemObjectSource`（`O_EVTONLY`，监听 `.write | .extend | .rename | .delete | .attrib`）实现事件驱动监听；取消时确保所有 `DispatchSource` 取消并在 cancel handler 中关闭对应文件描述符，杜绝 FD 泄漏。

### 2. Codex 适配器（`CodexLogAdapter.swift`）
- 文件发现：扫描 `codexRoot/YYYY/MM/DD/rollout-*.jsonl`（覆盖今天及前两天共 3 天目录，以兼容跨午夜长会话）。
- 解析规则：
  - `type == "session_meta"` 或 `"turn_context"`：提取 `payload.cwd` 最后一级目录名作为 `projectName`（最长 48 字符），提取 `payload.model` 作为 `modelName`。
  - `type == "event_msg"`：
    - `payload.type == "task_started"`：状态置 `.running`，记录 `turnID = payload.turn_id`，提取 `payload.model_context_window`（若 > 0）。
    - `payload.type == "task_complete"`：状态置 `.completed`，记录 `completedTurnID = payload.turn_id`。
    - `payload.type == "turn_aborted"`：状态置 `.idle`；`payload.type == "error"`：状态置 `.error`。
    - `payload.type == "token_count"`：
      - `payload.info.last_token_usage`：`contextUsedTokens = total_tokens`（缺失时用 `input_tokens + output_tokens`），`contextWindowTokens = payload.info.model_context_window`。
      - `payload.rate_limits` 包含 `primary` 与 `secondary`，字段支持 `used_percent` / `used_percentage` / `usedPercent`，`resets_at` / `resetsAt`（兼容 Unix 秒、Unix 毫秒 `>= 1e12`、ISO8601 字符串），`window_minutes`。
      - **必须严格区分 5 小时额度与周额度**：根据 `window_minutes` 分类，`<= 360` 归入 `fiveHourQuota`（`.fiveHour`），`>= 1440` 归入 `weeklyQuota`（`.weekly`）；仅当 `window_minutes` 缺失时默认 `primary -> .fiveHour`、`secondary -> .weekly`。
      - 若窗口 `resetsAt <= now`，将 `usedPercent` 归一为 `0`（避免显示已重置的过期高水位）。
  - `contextUsedPercent`：当 `contextWindowTokens > 0 && contextUsedTokens > 0` 时按 `(used / window) * 100` 钳位到 `0...100`。

### 3. Claude Code 适配器与本地状态栏接收器（`ClaudeLogAdapter.swift`）
- 文件发现：扫描 `claudeRoot/<project-dir>/*.jsonl`。
- 日志解析（跳过 `isSidechain == true` 或 `isMeta == true`）：
  - 提取 `cwd` 最后一级目录名作为 `projectName`（缺失时回退为 `<project-dir>` 名称）。
  - `type == "user"` 且存在 `message`：状态置 `.running`；若 `message.content` 数组不包含 `type == "tool_result"` 块，记录 `turnID = uuid`。
  - `type == "assistant"` 且存在 `message`：
    - `message.usage`：`contextUsedTokens = input_tokens + cache_creation_input_tokens + cache_read_input_tokens + output_tokens`（> 0 时更新）。
    - `message.model`（排除 `"<synthetic>"`）作为 `modelName`。
    - `message.stop_reason` 为 `"end_turn"` / `"stop_sequence"` / `"refusal"` 时置 `.completed`，`completedTurnID = turnID ?? uuid`；否则置 `.running`。
  - 上下文窗口：若 `modelName` 含 `[1m]`（忽略大小写）或 `contextUsedTokens > 200_000`，窗口取 `1_000_000`，否则取 `200_000`。
- 本地状态栏额度上报：
  - 实现轻量只绑 `127.0.0.1` 的循环回环 HTTP 接收器（默认端口 `43821`，端口为 `nil` 时不监听；绑定失败或被占用时静默降级不报错），接受 `POST /usage/claude`，请求体形如 `{"rate_limits":{"five_hour":{"used_percentage":...,"resets_at":...},"seven_day":{"used_percentage":...,"resets_at":...}}}`，响应 `204 No Content`。
  - 将纯解析逻辑抽为 `parseStatuslineHTTPRequest(_:)` 与 `normalizeStatuslineQuota(_:now:)`，便于离线单测覆盖。
  - 上报的额度有效期为 6 小时（21,600 秒）；有效期内附加到 Claude 会话的 `fiveHourQuota` / `weeklyQuota`，过期或未收到时为 `nil`。

### 4. Antigravity 只读适配器（`AntigravityLogAdapter.swift`）
- 文件发现：扫描 `antigravityRoot/<conversation-id>/.system_generated/logs/transcript.jsonl`（严格只读，绝不写入或修改任何文件）。
- 日志解析：
  - `type == "USER_INPUT"` 或 `"GENERIC"`：状态置 `.running`。
  - `type == "PLANNER_RESPONSE"`：
    - 提取 `model` 作为 `modelName`。
    - `tokens = input_tokens + cache_read_tokens + output_tokens`（> 0 时更新 `contextUsedTokens`）。
    - 上下文窗口：若 `modelName` 包含 `gemini` 或 `[1m]`（忽略大小写）或 `contextUsedTokens > 200_000`，窗口取 `1_000_000`，否则取 `200_000`。
    - 判断 `tool_calls`：若为非空数组则状态为 `.running`；若为空或缺失且 `status == "DONE"` 则状态为 `.completed`，`completedTurnID = "step_\(step_index)"`；若 `status == "ERROR"` 或 `"FAILED"` 则置 `.error`。
  - `projectName`：使用 `"Antigravity · <conversationID前8位>"`。
  - `fiveHourQuota = nil`、`weeklyQuota = nil`。

### 5. 聚合、完成闪烁与彻底释放（`AgentMonitorService.swift`）
- 事件驱动优先：通过 `kqueue` 目录与活跃文件监听器触发防抖刷新（默认 150ms），并辅以低频兜底目录发现定时器（默认 15 秒，带 5 秒 `leeway` 供系统定时器合并，以处理跨午夜新目录或新建会话目录）。
- **关闭彻底释放（强不变量）**：
  - 当 `stop()` 被调用，或 `settings.enabled == false` 时：立即取消全部 `DispatchSource` 监听器并关闭全部 FD、取消定时器、关闭 Claude 状态栏监听 socket、清空内部跟踪状态，并向 `snapshotStream` 发布 `.empty`。
  - 当某个单源开关（`codexEnabled` / `claudeEnabled` / `antigravityEnabled`）关闭时：立即释放该源的全部监听器/FD（关闭 Claude 时同步关闭状态栏监听 socket），从快照中移除该源会话并刷新发布。
  - 提供 `internal` 状态只读属性或方法（如 `debugResourceState()` 返回活跃 watcher 数量、定时器是否存活、状态栏是否监听）供单测严格断言彻底释放。
- **主会话与双柱聚合**：
  - 汇总所有启用源的可见会话，按运行态优先、其次 `updatedAt` 降序排列。
  - 根据 `settings.barDisplayPreference` 挑选 `primarySessionID`：指定源时优先选该源最近活跃（运行中优先）会话，无则回退 `.autoLatest`；`.autoLatest` 优先最近运行中会话，无则选最近更新会话。
  - `quotaOwner`：优先取 `primarySession`（若 `primaryQuota != nil`），否则回退到启用源中首个具备 `primaryQuota` 的会话。
  - `displayedQuotaPercent = quotaOwner?.primaryQuota?.usedPercent`、`displayedQuotaLabel = quotaOwner?.primaryQuota?.kind.displayLabel`、`displayedContextPercent = primarySession?.contextUsedPercent`。
- **完成闪烁去重与防误报**：
  - 首次扫描已有文件时仅登记历史 `completedTurnID`，绝不触发 `completionFlashStream`。
  - 仅在已启动监控之后，某启用源会话出现新的 `completedTurnID` 且当前状态为 `.completed` 时，触发一次 `AgentCompletionEvent`；同一 `completedTurnID` 绝不重复闪烁。
- 快照去重：仅当 `sessions` / `primarySessionID` / `displayedQuotaPercent` / `displayedQuotaLabel` / `displayedContextPercent` 发生变化时才向 `snapshotStream` 推送（停止发布 `.empty` 除外）。

## 必须覆盖的单元测试（`AgentMonitorTests.swift`）
至少覆盖以下 8 个独立 `@Test` 用例（全部基于临时目录与离线数据，不绑定真实端口）：
1. Codex 解析：正确识别 `task_started -> task_complete`、上下文占比，且当 `primary` 是周额度（`window_minutes: 10080`）、`secondary` 是 5 小时额度（`window_minutes: 300`）时准确分入 `weeklyQuota` / `fiveHourQuota`，过期重置窗口归零。
2. Claude 解析：跳过 sidechain/meta，准确累加 `input + cache_creation + cache_read + output` 计算 200k / 1M 上下文占比，识别 `end_turn` 完成态。
3. Claude 状态栏上报：解析原始 HTTP `POST /usage/claude` 报文并注入 `fiveHourQuota` / `weeklyQuota`，超过 6 小时后自动失效为 `nil`。
4. Antigravity 只读解析：从 `transcript.jsonl` 识别 `PLANNER_RESPONSE` 含 `tool_calls` 为运行中、无 `tool_calls` 且 `DONE` 为已完成，准确估算 1M 上下文，额度保持 `nil`。
5. 停滞降级与尾部大文件读取：超过 15 分钟未更新的 `.running` 降级为 `.idle`；超过 512 KB 的大 JSONL 文件尾部截断首行后仍可正确解析最新记录。
6. 多源聚合与显示偏好切换：同时存在 Codex / Claude / Antigravity 会话时，验证 `.autoLatest` / `.codex` / `.claude` / `.antigravity` 切换后 `primarySessionID`、`displayedContextPercent` 与 `displayedQuotaPercent` 行为正确。
7. 文件增量写入触发完成闪烁且不重复：初始历史已完成会话不闪烁；运行中文件追加 `task_complete` 后触发一次 `AgentCompletionEvent`，再次刷新同一回合不重复触发。
8. 单源与总开关关闭彻底释放资源：关闭 `antigravityEnabled` 后立即释放对应 watcher 且移除其会话；关闭总开关或调用 `stop()` 后，活跃 watcher 数为 0、定时器停止、状态栏监听关闭、快照重置为 `.empty`。

## 验收命令
完成后务必运行以下命令验证全部通过：
```bash
CLANG_MODULE_CACHE_PATH=$PWD/.build/clang-cache swift test --disable-sandbox --filter AgentMonitorTests
```
并将精简中文总结写入输出摘要文件。
