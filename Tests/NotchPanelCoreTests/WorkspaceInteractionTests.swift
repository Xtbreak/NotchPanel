import Foundation
import NotchPanelCore
import NotchPanelUI
import Testing

@Suite("WorkspaceInteractionTests")
@MainActor
struct WorkspaceInteractionTests {
    private func makeStore(settings: WorkspaceSettingsMemory = WorkspaceSettingsMemory()) -> AppStore {
        AppStore(services: ServiceContainer(
            todoStore: MockTodoStore(initial: TodoBoardSnapshot()),
            noteStore: MockNoteStore(initial: []),
            recordingStore: MockRecordingStore(initial: [], baseDirectory: URL(fileURLWithPath: "/mock")),
            clipboardStore: EmptyWorkspaceClipboard(),
            settingsStore: settings,
            hotkeyService: MockHotkeyService(),
            audioService: MockAudioRecordingService(),
            cloudAIService: MockCloudAIService(),
            clipboardMonitor: MockClipboardMonitorService(),
            agentMonitor: MockAgentMonitorService(),
            isMockMode: true
        ))
    }

    @Test("从程序坞展开时使用默认页，重复点击保留当前页")
    func dockReopenPreservesCurrentTab() {
        let coordinator = NotchPanelCoordinator(services: MockServiceContainer.makeDefault())
        let store = coordinator.store
        defer { store.shutdown() }
        store.settings.defaultTab = .notes
        coordinator.reopenWorkspace()
        #expect(store.isWorkspaceExpanded)
        #expect(store.selectedTab == .notes)
        store.selectedTab = .clipboard
        coordinator.reopenWorkspace()
        #expect(store.isWorkspaceExpanded)
        #expect(store.selectedTab == .clipboard)
    }

    @Test("API 设置保存后可重新加载，空白输入保留已有密钥")
    func apiConfigurationRoundTrip() async {
        let memory = WorkspaceSettingsMemory()
        let store = makeStore(settings: memory)
        defer { store.shutdown() }
        let asr = ASRConfig(region: .international, workspaceID: "preview")
        var naming = NamingAPIConfig(model: "preview-model")
        let saved = await store.saveAPIConfiguration(
            asr: asr, asrKeyInput: UUID().uuidString,
            naming: naming, namingKeyInput: UUID().uuidString
        )
        #expect(saved)
        #expect(!store.isSavingAPIConfiguration)
        #expect(store.settings.asr == asr)
        #expect(store.settings.naming == naming)
        #expect(store.hasASRKey && store.hasNamingKey)

        naming.model = "updated-model"
        let updated = await store.saveAPIConfiguration(
            asr: asr, asrKeyInput: "  \n", naming: naming, namingKeyInput: ""
        )
        #expect(updated)
        let writes = await memory.secretWrites
        #expect(writes == [.asrAPIKey, .namingAPIKey])

        let reopened = makeStore(settings: memory)
        defer { reopened.shutdown() }
        await reopened.bootstrap()
        #expect(reopened.settings.asr == asr)
        #expect(reopened.settings.naming == naming)
        #expect(reopened.hasASRKey && reopened.hasNamingKey)
    }

    @Test("第二项密钥写入失败时保留原配置，允许只补写失败项")
    func partialSecretFailureAndRetry() async {
        let memory = WorkspaceSettingsMemory(failOnce: .namingSecret)
        let store = makeStore(settings: memory)
        defer { store.shutdown() }
        let original = store.settings
        let asr = ASRConfig(workspaceID: "changed")
        let naming = NamingAPIConfig(model: "changed-model")
        let saved = await store.saveAPIConfiguration(
            asr: asr, asrKeyInput: UUID().uuidString,
            naming: naming, namingKeyInput: UUID().uuidString
        )
        #expect(!saved)
        #expect(!store.isSavingAPIConfiguration)
        #expect(store.hasASRKey)
        #expect(!store.hasNamingKey)
        #expect(store.settings == original)
        let unchanged = await memory.load()
        #expect(unchanged == original)
        #expect(store.transientNotice?.contains("部分密钥") == true)

        let retried = await store.saveAPIConfiguration(
            asr: asr, asrKeyInput: "", naming: naming, namingKeyInput: UUID().uuidString
        )
        #expect(retried)
        #expect(store.hasASRKey && store.hasNamingKey)
        let persisted = await memory.load()
        #expect(persisted.asr == asr)
        #expect(persisted.naming == naming)
        let writes = await memory.secretWrites
        #expect(writes == [.asrAPIKey, .namingAPIKey])
    }

    @Test("配置写入失败时返回失败，保留已保存的设置")
    func failedConfigurationDoesNotReplaceSavedValues() async {
        let memory = WorkspaceSettingsMemory(failOnce: .configuration)
        let store = makeStore(settings: memory)
        defer { store.shutdown() }
        let original = store.settings
        let saved = await store.saveAPIConfiguration(
            asr: ASRConfig(enabled: false), asrKeyInput: "",
            naming: NamingAPIConfig(model: "changed-model"), namingKeyInput: ""
        )
        #expect(!saved)
        #expect(!store.isSavingAPIConfiguration)
        #expect(store.settings == original)
        let persisted = await memory.load()
        #expect(persisted == original)
        #expect(store.transientNotice?.contains("未保存") == true)
    }

    @Test("启动录音时修改默认音源，当前选择保持不变")
    func startingRecordingKeepsSelectedSource() {
        let store = makeStore()
        defer { store.shutdown() }
        store.recordingSourceMode = .microphone
        store.isStartingRecording = true
        var next = store.settings
        next.audio.defaultSourceMode = .systemAudio
        store.saveSettings(next)
        #expect(store.recordingSourceMode == .microphone)
        #expect(store.settings.audio.defaultSourceMode == .systemAudio)
    }

