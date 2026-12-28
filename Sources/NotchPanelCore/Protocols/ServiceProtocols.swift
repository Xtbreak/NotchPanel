import Foundation

public protocol TodoStoreProtocol: Sendable {
    func loadAll() async throws -> TodoBoardSnapshot
    func save(_ snapshot: TodoBoardSnapshot) async throws
    @discardableResult
    func merge(_ snapshot: TodoBoardSnapshot, replacing base: TodoBoardSnapshot) async throws -> TodoBoardSnapshot
}

public extension TodoStoreProtocol {
    // 单写者或模拟仓库的兼容实现。SQLite 会在同一事务内合并外部导入。
    @discardableResult
    func merge(_ snapshot: TodoBoardSnapshot, replacing base: TodoBoardSnapshot) async throws -> TodoBoardSnapshot {
        try await save(snapshot)
        return snapshot
    }
}

public protocol NoteStoreProtocol: Sendable {
    func loadAll() async throws -> [NoteItem]
    func upsert(_ note: NoteItem) async throws
    func delete(id: UUID) async throws
}

public protocol RecordingStoreProtocol: Sendable {
    func loadAll() async throws -> [RecordingItem]
    func upsert(_ item: RecordingItem) async throws
    func delete(id: UUID) async throws
    func audioFileURL(for relativePath: String) -> URL
}

public protocol ClipboardStoreProtocol: Sendable {
    func loadRecent(limit: Int) async throws -> [ClipboardItem]
    func save(_ item: ClipboardItem, maxItems: Int) async throws
    /// 仅修改已存在记录；不能重新插入已清理的内容，也不触发容量裁剪。
    func setPinned(_ pinned: Bool, id: UUID) async throws
    func setFavoriteNote(_ note: String?, id: UUID) async throws
    func delete(id: UUID) async throws
    func clearAll() async throws
    func clearUnpinned(through cutoff: Date) async throws
    func imageFileURL(for relativePath: String) -> URL
}

public extension ClipboardStoreProtocol {
    func setFavoriteNote(_ note: String?, id: UUID) async throws {
        throw CocoaError(.featureUnsupported)
    }

    func clearUnpinned(through cutoff: Date) async throws {
        throw CocoaError(.featureUnsupported)
    }

    // 仅支持采集的适配器不能安全地用 save 模拟原地更新。
    func setPinned(_ pinned: Bool, id: UUID) async throws {
        throw CocoaError(.featureUnsupported)
    }
}

public protocol SettingsStoreProtocol: Sendable {
    func load() async -> AppSettings
    func save(_ settings: AppSettings) async throws
    func saveSecret(_ value: String, for account: SecretAccount) async throws
    func hasSecret(for account: SecretAccount) async -> Bool
    func deleteSecret(for account: SecretAccount) async throws
    func setLaunchAtLogin(_ enabled: Bool) async throws
    func isLaunchAtLoginEnabled() -> Bool
}

public protocol HotkeyServiceProtocol: Sendable {
    var statusStream: AsyncStream<HotkeyListenerStatus> { get }
    var triggerStream: AsyncStream<HotkeyAction> { get }
    func apply(summon: HotkeyBinding?, recording: HotkeyBinding?) async
    func beginCapture(target: HotkeyAction) async -> AsyncStream<HotkeyCaptureEvent>
    func endCapture() async
    func requestAccessibilityPermission() async -> Bool
}

public protocol AudioRecordingServiceProtocol: Sendable {
    var stateStream: AsyncStream<AudioRecorderEvent> { get }
    func availableInputDevices() async -> [AudioInputDevice]
    func startRecording(mode: AudioSourceMode, inputDeviceUID: String?, enablePCMStream: Bool) async throws -> UUID
    func pauseRecording() async throws
    func resumeRecording() async throws
    func stopRecording() async throws -> CompletedRecordingFile
    func pcmStream(for sessionID: UUID) -> AsyncStream<RecordingPCMChunk>
}

public protocol CloudAIServiceProtocol: Sendable {
    func startRealtimeASR(sessionID: UUID, pcmStream: AsyncStream<RecordingPCMChunk>, config: ASRConfig) -> AsyncStream<ASREvent>
    func generateSmartMetadata(text: String, kind: SmartMetadataKind, config: NamingAPIConfig) async throws -> SmartMetadataResult
    func generateSmartMetadata(
        text: String,
        kind: SmartMetadataKind,
        existingCategories: [String],
        config: NamingAPIConfig
    ) async throws -> SmartMetadataResult
    func summarizeRecordingToNote(
        transcript: String,
        recordingTitle: String,
        prompt: SummaryPromptPreset,
        config: NamingAPIConfig
    ) async throws -> RecordingSummaryResult
    func testASRConnection(overrideKey: String?, config: ASRConfig) async -> APIConnectionTestResult
    func testNamingConnection(overrideKey: String?, config: NamingAPIConfig) async -> APIConnectionTestResult
}

