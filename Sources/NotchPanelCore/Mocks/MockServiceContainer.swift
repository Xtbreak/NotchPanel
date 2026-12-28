import Foundation

public final class MockHotkeyService: HotkeyServiceProtocol, @unchecked Sendable {
    private let statusContinuation: AsyncStream<HotkeyListenerStatus>.Continuation
    private let triggerContinuation: AsyncStream<HotkeyAction>.Continuation
    public let statusStream: AsyncStream<HotkeyListenerStatus>
    public let triggerStream: AsyncStream<HotkeyAction>

    private var captureContinuation: AsyncStream<HotkeyCaptureEvent>.Continuation?

    public init() {
        var sCont: AsyncStream<HotkeyListenerStatus>.Continuation!
        self.statusStream = AsyncStream { sCont = $0 }
        self.statusContinuation = sCont

        var tCont: AsyncStream<HotkeyAction>.Continuation!
        self.triggerStream = AsyncStream { tCont = $0 }
        self.triggerContinuation = tCont

        statusContinuation.yield(.listening)
    }

    public func apply(summon: HotkeyBinding?, recording: HotkeyBinding?) async {
        statusContinuation.yield(recording == nil ? .disabled : .listening)
    }

    public func beginCapture(target: HotkeyAction) async -> AsyncStream<HotkeyCaptureEvent> {
        AsyncStream { continuation in
            self.captureContinuation = continuation
        }
    }

    public func endCapture() async {
        captureContinuation?.finish()
        captureContinuation = nil
    }

    public func requestAccessibilityPermission() async -> Bool {
        statusContinuation.yield(.listening)
        return true
    }

    public func simulateTrigger(_ action: HotkeyAction) {
        triggerContinuation.yield(action)
    }
}

public actor MockAudioRecordingService: AudioRecordingServiceProtocol {
    private var activeSessionID: UUID?
    private var activeMode: AudioSourceMode = .dual
    private var isPaused: Bool = false
    private var accumulatedDuration: TimeInterval = 0
    private var segmentStartedAt: Date = Date()
    private var levelTask: Task<Void, Never>?

    private let stateCont: AsyncStream<AudioRecorderEvent>.Continuation
    public nonisolated let stateStream: AsyncStream<AudioRecorderEvent>

    public init() {
        var cont: AsyncStream<AudioRecorderEvent>.Continuation!
        self.stateStream = AsyncStream { cont = $0 }
        self.stateCont = cont
    }

    public func availableInputDevices() async -> [AudioInputDevice] {
        [
            AudioInputDevice(uid: "builtin-mic", name: "MacBook Pro 麦克风", isBuiltIn: true, isDefault: true),
            AudioInputDevice(uid: "airpods-mic", name: "AirPods Pro（避免蓝牙通话降质建议改选内置麦）", isBuiltIn: false, isDefault: false),
        ]
    }

    public func startRecording(mode: AudioSourceMode, inputDeviceUID: String?, enablePCMStream: Bool) async throws -> UUID {
        let sessionID = UUID()
        activeSessionID = sessionID
        activeMode = mode
        isPaused = false
        accumulatedDuration = 0
        segmentStartedAt = Date()
        stateCont.yield(.started(sessionID: sessionID, sourceMode: mode))
        startLevelLoop(mode: mode)
        return sessionID
    }

    public func pauseRecording() async throws {
        guard let sessionID = activeSessionID, !isPaused else { return }
        accumulatedDuration += Date().timeIntervalSince(segmentStartedAt)
        isPaused = true
        levelTask?.cancel()
        levelTask = nil
        stateCont.yield(.level(mic: 0, system: 0, mixed: 0, sessionID: sessionID))
        stateCont.yield(.paused(sessionID: sessionID))
    }

    public func resumeRecording() async throws {
        guard let sessionID = activeSessionID, isPaused else { return }
        isPaused = false
        segmentStartedAt = Date()
        stateCont.yield(.resumed(sessionID: sessionID))
        startLevelLoop(mode: activeMode)
    }

    public func stopRecording() async throws -> CompletedRecordingFile {
        levelTask?.cancel()
        levelTask = nil
        let sessionID = activeSessionID ?? UUID()
        let liveSegment = isPaused ? 0 : Date().timeIntervalSince(segmentStartedAt)
        let duration = max(1, accumulatedDuration + liveSegment)
        activeSessionID = nil
        isPaused = false
        accumulatedDuration = 0
        let completed = CompletedRecordingFile(
            sessionID: sessionID,
            relativeAudioPath: "recordings/\(sessionID.uuidString.prefix(8)).m4a",
            durationSeconds: duration,
            sourceMode: activeMode,
            createdAt: Date()
        )
        stateCont.yield(.stopped(completed))
        return completed
    }

    private func startLevelLoop(mode: AudioSourceMode) {
        guard let sessionID = activeSessionID else { return }
        levelTask?.cancel()
        levelTask = Task {
            var tick: Double = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(90))
                guard !Task.isCancelled, activeSessionID == sessionID else { return }
                tick += 0.35
                let mic = mode == .systemAudio ? Float(0) : Float(0.35 + 0.35 * abs(sin(tick)))
                let sys = mode == .microphone ? Float(0) : Float(0.4 + 0.3 * abs(cos(tick * 0.8)))
                let mixed = min(1.0, max(mic, sys))
                stateCont.yield(.level(mic: mic, system: sys, mixed: mixed, sessionID: sessionID))
            }
        }
    }

    public nonisolated func pcmStream(for sessionID: UUID) -> AsyncStream<RecordingPCMChunk> {
        AsyncStream { continuation in
            continuation.finish()
        }
    }
}

