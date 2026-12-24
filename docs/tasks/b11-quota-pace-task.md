# Task B11: Agent HUD 风格不固定节拍轮询调度（QuotaPace）

不要加载 `brainstorming` / `writing-plans` 等流程型技能，直接按本清单修改代码并跑指定单测。

## 改动范围限制（严格遵守）
- **只允许修改/新增**：
  - `Sources/NotchPanelBackend/AgentMonitor/AgentQuotaScheduler.swift`（新增）
  - `Sources/NotchPanelBackend/AgentMonitor/AgentQuotaCache.swift`
  - `Sources/NotchPanelBackend/AgentMonitor/AgentMonitorService.swift`
  - `Tests/NotchPanelBackendTests/AgentQuotaPaceTests.swift`（新增，勿向已有 449 行的 `AgentMonitorTests.swift` 追加代码）
- **禁止修改** `Sources/NotchPanelCore/`、`Sources/NotchPanelUI/`、`Sources/NotchPanelApp/` 及其他测试文件。
- **行数红线**：每个 Swift 文件必须严格 **≤ 450 行**（当前 `AgentMonitorService.swift` 411 行，核心节拍状态、计算与 timer 管理全部放到 `AgentQuotaScheduler.swift`）。
- **合规红线**：
  - `Antigravity` 默认 `QuotaRefreshPace.defaultPace(for: .antigravity)` 为 `.manual`（仅手动，绝不自动轮询）；仅当用户显式将其配置为非 `.manual` 档位时才按所选步长 + 随机抖动调度。
  - 严禁探测 Antigravity 本地 Language Server，严禁读取 Claude Desktop 凭证。
  - 所有单元测试 100% 离线，绝不启动真实 `agy`/`codex`/`claude` 进程，绝不绑定真实端口。

## Core 已完成模型（直接复用）
位于 `Sources/NotchPanelCore/Models/QuotaPaceModels.swift` 与 `SettingsModels.swift`：
- `QuotaRefreshInterval`：`15s / 30s / 1m / 3m / 5m / 15m / 30m / 1h / manual`
  - `intervalSeconds: TimeInterval?`（`.manual` 为 `nil`）
  - `maxSpreadSeconds: TimeInterval`（`5 / 10 / 20 / 60 / 90 / 180 / 240 / 300 / 0`）
- `QuotaRefreshPace(every:spread:)`：
  - `intervalSeconds`、`maxSpreadSeconds`
  - `runningIntervalSeconds`（步长的 `2/3`）
  - `spacingSeconds`（步长的 `1/3`，`.manual` 时 `60s`）
  - `QuotaRefreshPace.defaultPace(for:)`：`codex`/`claude` 默认 `3m + spread: true`，`antigravity` 默认 `manual + spread: true`
- `AgentMonitorSettings` 新增 `codexPace`、`claudePace`、`antigravityPace` 与 `pace(for source: AgentSource) -> QuotaRefreshPace`。

## 具体实现清单

### 1. 扩展 `AgentQuotaCache.swift`（持久化 `triedAt` 防重启重跑）
- 在 `AgentQuotaCache` 新增可选字段 `triedAt: Date?`（兼容旧缓存文件解码，默认 `nil`），计算属性 `lastAttemptAt: Date { triedAt ?? observedAt }`。
- 新增 `static func loadMetadata(_ source: AgentSource, from directory: URL?, now: Date) -> Date?` 或扩展 `load` 支持读取已记录的 `triedAt`（即使上次刷新失败没有有效额度，也能保留 `triedAt` 和上次有效缓存，对应 Agent HUD `usage.rs` 的 `memo["tried"]` 与「The last good reading outlives a failed run」）。
- 刷新失败时：保留原缓存中的有效 `fiveHour`/`weekly`/`pools`/`observedAt` 不被覆盖，仅更新 `triedAt = now` 原子写盘（若此前无缓存，也可只记录 `triedAt` 到轻量结构或同文件，保证重启不会立即重跑失败的命令）。

### 2. 新增 `AgentQuotaScheduler.swift`（对齐 Agent HUD `pace.rs`）
在 `LiveAgentMonitorService` 的串行 `queue` 上运行：
- 构造支持注入确定性抖动函数：`drawSpread: @Sendable (TimeInterval) -> TimeInterval = { $0 > 0 ? Double.random(in: 0...$0) : 0 }`，以及完成跟进延迟 `completionFollowUpDelay: TimeInterval = 3`。
- 维护每个启用来源的节拍状态：
  - `lastAttemptAt: Date?`（启用来源时从磁盘缓存 `triedAt ?? observedAt` 初始化；若无历史缓存则以 `now` 为锚点，避免启动瞬间无故拉起子进程，且保护已有测试不会在 `start()` 瞬间误调真实 CLI）。
  - `nextDueAt: Date?`
  - `lastPace: QuotaRefreshPace?`
  - `wasRunning: Bool`
