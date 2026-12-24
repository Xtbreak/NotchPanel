# Task B10: Agent HUD 风格三端额度获取（Antigravity / Codex / Claude）

不要加载 `brainstorming` / `writing-plans` 等流程型技能，直接按本清单修改代码并跑指定单测。

## 改动范围限制（严格遵守）
- **只允许修改/新增**：
  - `Sources/NotchPanelBackend/AgentMonitor/` 下的文件
  - `Sources/NotchPanelBackend/LiveServiceContainer.swift`
  - `Tests/NotchPanelBackendTests/AgentMonitorTests.swift`
- **禁止修改** `Sources/NotchPanelCore/`、`Sources/NotchPanelUI/`、`Sources/NotchPanelApp/` 及其他测试文件。
- **行数红线**：每个 Swift 文件必须严格 **≤ 450 行**（合理拆分文件）。
- **合规红线**：
  - **严禁**任何后台定时轮询执行 `agy`、`claude` 或 `codex app-server`；所有外部 CLI 仅在手动调用 `refreshQuota(for:)` 时执行一次。
  - **严禁**探测 Antigravity 本地 Language Server，**严禁**读取 Claude Desktop Cookie/Token/SQLite。
  - 单测完全离线：禁止启动真实外部 `agy`/`codex`/`claude` 进程，禁止绑定真实端口。

## Core 已完成契约（直接复用）
- `AgentSource.quotaSupportedSources == [.codex, .claude, .antigravity]`，`supportsLocalQuota == true`。
- `NamedQuotaWindow(id:label:kind:usedPercent:resetsAt:)` 已在 `NotchPanelCore` 中定义。
- `AgentSourceConnectionStatus` 新增可选参数（均有默认值）：
  `fiveHourQuota: QuotaWindow? = nil, weeklyQuota: QuotaWindow? = nil, quotaPools: [NamedQuotaWindow] = []`
- `AgentMonitorServiceProtocol` 新增：
  `func refreshQuota(for source: AgentSource) async -> String?`（返回 `nil` 表示成功，非空 `String` 为简短中文错误提示）。

## 具体实现清单

### 1. 新增 `AgentQuotaCache.swift`
- 定义内部可编码缓存结构（记录 `source`、`observedAt`、`fiveHour`、`weekly`、`pools: [NamedQuotaWindow]`），原子写入 `<cacheDir>/<source>-usage.json`（保留 30 天内数据，超过 30 天或未来时间戳忽略）。
- 过期归零辅助：任意 `QuotaWindow` / `NamedQuotaWindow` 若 `resetsAt <= now`，将其 `usedPercent` 归一化为 `0`。
- 提供可执行文件定位工具：
  - `findExecutable(named:)`：按 `~/.local/bin/<name>`、`/opt/homebrew/bin/<name>`、`/usr/local/bin/<name>`、`PATH` 顺序查找。
  - `isRealAntigravityCLI(_ url: URL, readBytes:)`（参考 Agent HUD `antigravity/process.rs`）：读取前 4096 字节；若非 `#!` 开头则为原生 CLI 二进制；若为 2 行 Homebrew cask wrapper（第一行 `#!/bin/bash`，第二行 `... exec "<abs_path>" "$@"` 且目标文件存在且非 `#!` 开头）也视为原生 CLI；其他脚本（桌面 IDE 启动器）一律跳过。
- 定义可注入的 CLI 执行协议/闭包（`CLIRunner`），供默认真实 `Process` 实现和单测 fake 实现共用；真实执行需支持自定义环境变量、stdin 写入、逐行或全量 stdout 读取、超时硬终止（防僵尸进程），且绝对不能阻塞 `LiveAgentMonitorService` 的串行 `queue`。

### 2. 新增 `AntigravityQuotaClient.swift`
- **路径 A：`POST /usage/antigravity` 状态栏上报解析**
  - 接收 JSON：`{ "email": "...", "observedAt": "ISO8601", "quota": { "<bucketId>": { "remaining_fraction": 0.75, "reset_time": "ISO8601" } } }`。
  - `remaining_fraction` 须为 `0.0...1.0` 有限浮点，换算 `usedPercent = (1.0 - fraction) * 100.0`；忽略 `<= 1970-01-02` 的无效 `reset_time`。
  - 超过 `300` 秒无新上报视为过期（过期时回退至本地 `antigravity-usage.json` 缓存）。