public actor MockCloudAIService: CloudAIServiceProtocol {
    public init() {}

    public nonisolated func startRealtimeASR(
        sessionID: UUID,
        pcmStream: AsyncStream<RecordingPCMChunk>,
        config: ASRConfig
    ) -> AsyncStream<ASREvent> {
        AsyncStream { continuation in
            let task = Task {
                continuation.yield(.status(.connecting))
                try? await Task.sleep(for: .milliseconds(350))
                guard !Task.isCancelled else { return }
                continuation.yield(.status(.connected))
                let chunks = [
                    "正在使用原生双音源模式录音，",
                    "电脑播放声音与麦克风各自独立采集，",
                    "音量平衡且不会触发系统自动闪避。",
                ]
                var accumulated = ""
                for piece in chunks {
                    try? await Task.sleep(for: .milliseconds(900))
                    guard !Task.isCancelled else { break }
                    continuation.yield(.transcript(finalText: accumulated, interimText: piece))
                    try? await Task.sleep(for: .milliseconds(500))
                    accumulated += piece
                    continuation.yield(.transcript(finalText: accumulated, interimText: ""))
                }
                continuation.yield(.finished(finalText: accumulated))
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    public func generateSmartMetadata(
        text: String,
        kind: SmartMetadataKind,
        config: NamingAPIConfig
    ) async throws -> SmartMetadataResult {
        try? await Task.sleep(for: .milliseconds(450))
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return SmartMetadataResult(title: kind == .recording ? "快速语音备忘" : "速记笔记", groupName: "默认")
        }
        let prefix = String(trimmed.prefix(12))
        return SmartMetadataResult(
            title: kind == .recording ? "双音源测试：\(prefix)" : "整理：\(prefix)",
            groupName: kind == .recording ? "会议录音" : "工作笔记"
        )
    }

    public func summarizeRecordingToNote(
        transcript: String,
        recordingTitle: String,
        prompt: SummaryPromptPreset,
        config: NamingAPIConfig
    ) async throws -> RecordingSummaryResult {
        try? await Task.sleep(for: .milliseconds(450))
        let excerpt = String(transcript.trimmingCharacters(in: .whitespacesAndNewlines).prefix(120))
        let title = "\(recordingTitle) · \(prompt.name)"
        let body = """
        # \(title)

        ## 核心要点

        - 摘要模板：**\(prompt.name)**
        - 原始摘录：\(excerpt.isEmpty ? "暂无转写正文" : excerpt)
        """
        return RecordingSummaryResult(title: title, groupName: prompt.name, markdownBody: body)
    }

    public func testASRConnection(overrideKey: String?, config: ASRConfig) async -> APIConnectionTestResult {
        guard config.enabled else { return .failure(.disabled) }
        try? await Task.sleep(for: .milliseconds(350))
        return .success("\(config.displayName)实时转写握手正常（模拟）")
    }

    public func testNamingConnection(overrideKey: String?, config: NamingAPIConfig) async -> APIConnectionTestResult {
        guard config.enabled else { return .failure(.disabled) }
        try? await Task.sleep(for: .milliseconds(350))
        return .success("智能命名模型响应正常（模拟）")
    }
}

public actor MockClipboardMonitorService: ClipboardMonitorServiceProtocol {
    private let itemCont: AsyncStream<ClipboardItem>.Continuation
    public nonisolated let newItemStream: AsyncStream<ClipboardItem>

    public init() {
        var cont: AsyncStream<ClipboardItem>.Continuation!
        self.newItemStream = AsyncStream { cont = $0 }
        self.itemCont = cont
    }

    public func start(maxItems: Int) async {}
    public func stop() async {}

    public func pasteItem(_ item: ClipboardItem, targetAppPID: pid_t?) async throws {
        try? await Task.sleep(for: .milliseconds(80))
    }

    public func emitSimulatedText(_ text: String) {
        let item = ClipboardItem(kind: .text, textContent: text, sourceAppName: "Mock 模拟", createdAt: Date())
        itemCont.yield(item)
    }
}

public struct MockSimulationController: FrontendSimulationDriver {
    private let agentMonitor: MockAgentMonitorService
    private let clipboardMonitor: MockClipboardMonitorService

    public init(agentMonitor: MockAgentMonitorService, clipboardMonitor: MockClipboardMonitorService) {
        self.agentMonitor = agentMonitor
        self.clipboardMonitor = clipboardMonitor
    }

    public func setSimulatedQuota(_ percent: Double, contextPercent: Double) async {
        await agentMonitor.updateSimulatedMetrics(quota: percent, context: contextPercent)
    }

    public func triggerSimulatedCompletion(source: AgentSource) async {
        await agentMonitor.triggerCompletion(source: source)
    }

    public func simulateNewClipboardText(_ text: String) async {
        await clipboardMonitor.emitSimulatedText(text)
    }
}

public actor MockTodoInboxService: TodoInboxServiceProtocol {
    public nonisolated let inboxDirectoryURL: URL
    public nonisolated let importStream: AsyncStream<TodoInboxImportEvent>
    private let continuation: AsyncStream<TodoInboxImportEvent>.Continuation

    public init(baseDir: URL = URL(fileURLWithPath: AppSettings.defaultDataDirectoryPath, isDirectory: true)) {
        self.inboxDirectoryURL = baseDir.appendingPathComponent("todo-inbox", isDirectory: true)
        var cont: AsyncStream<TodoInboxImportEvent>.Continuation!
        self.importStream = AsyncStream { cont = $0 }
        self.continuation = cont
    }

    public func start() async {}
    public func stop() async {}
    @discardableResult
    public func scanNow() async -> [TodoInboxImportEvent] { [] }
}

public actor MockDataDirectoryService: DataDirectoryServiceProtocol {
    public nonisolated let currentDirectoryURL: URL
    public nonisolated let isCustomDirectory: Bool

    public init(
        currentDirectoryURL: URL = URL(fileURLWithPath: AppSettings.defaultDataDirectoryPath, isDirectory: true),
        isCustomDirectory: Bool = false
    ) {
        self.currentDirectoryURL = currentDirectoryURL
        self.isCustomDirectory = isCustomDirectory
    }

    public func switchDirectory(to targetURL: URL, migrateExisting: Bool) async throws -> URL {
        targetURL
    }

    public func resetToDefault(migrateExisting: Bool) async throws -> URL {
        URL(fileURLWithPath: AppSettings.defaultDataDirectoryPath, isDirectory: true)
    }
}

public enum MockServiceContainer {
    public static func makeDefault() -> ServiceContainer {
        let agentMonitor = MockAgentMonitorService()
        let clipboardMonitor = MockClipboardMonitorService()
        return ServiceContainer(
            todoStore: MockTodoStore(),
            noteStore: MockNoteStore(),
            recordingStore: MockRecordingStore(),
            clipboardStore: MockClipboardStore(),
            settingsStore: MockSettingsStore(),
            hotkeyService: MockHotkeyService(),
            audioService: MockAudioRecordingService(),
            cloudAIService: MockCloudAIService(),
            clipboardMonitor: clipboardMonitor,
            agentMonitor: agentMonitor,
            todoInboxService: MockTodoInboxService(),
            dataDirectoryService: MockDataDirectoryService(),
            simulationDriver: MockSimulationController(
                agentMonitor: agentMonitor,
                clipboardMonitor: clipboardMonitor
            ),
            isMockMode: true
        )
    }
}