- 调度规则（与 `pace.rs` 逐条对齐）：
  1. **`every == .manual`**：`nextDueAt = nil`，绝不自动调度。
  2. **普通间隔 + 只向后随机抖动**：`base = isRunning ? pace.runningIntervalSeconds! : pace.intervalSeconds!`，`spread = pace.spread ? drawSpread(pace.maxSpreadSeconds) : 0`，`nextDueAt = anchor.addingTimeInterval(base + spread)`（只延后、不提前）。
  3. **运行态加速（`!wasRunning && isRunning`）**：将未到期的 `nextDueAt` 缩短为 `min(existing, max(anchor + pace.spacingSeconds, anchor + runningStep + spread))`。
  4. **对话结束跟进（`wasRunning && !isRunning` 或收到完成事件）**：若 `every != .manual`，将 `nextDueAt` 提前至 `min(existing, max(now + completionFollowUpDelay, anchor + pace.spacingSeconds))`（严格遵守 `1/3` 步长最小冷却间距）。
  5. **被动日志已刷新去重**：当 Codex 被动 `rollout-*.jsonl` 或 Claude `~/.claude.json` 出现比 `lastAttemptAt` 更新的 `observedAt` 时，推进 `lastAttemptAt = observedAt` 并顺延 `nextDueAt`，避免刚拿到新数据又立刻拉起 CLI。
  6. **配置变更即时重算**：修改 `pace.every` 或 `pace.spread` 时立刻按新节拍重算 `nextDueAt` 并重新装配定时器。
  7. **统一单 `DispatchSourceTimer`**：
     - 仅在 `started && settings.enabled` 且存在非 `nil` 的 `nextDueAt` 时激活；取所有启用来源中最早的 `nextDueAt`，以 `max(1.0, earliest.timeIntervalSince(now))` 装配单次触发 timer（1 秒地板既防唤醒瞬间抖动，也保证快速单测在 `stop()` 前不会误触发真实 CLI）。
     - 停用来源、全设为 `.manual`、关闭总开关或调用 `stop()` 时立刻取消并置空 timer，释放全部状态。
  8. **测试钩子（`internal`）**：
     - `nextScheduledDate(for source: AgentSource) -> Date?`
     - `runDueScheduledRefreshes() async`：检查当前 `now()` 已到期的所有非 `.manual` 启用来源并触发非阻塞刷新（受 `refreshing` / `generation` 保护不并发重入），完成后更新 `lastAttemptAt` 与下一轮 `nextDueAt`。

### 3. 接入 `AgentMonitorService.swift`
- 新增可选注入参数 `drawSpread: @escaping @Sendable (TimeInterval) -> TimeInterval = { $0 > 0 ? Double.random(in: 0...$0) : 0 }`（保持现有 `init` 调用完全向后兼容）。
- `enable(_ source:)` 加载缓存的 `lastAttemptAt` 并交给 `scheduler`。
- `configure(...)` 在启用/停用/改设置/停止时同步 `scheduler`；`stop()` 或 `enabled == false` 立即 `scheduler.cancelAll()`。
- `refresh()` 把各来源当前 `isRunning`、是否刚完成、以及被动日志 `observedAt` 同步给 `scheduler` 更新节拍。
- `refreshQuota(for source:)` 成功或失败均记录 `triedAt = now()`、写盘保留旧有效数据，并通知 `scheduler.recordAttempt(for: source, at: date, pace: ..., isRunning: ...)`。
- `debugResourceState().timerActive` 纳入 `scheduler.isTimerActive`。

### 4. 新增离线测试 `Tests/NotchPanelBackendTests/AgentQuotaPaceTests.swift`
使用假 `now` 时钟 + 确定性 `drawSpread` + 假 `CLIRunner`（全离线、不绑端口、不跑真实 CLI），覆盖：
1. 默认档位：Codex/Claude 为 `3m + spread`，Antigravity 为 `manual + spread`（Antigravity 默认永不产生 `nextDueAt`，推进时间 10 小时也不触发 `agy`）。
2. 抖动开关：`spread = true` 延后确定值（例如 3m 档 + 45s = 225s），`spread = false` 准点 180s 到期。
3. 运行中加速（`2/3` 步长 = 120s）与对话完成后 3s 跟进但受 `1/3` 步长（60s）最小冷却限制。
4. Antigravity 手动改为 `.minutes15` 后按 15m + 抖动调度，改回 `.manual` 后立刻清除调度。
5. 失败退避与重启防重跑：刷新失败保留上次有效额度并写入 `triedAt`；新建 `LiveAgentMonitorService` 实例加载同缓存目录时不会在重启瞬间重跑 CLI，而是等待剩余步长。
6. 关闭来源 / `stop()` 后 `timerActive == false` 且不再触发任何 CLI 刷新。

## 验收命令（只跑以下命令）
1. `wc -l Sources/NotchPanelBackend/AgentMonitor/*.swift Tests/NotchPanelBackendTests/AgentQuotaPaceTests.swift`（全部 ≤ 450 行）
2. `swift test --filter "NotchPanelBackendTests.(AgentMonitorTests|AgentQuotaPaceTests)"`