- **路径 B：手动 `agy -p /usage --output-format json`**
  - 仅在 `refreshQuota(for: .antigravity)` 时运行，注入 `AGY_CLI_DISABLE_AUTO_UPDATE=true`，超时 60 秒。
  - `status == "ERROR"` 时透传 `error` 文案；要求 `status == "SUCCESS"` 且 `command.name == "usage"`，解析 `command.data.groups[].buckets[]`，拒绝重复 `id`。
- **多池与窗口分类（参考 Agent HUD `buckets.rs`）**
  - 窗口：优先 `bucket.window`（`"5h"` → `.fiveHour`，`"weekly"` → `.weekly`），缺失时看 `bucket.id` 末尾 `-`/`_` 后缀。
  - 池名：`gemini-carbon` 或组名含词 `carbon` → `"Carbon"`；`gemini-argon` 或含词 `argon` → `"Argon"`；`3p` 或组名含 `claude`/`gpt`/`3rd` → `"3rd-party"`；`gemini` 或含 `gemini` → `"Gemini"`；其余用组名或桶名。
  - 单组时 `NamedQuotaWindow.label` 用 `"5 小时额度"` / `"周额度"`；多组时用 `"<池名> · 5小时"` / `"<池名> · 周额度"`。
  - 顶层 `fiveHour` 取所有 `.fiveHour` 桶中 `usedPercent` 最大者；`weekly` 取所有 `.weekly` 桶中 `usedPercent` 最大者。

### 3. 新增 `CodexClaudeQuotaClient.swift`
- **Codex 手动刷新（参考 Agent HUD `codex/account.rs` + `limits.rs`）**
  - 运行 `<codex> app-server --listen stdio://`（超时 30 秒，若指定自定义 codex home 则注入 `CODEX_HOME`）。
  - 发送 JSON-RPC 行：`{"id":1,"method":"initialize","params":{"clientInfo":{"name":"notchpanel","title":"NotchPanel","version":"1.0.0"}}}`；收到 `id == 1` 的 `result` 后发送 `{"method":"initialized"}` 与 `{"id":2,"method":"account/rateLimits/read"}`。
  - 解析 `id == 2` `result`：`rateLimitsByLimitId`（按 `"codex"` 优先排序）或回退 `rateLimits`。每个桶的 `primary`/`secondary` 读取 `usedPercent`、`windowDurationMins`（`<= 360` → `.fiveHour`，`>= 1440` → `.weekly`，缺失时 `primary` → `.fiveHour`，`secondary` → `.weekly`）、`resetsAt`（Unix 秒或 ISO8601）。主 `"codex"` 桶填 `fiveHour`/`weekly`；若存在其他桶（如 `Spark`），将所有桶按序生成 `quotaPools`。
- **Claude 被动直读 `~/.claude.json` + 手动刷新（参考 Agent HUD `claude/usage_record.rs` + `engine_usage.rs` + `quota_windows.rs`）**
  - 被动读取 `claudeGlobalConfigURL`（默认 `$CLAUDE_CONFIG_DIR/.claude.json` 或 `~/.claude.json`，限制 2 MB）：校验 `oauthAccount.accountUuid` 非空且与 `cachedUsageUtilization.accountUuid` 一致，`fetchedAtMs` 为有限正数、不超 `now`、且在 30 天内，解析 `utilization` 字段。
  - 手动 `refreshQuota(for: .claude)`：若 `cachedUsageUtilization` 在 `60_000 ms` 内新鲜，直接采用无需启动子进程；否则运行 `<claude> -p --input-format stream-json --output-format stream-json --verbose --settings '{"disableAllHooks":true}'`（env `CLAUDE_CODE_ENTRYPOINT=notchpanel`，超时 40 秒），发送 stdin 行 `{"type":"control_request","request_id":"notchpanel-usage","request":{"subtype":"get_usage","skip_behaviors":true}}`，读取 `type == "control_response"`：
    - `response.subtype == "error"` 返回错误文案；
    - `response.response.rate_limits_available == true` 解析 `rate_limits`：`five_hour`（`utilization` / `used_percentage`、`resets_at`）、`seven_day`，及可选模型家族池 `seven_day_opus`/`seven_day_sonnet`/`seven_day_haiku`/`seven_day_fable`/`seven_day_mythos` 或 `limits[]`（`kind == "weekly_scoped"`）填 `quotaPools`（如 `"Opus · 周额度"`）。
    - `rate_limits_available != true` 时调用 `<claude> auth status --json`（10 秒超时）区分未登录（`loggedIn == false`）与 API Key 登录（无订阅额度）。

