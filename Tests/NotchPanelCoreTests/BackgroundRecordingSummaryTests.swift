import Foundation
import NotchPanelCore
@testable import NotchPanelUI
import Testing

/// 显式放行每次请求，即使客户端已取消，也模拟服务端晚到的回包。
private actor SummaryProbe: CloudAIServiceProtocol {
    private(set) var calls = 0
    private var pending: [Int: CheckedContinuation<Bool, Never>] = [:]

    func request(_ number: Int) async throws -> CheckedContinuation<Bool, Never> {
        let deadline = ContinuousClock.now + .seconds(3)
        while ContinuousClock.now < deadline {
            if let reply = pending.removeValue(forKey: number) { return reply }
            try await Task.sleep(for: .milliseconds(5))
        }
        throw URLError(.timedOut)
    }

    func summarizeRecordingToNote(transcript: String, recordingTitle: String,
                                  prompt: SummaryPromptPreset, config: NamingAPIConfig) async throws -> RecordingSummaryResult {
        calls += 1
        let number = calls
        let success = await withCheckedContinuation { pending[number] = $0 }
        guard success else { throw URLError(.timedOut) }
        let title = "总结 \(number)"
        return .init(title: title, groupName: prompt.name, markdownBody: "# \(title)\n\n\(transcript)")
    }

    nonisolated func startRealtimeASR(sessionID: UUID, pcmStream: AsyncStream<RecordingPCMChunk>,
                                      config: ASRConfig) -> AsyncStream<ASREvent> {
        AsyncStream { $0.finish() }
    }
    func generateSmartMetadata(text: String, kind: SmartMetadataKind, config: NamingAPIConfig) async throws -> SmartMetadataResult {
        throw URLError(.unsupportedURL)
    }
    func testASRConnection(overrideKey: String?, config: ASRConfig) async -> APIConnectionTestResult { .failure(.disabled) }
    func testNamingConnection(overrideKey: String?, config: NamingAPIConfig) async -> APIConnectionTestResult { .failure(.disabled) }
}

private actor FailFirstSummaryWrite: NoteStoreProtocol {
    private var items: [UUID: NoteItem] = [:]
    private(set) var attempts: [UUID] = []
    func loadAll() async throws -> [NoteItem] { Array(items.values) }
    func upsert(_ note: NoteItem) async throws {
        attempts.append(note.id)
        if attempts.count == 1 { throw CocoaError(.fileWriteOutOfSpace) }
        items[note.id] = note
    }
    func delete(id: UUID) async throws { items.removeValue(forKey: id) }
}

@Suite("录音后台总结") @MainActor
struct BackgroundRecordingSummaryTests {
    private let item = RecordingItem(title: "评审", relativeAudioPath: "demo.m4a", durationSeconds: 12,
                                     sourceMode: .dual, transcript: "确认下周发布")
    private let preset = SummaryPromptPreset.builtInDefaults[0]

    private func makeStore(_ cloud: SummaryProbe,
                           noteStore: any NoteStoreProtocol = MockNoteStore(initial: [])) -> AppStore {
        let mock = MockServiceContainer.makeDefault()
        let store = AppStore(services: ServiceContainer(
            todoStore: mock.todoStore, noteStore: noteStore, recordingStore: mock.recordingStore,
            clipboardStore: mock.clipboardStore, settingsStore: mock.settingsStore,
            hotkeyService: mock.hotkeyService, audioService: mock.audioService, cloudAIService: cloud,
            clipboardMonitor: mock.clipboardMonitor, agentMonitor: mock.agentMonitor, isMockMode: true
        ))
        store.settings.naming.enabled = true
        store.hasNamingKey = true
        store.recordings = [item]
        store.selectedRecordingID = item.id
        store.isWorkspaceExpanded = true
        store.selectedTab = .recordings
        store.openRecordingSummarySheet(for: item.id)
        return store
    }

    @Test("生成纪要时按说话人分组，不把未识别的尾句归给上一人，不改原始转写")
    func summaryIncludesSpeakerNames() async throws {
        let cloud = SummaryProbe()
        let store = makeStore(cloud)
        defer { store.shutdown() }
        let segments: [TranscriptSegment] = [
            .init(text: "确认", start: 0, speakerID: "1"), .init(text: "下周", start: 1, speakerID: "1"),
            .init(text: "发", start: 2, speakerID: "2"), .init(text: "布", start: nil)
        ]
        store.recordings[0].transcriptSegments = segments
        #expect(store.renameSpeaker(recordingID: item.id, speakerID: "1", name: "李工"))
        try #require(store.startBackgroundSummary(recordingID: item.id, preset: preset) == nil)
        let job = try #require(store.summaryJob)
        let reply = try await cloud.request(1)
        reply.resume(returning: true)
        #expect(await job.task.value == nil)
        #expect(store.notes.first?.content == "【李工】确认下周\n【说话人 2】发\n【说话人未确定】布")
        #expect(store.recordings.first?.transcript == item.transcript)
        #expect(store.recordings.first?.transcriptSegments == segments)
        #expect(await cloud.calls == 1)
    }