public extension CloudAIServiceProtocol {
    func generateSmartMetadata(
        text: String,
        kind: SmartMetadataKind,
        existingCategories: [String],
        config: NamingAPIConfig
    ) async throws -> SmartMetadataResult {
        try await generateSmartMetadata(text: text, kind: kind, config: config)
    }
}

public protocol ClipboardMonitorServiceProtocol: Sendable {
    var newItemStream: AsyncStream<ClipboardItem> { get }
    func start(maxItems: Int) async
    func stop() async
    func pasteItem(_ item: ClipboardItem, targetAppPID: pid_t?) async throws
}

public protocol AgentMonitorServiceProtocol: Sendable {
    var snapshotStream: AsyncStream<AgentMonitorSnapshot> { get }
    var completionFlashStream: AsyncStream<AgentCompletionEvent> { get }
    func updateSettings(_ settings: AgentMonitorSettings) async
    func start() async
    func stop() async
    func refreshNow() async
    func refreshQuota(for source: AgentSource) async -> String?
}

public extension AgentMonitorServiceProtocol {
    func refreshNow() async {}
    func refreshQuota(for source: AgentSource) async -> String? { nil }
}

public protocol TodoInboxServiceProtocol: Sendable {
    var inboxDirectoryURL: URL { get }
    var importStream: AsyncStream<TodoInboxImportEvent> { get }
    func start() async
    func stop() async
    @discardableResult
    func scanNow() async -> [TodoInboxImportEvent]
}

public protocol DataDirectoryServiceProtocol: Sendable {
    var currentDirectoryURL: URL { get }
    var isCustomDirectory: Bool { get }
    func switchDirectory(to targetURL: URL, migrateExisting: Bool) async throws -> URL
    func resetToDefault(migrateExisting: Bool) async throws -> URL
}

public protocol FrontendSimulationDriver: Sendable {
    func setSimulatedQuota(_ percent: Double, contextPercent: Double) async
    func triggerSimulatedCompletion(source: AgentSource) async
    func simulateNewClipboardText(_ text: String) async
}

public struct ServiceContainer: Sendable {
    public let todoStore: any TodoStoreProtocol
    public let noteStore: any NoteStoreProtocol
    public let recordingStore: any RecordingStoreProtocol
    public let clipboardStore: any ClipboardStoreProtocol
    public let settingsStore: any SettingsStoreProtocol
    public let hotkeyService: any HotkeyServiceProtocol
    public let audioService: any AudioRecordingServiceProtocol
    public let cloudAIService: any CloudAIServiceProtocol
    public let clipboardMonitor: any ClipboardMonitorServiceProtocol
    public let agentMonitor: any AgentMonitorServiceProtocol
    public let todoInboxService: (any TodoInboxServiceProtocol)?
    public let dataDirectoryService: (any DataDirectoryServiceProtocol)?
    public let simulationDriver: (any FrontendSimulationDriver)?
    public let isMockMode: Bool

    public init(
        todoStore: any TodoStoreProtocol,
        noteStore: any NoteStoreProtocol,
        recordingStore: any RecordingStoreProtocol,
        clipboardStore: any ClipboardStoreProtocol,
        settingsStore: any SettingsStoreProtocol,
        hotkeyService: any HotkeyServiceProtocol,
        audioService: any AudioRecordingServiceProtocol,
        cloudAIService: any CloudAIServiceProtocol,
        clipboardMonitor: any ClipboardMonitorServiceProtocol,
        agentMonitor: any AgentMonitorServiceProtocol,
        todoInboxService: (any TodoInboxServiceProtocol)? = nil,
        dataDirectoryService: (any DataDirectoryServiceProtocol)? = nil,
        simulationDriver: (any FrontendSimulationDriver)? = nil,
        isMockMode: Bool = false
    ) {
        self.todoStore = todoStore
        self.noteStore = noteStore
        self.recordingStore = recordingStore
        self.clipboardStore = clipboardStore
        self.settingsStore = settingsStore
        self.hotkeyService = hotkeyService
        self.audioService = audioService
        self.cloudAIService = cloudAIService
        self.clipboardMonitor = clipboardMonitor
        self.agentMonitor = agentMonitor
        self.todoInboxService = todoInboxService
        self.dataDirectoryService = dataDirectoryService
        self.simulationDriver = simulationDriver
        self.isMockMode = isMockMode
    }
}