    @Test("录制和暂停期间修改音源，下一条录音才应用新默认值")
    func recordingSourceChangesBetweenSessions() async throws {
        let store = makeStore()
        defer { store.shutdown() }
        store.recordingSourceMode = .dual
        await store.startRecording()
        #expect(store.isRecording)
        let firstID = store.activeRecordingSessionID
        var next = store.settings
        next.audio.defaultSourceMode = .microphone
        store.saveSettings(next)
        #expect(store.recordingSourceMode == .dual)

        await store.toggleRecordingPause()
        #expect(store.isRecordingPaused)
        next.audio.defaultSourceMode = .systemAudio
        store.saveSettings(next)
        #expect(store.recordingSourceMode == .dual)
        await store.stopRecording()
        #expect(store.recordingSourceMode == .systemAudio)
        #expect(store.selectedRecordingID == firstID)
        #expect(store.recordings.first?.sourceMode == .dual)

        await store.startRecording()
        let secondID = store.activeRecordingSessionID
        await store.stopRecording()
        #expect(firstID != secondID)
        #expect(store.selectedRecordingID == secondID)
        let saved = try await store.services.recordingStore.loadAll()
        #expect(saved.count == 2)
        #expect(saved.first(where: { $0.id == firstID })?.sourceMode == .dual)
        #expect(saved.first(where: { $0.id == secondID })?.sourceMode == .systemAudio)
    }

    @Test("无正文时禁止打开总结，缺少密钥时保留录音页和原数据")
    func summaryValidationPreservesRecording() async throws {
        let store = makeStore()
        defer { store.shutdown() }
        store.selectedTab = .recordings
        var item = RecordingItem(
            title: "讨论", relativeAudioPath: "recordings/mock.m4a",
            durationSeconds: 1, sourceMode: .dual, transcript: " \n"
        )
        store.recordings = [item]
        store.openRecordingSummarySheet(for: item.id)
        #expect(store.summarizingRecordingID == nil)
        #expect(store.transientNotice != nil)

        item.transcript = "需要整理的转写正文"
        store.recordings = [item]
        store.openRecordingSummarySheet(for: item.id)
        #expect(store.summarizingRecordingID == item.id)
        let preset = try #require(SummaryPromptPreset.builtInDefaults.first)
        let error = await store.summarizeRecordingToNote(recordingID: item.id, preset: preset)
        #expect(error?.contains("密钥") == true)
        #expect(store.summarizingRecordingID == item.id)
        #expect(store.selectedTab == .recordings)
        #expect(store.recordings == [item])
        #expect(store.notes.isEmpty)
        let persisted = try await store.services.noteStore.loadAll()
        #expect(persisted.isEmpty)
        store.closeRecordingSummarySheet()
        #expect(store.summarizingRecordingID == nil)
    }

    @Test("提醒和展开的工作台优先于悬浮卡片，关闭悬停设置立即隐藏卡片")
    func hoverYieldsToReminderAndWorkspace() {
        let store = makeStore()
        defer { store.shutdown() }
        var next = store.settings
        next.agentMonitor.hoverPopoverEnabled = true
        store.saveSettings(next)
        store.handleNotchHover(true)
        #expect(store.isHoverPopoverVisible)
        store.triggerPreviewReminder()
        #expect(store.activeReminder != nil)
        #expect(!store.isHoverPopoverVisible)
        store.handleNotchHover(true)
        #expect(!store.isHoverPopoverVisible)

        store.activeReminder = nil
        store.isWorkspaceExpanded = true
        store.handleNotchHover(true)
        #expect(!store.isHoverPopoverVisible)
        store.collapseWorkspace()
        store.handleNotchHover(true)
        #expect(store.isHoverPopoverVisible)
        next.agentMonitor.hoverPopoverEnabled = false
        store.saveSettings(next)
        #expect(!store.isHoverPopoverVisible)
        store.handleNotchHover(true)
        #expect(!store.isHoverPopoverVisible)
    }
}

private actor WorkspaceSettingsMemory: SettingsStoreProtocol {
    enum Failure: Error { case namingSecret, configuration }

    private var settings = AppSettings()
    private var failOnce: Failure?
    private(set) var secretWrites: [SecretAccount] = []

    init(failOnce: Failure? = nil) {
        self.failOnce = failOnce
    }

    func load() -> AppSettings { settings }

    func save(_ settings: AppSettings) throws {
        if failOnce == .configuration {
            failOnce = nil
            throw Failure.configuration
        }
        self.settings = settings
    }

    func saveSecret(_ value: String, for account: SecretAccount) throws {
        if account == .namingAPIKey && failOnce == .namingSecret {
            failOnce = nil
            throw Failure.namingSecret
        }
        secretWrites.append(account)
    }

    func hasSecret(for account: SecretAccount) -> Bool { secretWrites.contains(account) }
    func deleteSecret(for account: SecretAccount) { secretWrites.removeAll { $0 == account } }
    func setLaunchAtLogin(_ enabled: Bool) {}
    nonisolated func isLaunchAtLoginEnabled() -> Bool { false }
}

// 默认剪贴板模拟器会创建样例图片。这组测试只需一个空的内存数据源。
private struct EmptyWorkspaceClipboard: ClipboardStoreProtocol {
    func loadRecent(limit: Int) async throws -> [ClipboardItem] { [] }
    func save(_ item: ClipboardItem, maxItems: Int) async throws {}
    func delete(id: UUID) async throws {}
    func clearAll() async throws {}
    func imageFileURL(for relativePath: String) -> URL {
        URL(fileURLWithPath: "/mock").appendingPathComponent(relativePath)
    }
}
