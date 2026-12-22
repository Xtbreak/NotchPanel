# Task B6：装配生产级 `LiveServiceContainer` 与端到端容器验证

## 目标
在 `Sources/NotchPanelBackend/LiveServiceContainer.swift` 将 B1–B5 全部真实后端服务装配为 `ServiceContainer`，并编写 `Tests/NotchPanelBackendTests/LiveContainerTests.swift` 验证全链路装配、路径对齐（录音与剪贴板图片路径与 SQLite 仓库一致）、密钥注入链路及基础读写闭环。

## 严格修改边界
- **仅允许新增或修改以下文件**：
  - `Sources/NotchPanelBackend/LiveServiceContainer.swift`
  - `Tests/NotchPanelBackendTests/LiveContainerTests.swift`
- **禁止**修改 `Sources/NotchPanelUI/`、`Sources/NotchPanelCore/`、`Sources/NotchPanelApp/`、`Package.swift` 及 B1–B5 已有源码文件。
- **文件行数红线**：每个 Swift 文件 `<= 300` 行。
- **测试规范**：使用 Swift 6 原生 `import Testing`（`@Suite`、`@Test`、`#expect`），禁止 `import XCTest`，禁止绑定真实监听端口、访问外网或写入真实系统 Keychain / 真实用户数据目录。

## 公开接口规格（`LiveServiceContainer.swift`）
```swift
public enum LiveServiceContainer {
    public static func makeDefault(baseDirectory: URL? = nil) throws -> ServiceContainer
}
```
并可提供 `internal static func make(...) throws -> ServiceContainer` 重载（允许测试注入 `secretBackend`、`launchAtLoginBackend`、`agentRoots`、`claudeStatuslinePort`）。

### 装配要求
1. 数据根目录：若 `baseDirectory` 为 `nil`，使用 `URL(fileURLWithPath: AppSettings.defaultDataDirectoryPath, isDirectory: true)`。
2. 初始化 `let database = try SQLiteDatabase(baseDir: targetDir)`，后续全部依赖目录的服务统一传入 `database.baseDir`（已规范化并解析符号链接），保证路径绝对对齐。
3. 仓储装配：
   - `SQLiteTodoStore(database: database)`
   - `SQLiteNoteStore(database: database)`
   - `SQLiteRecordingStore(database: database)`
   - `SQLiteClipboardStore(database: database)`
4. 设置与密钥：
   - `KeychainAndSettingsStore(baseDir: database.baseDir, secretBackend: ..., launchAtLoginBackend: ...)`
   - 尝试从 `database.baseDir/settings.json` 读取初始 `clipboard.ignoreConcealedPasswords`（文件不存在或解码失败时默认为 `true`）。
5. 系统输入与剪贴板：
   - `CGEventTapHotkeyService()`
   - `PasteboardMonitorService(store: clipboardStore, baseDir: database.baseDir, ignoreConcealedPasswords: ignoreConcealed)`
6. 双音源录音：
   - `LiveAudioRecordingService(baseDir: database.baseDir)`
7. 云端 AI：
   - `LiveCloudAIService(readSecret: { account in await settingsStore.readSecret(for: account) })`
8. AI 监控：
   - 生产默认调用 `LiveAgentMonitorService()`；测试重载使用注入的临时目录且 `claudeStatuslinePort: nil`。
9. 返回 `ServiceContainer(..., simulationDriver: nil, isMockMode: false)`。

## 必须覆盖的单元测试（`LiveContainerTests.swift`）
使用临时目录 + 内存 `SecretBackend` + 临时监控目录 + `claudeStatuslinePort: nil`，至少覆盖 4 个 `@Test` 用例：
1. **容器装配属性**：验证 `isMockMode == false`、`simulationDriver == nil`，且所有 10 个服务均已注入对应真实类型，数据目录生成 `notchpanel.db`。
2. **存储持久化闭环**：通过装配后的容器写入并读回 Todo、Note、Recording（校验 `recordings/rec-test.m4a` 路径与 `audioFileURL` 对齐且指向 `database.baseDir` 下）、Clipboard（校验 `clipboard-images/img-test.png` 与 `imageFileURL` 对齐）。
3. **设置与密钥透传**：通过 `settingsStore.saveSecret` 写入密钥，验证 `hasSecret` 返回 `true`；在 `asr.enabled = false` / `naming.enabled = false` 时 `cloudAIService` 返回 `.disabled` 脱敏结果而不发起网络请求。
4. **监控生命周期闭环**：通过容器 `agentMonitor.start()` 扫描临时 Codex 会话文件拿到非空快照，随后 `stop()` 收到 `.empty` 且释放资源。

## 验收命令
```bash
CLANG_MODULE_CACHE_PATH=$PWD/.build/clang-cache swift test --disable-sandbox --filter LiveContainerTests
```
并将精简中文总结写入输出摘要文件。