    @Test("只切换豆包说话人开关，不取消正在生成的历史录音纪要")
    func speakerSwitchKeepsSummary() async throws {
        let cloud = SummaryProbe()
        let store = makeStore(cloud)
        defer { store.shutdown() }
        store.settings.asr = ASRConfig(provider: .doubao)
        store.configuredASRAccounts.insert(.doubaoASRAPIKey)
        try #require(store.startBackgroundSummary(recordingID: item.id, preset: preset) == nil)
        let job = try #require(store.summaryJob)
        let reply = try await cloud.request(1)
        var updated = store.settings.asr
        updated.doubaoSpeakerDiarization = true
        #expect(await store.saveAPIConfiguration(asr: updated, asrKeyInput: "",
                                                 naming: store.settings.naming, namingKeyInput: ""))
        reply.resume(returning: true)
        #expect(await job.task.value == nil)
        #expect(store.notes.first?.content == item.transcript)
    }

    @Test("同步收起弹窗且只请求一次，切页编辑或收起面板不被完成回调打断", arguments: [true, false])
    func keepsUserContext(collapsed: Bool) async throws {
        let cloud = SummaryProbe()
        let store = makeStore(cloud)
        defer { store.shutdown() }
        let draft = NoteItem(title: "原笔记", content: "原文")
        store.notes = [draft]
        store.selectedNoteID = draft.id
        try #require(store.startBackgroundSummary(recordingID: item.id, preset: preset) == nil)
        let job = try #require(store.summaryJob)
        #expect(job.recordingID == item.id)
        #expect(store.summarizingRecordingID == nil)
        #expect(store.isGeneratingSummary)
        #expect(store.startBackgroundSummary(recordingID: item.id, preset: preset) != nil)
        let reply = try await cloud.request(1)
        store.selectedTab = .notes
        store.updateNoteContent(id: draft.id, content: "继续编辑")
        if collapsed { store.collapseWorkspace() }
        reply.resume(returning: true)
        #expect(await job.task.value == nil)
        #expect(!store.isGeneratingSummary)
        #expect(store.isWorkspaceExpanded == !collapsed)
        #expect(store.selectedTab == .notes)
        #expect(store.selectedNoteID == draft.id)
        #expect(await cloud.calls == 1)
        store.flushPendingNoteSaves()
        await store.writes.drain()
        let id = try #require(store.summaryNoteID(for: item.id))
        let saved = try await store.services.noteStore.loadAll()
        #expect(saved.count == 2)
        #expect(saved.first { $0.id == draft.id }?.content == "继续编辑")
        #expect(saved.first { $0.id == id }?.title == "总结 1")
        #expect(saved.first { $0.id == id }?.content == item.transcript)
    }

    @Test("删除后撤销或更换模型，旧回包不能写入笔记或清掉新任务", arguments: [true, false])
    func staleReply(delete: Bool) async throws {
        let cloud = SummaryProbe()
        let store = makeStore(cloud)
        defer { store.shutdown() }
        try #require(store.startBackgroundSummary(recordingID: item.id, preset: preset) == nil)
        let old = try #require(store.summaryJob)
        let first = try await cloud.request(1)
        if delete {
            store.deleteRecording(id: item.id)
            store.undoPendingDeletion()
        } else {
            var next = store.settings
            next.naming.model = "another-model"
            store.saveSettings(next)
        }
        #expect(!store.isGeneratingSummary)
        store.openRecordingSummarySheet(for: item.id)
        let error = store.startBackgroundSummary(recordingID: item.id, preset: preset)
        first.resume(returning: true)
        try #require(error == nil)
        let current = try #require(store.summaryJob)
        _ = await old.task.value
        #expect(store.notes.isEmpty)
        #expect(store.summaryFailure(for: item.id) == nil)
        #expect(store.isGeneratingSummary)
        #expect(store.summaryJob?.task == current.task)
        let second = try await cloud.request(2)
        second.resume(returning: true)
        #expect(await current.task.value == nil)
        let saved = try await store.services.noteStore.loadAll()
        #expect(saved.map(\.title) == ["总结 2"])
    }

    @Test("收起后仍可查看失败原因，重试成功后清除错误且不跳页")
    func retry() async throws {
        let cloud = SummaryProbe()
        let store = makeStore(cloud)
        defer { store.shutdown() }
        try #require(store.startBackgroundSummary(recordingID: item.id, preset: preset) == nil)
        let first = try #require(store.summaryJob)
        store.collapseWorkspace()
        let failure = try await cloud.request(1)
        failure.resume(returning: false)
        #expect(await first.task.value != nil)
        #expect(store.summaryFailure(for: item.id)?.isEmpty == false)
        #expect(store.notes.isEmpty)
        #expect(!store.isWorkspaceExpanded)
        #expect(!store.isGeneratingSummary)
        store.isWorkspaceExpanded = true
        store.openRecordingSummarySheet(for: item.id)
        try #require(store.startBackgroundSummary(recordingID: item.id, preset: preset) == nil)
        let retry = try #require(store.summaryJob)
        let success = try await cloud.request(2)
        success.resume(returning: true)
        #expect(await retry.task.value == nil)
        #expect(store.summaryFailure(for: item.id) == nil)
        #expect(store.notes.count == 1)
        #expect(store.selectedTab == .recordings)
        #expect(store.selectedNoteID == nil)
    }

    @Test("缺少密钥时保留样式编辑窗口，不发起请求")
    func noKey() async {
        let cloud = SummaryProbe()
        let store = makeStore(cloud)
        defer { store.shutdown() }
        store.hasNamingKey = false
        let error = store.startBackgroundSummary(recordingID: item.id, preset: preset)
        #expect(error?.contains("密钥") == true)
        #expect(store.summarizingRecordingID == item.id)
        #expect(!store.isGeneratingSummary)
        #expect(await cloud.calls == 0)
    }

    @Test("写盘失败只重存同一份笔记，不重复请求或覆盖编辑")
    func retryLocalWrite() async throws {
        let cloud = SummaryProbe()
        let disk = FailFirstSummaryWrite()
        let store = makeStore(cloud, noteStore: disk)
        defer { store.shutdown() }
        try #require(store.startBackgroundSummary(recordingID: item.id, preset: preset) == nil)
        let job = try #require(store.summaryJob)
        let result = try await cloud.request(1)
        result.resume(returning: true)
        #expect(await job.task.value != nil)
        #expect(store.summaryNeedsSave(for: item.id))
        #expect(store.summaryFailure(for: item.id) == nil)
        let noteID = try #require(store.summaryNoteID(for: item.id))
        store.updateNoteContent(id: noteID, content: "保存前的修改")
        store.retrySummarySave(for: item.id)
        store.retrySummarySave(for: item.id)
        let retry = try #require(store.summaryJob)
        #expect(await retry.task.value == nil)
        #expect(await cloud.calls == 1)
        #expect(!store.summaryNeedsSave(for: item.id))
        #expect(store.notes.map(\.id) == [noteID])
        #expect(store.noteSaveTasks[noteID] == nil)
        #expect(await disk.attempts == [noteID, noteID])
        let saved = try await disk.loadAll()
        #expect(saved.first?.content == "保存前的修改")
    }

    @Test("写盘期间修改模型，保留原笔记关联，防止重复生成")
    func modelChangedWhileWriting() async throws {
        let cloud = SummaryProbe()
        let store = makeStore(cloud, noteStore: FailFirstSummaryWrite())
        defer { store.shutdown() }
        let (barrier, release) = AsyncStream<Void>.makeStream()
        defer { release.finish() }
        store.writes.enqueue {
            for await _ in barrier {}
            return true
        }
        try #require(store.startBackgroundSummary(recordingID: item.id, preset: preset) == nil)
        let task = try #require(store.summaryJob?.task)
        let result = try await cloud.request(1)
        result.resume(returning: true)
        for _ in 0..<100 where store.summaryJob?.isSaving != true {
            try await Task.sleep(for: .milliseconds(10))
        }
        let noteID = try #require(store.summaryNoteID(for: item.id))
        var config = store.settings
        config.naming.model = "other-model"
        store.saveSettings(config)
        #expect(store.isGeneratingSummary)
        release.finish()
        #expect(await task.value != nil)
        #expect(store.summaryNoteID(for: item.id) == noteID)
        #expect(store.summaryNeedsSave(for: item.id))
        #expect(!store.isGeneratingSummary)
        #expect(await cloud.calls == 1)
    }

    @Test("退出应用后忽略仍在路上的模型回复")
    func lateResponseAfterShutdown() async throws {
        let cloud = SummaryProbe()
        let store = makeStore(cloud)
        try #require(store.startBackgroundSummary(recordingID: item.id, preset: preset) == nil)
        let task = try #require(store.summaryJob?.task)
        let result = try await cloud.request(1)
        store.shutdown()
        result.resume(returning: true)
        #expect(await task.value != nil)
        #expect(store.notes.isEmpty)
        #expect(!store.isGeneratingSummary)
        let saved = try await store.services.noteStore.loadAll()
        #expect(saved.isEmpty)
    }
}