### 4. 更新 `ClaudeLogAdapter.swift`、`CodexLogAdapter.swift`、`AgentMonitorService.swift`、`LiveServiceContainer.swift`
- `ClaudeLogAdapter.swift`：`parseStatuslineHTTPRequest` 支持按路径分发 `POST /usage/claude` 与 `POST /usage/antigravity`（返回带 `AgentSource` 的解析结果）；`StatuslineReceiver` 改为共用接收器（回调 `(AgentSource, StatuslinePayload)`）。
- `CodexLogAdapter.swift`：目录回溯从 `0...2` 扩展到 `0...9`（10 天，保持 `LogDiscovery.recent` 默认 6 篇及 12 小时过滤逻辑不破坏现有 `fileLimits` 测试）。
- `AgentMonitorService.swift`：
  - 新增可选构造参数：`cacheDirectory: URL? = nil`、`claudeGlobalConfigURL: URL? = nil`、`cliRunner: ...`（均保留向后兼容默认值）。
  - `LiveServiceContainer.swift` 传入 `cacheDirectory: root`。
  - `StatuslineReceiver` 提升到服务级：只要 `.claude` 或 `.antigravity` 任一启用即开启监听；两者均停用或服务停止时立即关闭并释放；`debugResourceState().listening` 反映真实监听状态。
  - 启动/启用某来源时自动加载 `<cacheDir>/<source>-usage.json`（及 Claude 的 `~/.claude.json` `cachedUsageUtilization`）；停用或停止时清空内存状态与 watcher。
  - 对三端统一按最新有效来源合并额度（实时日志 / 状态栏 / `~/.claude.json` / 手动刷新缓存），并将 `fiveHourQuota`、`weeklyQuota`、`quotaPools` 填到 `AgentSourceConnectionStatus` 和对应会话快照上。
  - 实现 `refreshQuota(for source: AgentSource) async -> String?`：在 `queue` 外执行 CLI，成功则原子写缓存、更新内存并推送新快照返回 `nil`；失败保留上次有效缓存并返回简短中文错误提示。

### 5. 离线单元测试（`Tests/NotchPanelBackendTests/AgentMonitorTests.swift`）
- 更新既有测试中 `sourceStatuses` 为 3 项（`.codex`、`.claude`、`.antigravity`）。
- 补充离线测试覆盖：
  1. `AntigravityQuotaClient`：`agy /usage` 多组多桶解析（含 `1970-01-01` 重置时间忽略、重复 ID 拒绝、`status == "ERROR"` 透传）、单组 vs 多组命名、原生二进制 vs Homebrew wrapper vs IDE 启动器脚本识别。
  2. `POST /usage/antigravity` 状态栏上报解析、300 秒过期回退本地缓存。
  3. `Codex` `app-server` `rateLimitsByLimitId`（含额外桶）与 `rateLimits` 解析及 `refreshQuota(for: .codex)` 缓存持久化 + 失败保留旧缓存。
  4. `Claude` `~/.claude.json` `cachedUsageUtilization`（含 `accountUuid` 校验、60 秒新鲜直读跳过子进程、30 天保留）+ `get_usage` `control_response`（含 `seven_day_sonnet` 等家族池）+ `rate_limits_available == false` 触发 `auth status` 区分未登录/API Key。
  5. 开关切换与资源释放：仅开 Antigravity 时可监听、三端关闭或 `stop()` 后 `watcherCount == 0 && !timerActive && !listening`。

## 验收命令（只跑以下命令，不要跑全仓或绑定端口测试）
1. `wc -l Sources/NotchPanelBackend/AgentMonitor/*.swift Sources/NotchPanelBackend/LiveServiceContainer.swift`（全部 ≤ 450 行）
2. `swift test --filter NotchPanelBackendTests.AgentMonitorTests`
