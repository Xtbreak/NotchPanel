# Task B1：本地存储、Keychain 与开机自启（Storage）

## 目标
在 `NotchPanelBackend` 中基于 macOS 系统原生 `libsqlite3`、`Security.framework`（Keychain）和 `ServiceManagement`（`SMAppService`）实现全部存储层协议，保证 Swift 6 严格并发安全、零第三方依赖、全量可单测且不污染用户真实数据目录、真实 Keychain 或真实开机自启项。

## 严格范围与文件边界
- **只允许创建/修改以下文件**：
  - `Sources/NotchPanelBackend/Storage/SQLiteDatabase.swift`
  - `Sources/NotchPanelBackend/Storage/SQLiteRepositories.swift`（若超过 400 行请拆分为独立小文件，如 `SQLiteTodoAndNoteStores.swift`、`SQLiteRecordingAndClipboardStores.swift`）
  - `Sources/NotchPanelBackend/Storage/KeychainAndSettingsStore.swift`
  - `Tests/NotchPanelBackendTests/StorageTests.swift`
- **绝对禁止修改**：`Sources/NotchPanelUI/`、`Sources/NotchPanelCore/`、`Sources/NotchPanelApp/`、`Package.swift`、`scripts/`、`docs/`。
- **单文件行数上限**：每个 `.swift` 文件严格不超过 420 行（门禁 450 行硬拦截）。

## 必须实现的协议（见 `Sources/NotchPanelCore/Protocols/ServiceProtocols.swift`）
先只读查看 `Sources/NotchPanelCore/Models/*.swift` 和 `Sources/NotchPanelCore/Protocols/ServiceProtocols.swift` 确认精确签名，然后以 `public` 类型实现：
1. `public actor SQLiteDatabase`
   - 链接系统 `import SQLite3`，开启 `PRAGMA journal_mode=WAL; PRAGMA foreign_keys=ON; PRAGMA busy_timeout=5000;`
   - 版本化 Schema 建表（`schema_migrations` / `todo_categories` / `todo_items` / `notes` / `recordings` / `clipboard_items`），支持重复打开幂等初始化
   - 提供事务与参数化绑定封装，严格释放 `sqlite3_stmt` 与数据库句柄
2. `public actor SQLiteTodoStore: TodoStoreProtocol`
   - 完整持久化 `TodoBoardSnapshot`（`categoryNames` 与 `items`，含 `deadline`、`remindedAt`、`isDone`、`priority`）
3. `public actor SQLiteNoteStore: NoteStoreProtocol`
   - 按 `updatedAt DESC` 加载笔记；支持 `upsert` 与 `delete`
4. `public actor SQLiteRecordingStore: RecordingStoreProtocol`
   - 按 `createdAt DESC` 加载录音；持久化 `sourceMode`、`processingStatus`、`transcript`、`relativeAudioPath` 等；`audioFileURL(for:)` 返回 `<baseDir>/<relativePath>` 并防止路径穿越（仅限 `baseDir` 内部）
   - `delete(id:)` 删除数据库记录并尽力清理对应本地音频文件
5. `public actor SQLiteClipboardStore: ClipboardStoreProtocol`
   - 置顶项优先、同组按 `createdAt DESC` 返回最近 `limit` 条
   - `save(_:maxItems:)` 自动裁剪超出 `maxItems` 的最旧未置顶条目，并清理被淘汰条目的孤儿图片文件
   - `clearAll()` 保留置顶项并清理未置顶项及其图片文件；`imageFileURL(for:)` 防止路径穿越
6. `public actor KeychainAndSettingsStore: SettingsStoreProtocol`
   - `AppSettings` 原子写入 `<baseDir>/settings.json`（绝不写入任何 API 密钥）
   - `SecretAccount`（`.asrAPIKey` / `.namingAPIKey`）默认走系统 `Security.framework` Keychain（service = `com.xtbreak.notchpanel`），同时提供可注入的 `SecretBackend` 协议（含内存假实现供单测使用，单测绝不触碰真实系统 Keychain）；补充内部 `readSecret(for account: SecretAccount) async -> String?` 供后续 B4 后端调用
   - 开机自启默认走 `SMAppService.mainApp`（仅在 `setLaunchAtLogin` 被显式调用时操作），提供可注入抽象供单测验证，单测绝不改动真实系统登录项
   - 严禁在任何日志或报错中打印 API 密钥明文

## 测试与执行约束
- **不要加载流程型技能（brainstorming / writing-plans 等），直接按本规范编码并测试。**
- 本机仅安装 Command Line Tools，无 `XCTest`：**必须使用 Swift 6 原生 `import Testing`（`@Suite("StorageTests")` / `@Test` / `#expect`）**。
- `StorageTests` 必须全部在临时目录运行并在结束时清理，覆盖：SQLite WAL 建表与重开持久性、Todo 分类名与截止时间读写、Note CRUD、Recording CRUD 与音频路径安全、Clipboard 置顶保护与超上限裁剪及孤儿图片清理、Settings JSON 持久化与 Secret 存取删（走内存 Keychain 桩）。
- **唯一允许运行的测试命令**：`swift test --filter StorageTests`（严禁擅自跑全仓测试或启动 GUI）。
