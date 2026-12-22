# NotchPanel 项目宪法（AGENTS.md）

本项目是纯原生 macOS 单进程常驻应用（Swift 6 + AppKit + SwiftUI + 系统 SQLite + Keychain），仿「浮引」轻量化架构，追求极低内存、极低 CPU 与原生交互质感。

## 1. 目录归属矩阵

| 路径 | 归属方 | 编译期依赖 | 写入规则 |
|---|---|---|---|
| `Sources/NotchPanelCore/` | Antigravity | 无内部依赖 | 领域模型、服务协议与 Mock；**后端只读**。后端如需改协议，必须在任务回传摘要中提议，由前端侧统一评审修改 |
| `Sources/NotchPanelUI/` | Antigravity | 仅 `NotchPanelCore` | 纯原生前端；**Codex 严禁触碰** |
| `Sources/NotchPanelBackend/` | Codex CLI | 仅 `NotchPanelCore` | 按 `Storage/`、`SystemInput/`、`Audio/`、`CloudAI/`、`AgentMonitor/` 分任务包开发 |
| `Sources/NotchPanelApp/` | Antigravity | Core + UI + Backend | 薄组装入口，仅负责依赖注入与启动参数 |
| `Tests/NotchPanelCoreTests/` | Antigravity | Core + UI | 契约、刘海几何、状态机与纯原生 Markdown 单测 |
| `Tests/NotchPanelBackendTests/` | Codex CLI | Core + Backend | 各后端模块精准单测 |
| `docs/` & `scripts/` | Antigravity | — | 治理文档、ADR、性能基线、派单记录与门禁脚本 |

## 2. 常用命令

- 全量门禁：`./scripts/check.sh`
- 精准单测门禁：`./scripts/check.sh --filter <TestClassOrMethod>`
- 后端任务包边界验收：`./scripts/check.sh --backend-gate main --filter <TargetTests>`
- 构建应用包（仅项目内 `build/NotchPanel.app`）：`./scripts/build-app.sh`
- Codex CLI 统一派单命令：
  `codex exec -m gpt-6.3-astra -c model_reasoning_effort="medium" -o docs/tasks/<id>-summary.md`

## 3. 核心架构铁律（详见 `docs/invariants.md`）

1. **零 WebView**：全仓禁止 `import WebKit`、禁止 `WKWebView` / Electron / 浏览器内核。
2. **刘海几何绝对固定**：右侧严格 `0pt` 贴合物理刘海，左侧永久保留 `22pt` 纯黑指示区，任何状态下宽度零伸缩。
3. **双音源防降音红线**：系统声音走 macOS 14.2+ `AudioHardwareCreateProcessTap`；麦克风严禁开启 `VoiceProcessing` 或自动闪避，绝不压低电脑外放与系统录音音量。
4. **事件驱动低占用**：后台监控优先使用内核事件（`DispatchSource`），关闭开关立即彻底释放监听资源。
5. **凭据零泄漏**：API 密钥仅存系统 Keychain，严禁明文落盘，严禁出现在日志、报错或测试夹具中。

## 4. Swift 6 代码与粒度规范

- **线程隔离**：UI 与 `AppStore` 严格标注 `@MainActor`；存储、网络、文件监控使用独立 `actor` 或串行队列；CoreAudio 实时音频回调严禁堆分配、加锁或同步切主线程，仅写无锁环形缓冲。
- **文件粒度**：单文件建议控制在 300–400 行内，**超过 450 行必须按职责拆分**。
- **错误处理**：所有网络请求必须设置超时，对外仅暴露脱敏错误码与清晰中文提示。
- **测试框架**：本机仅安装 Command Line Tools（不含 Xcode `XCTest`），所有单元测试**必须使用 Swift 6 原生 `import Testing`（`@Suite` / `@Test` / `#expect`）**；SwiftUI 本地状态统一使用 `NotchTheme.swift` 定义的 `@ViewState`（`SwiftUI.State` 别名）。
- **提交规范**：中文提交信息，统一前缀 `feat:` / `fix:` / `refactor:` / `test:` / `docs:` / `chore:`。

## 5. NEVER 清单

- NEVER 在 `NotchPanelUI` 中 `import NotchPanelBackend`，或在 `NotchPanelBackend` 中 `import NotchPanelUI`。
- NEVER 让 Codex 修改 `Sources/NotchPanelUI/` 或未经批准修改 `Sources/NotchPanelCore/`。
- NEVER 在音频管线调用 `setVoiceProcessingEnabled(true)`。
- NEVER 在未经用户明确确认的情况下替换 `/Applications` 下的应用或修改开机自启项。
- NEVER 在派单单测时擅自运行全仓重测或绑定未授权端口的集成测试。
