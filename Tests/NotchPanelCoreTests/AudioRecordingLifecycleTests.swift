import Foundation
import Testing
import NotchPanelCore
@testable import NotchPanelUI

private enum RecordingFixtureError: Error { case injected, timeout }

/// 通过可控屏障稳定复现先停 A、再开始 B、最后收到 A 回包，无需音频硬件。
private actor DelayedCapture: AudioRecordingServiceProtocol {
    nonisolated let stateStream = AsyncStream<AudioRecorderEvent> { $0.finish() }
    var session: UUID?
    var delayStart = false
    var delayStop = false
    var partial = false
    var starting: CheckedContinuation<Void, Never>?
    var stopping: CheckedContinuation<Bool, Never>?

    func configure(start: Bool = false, stop: Bool = false, partial: Bool = false) {
        delayStart = start
        delayStop = stop
        self.partial = partial
    }

    func releaseStart() { starting?.resume(); starting = nil }
    func releaseStop(success: Bool) { stopping?.resume(returning: success); stopping = nil }
    var waitingToStart: Bool { starting != nil }
    var waitingToStop: Bool { stopping != nil }

    func availableInputDevices() async -> [AudioInputDevice] { [] }
    func startRecording(mode: AudioSourceMode, inputDeviceUID: String?, enablePCMStream: Bool) async throws -> UUID {
        guard session == nil else { throw RecordingFixtureError.injected }
        if delayStart {
            delayStart = false
            await withCheckedContinuation { starting = $0 }
        }
        let id = UUID()
        session = id
        return id
    }
    func pauseRecording() async throws {}
    func resumeRecording() async throws {}
    func stopRecording() async throws -> CompletedRecordingFile {
        guard let id = session else { throw RecordingFixtureError.injected }
        session = nil
        if delayStop {
            delayStop = false
            let ok = await withCheckedContinuation { stopping = $0 }
            if !ok { throw RecordingFixtureError.injected }
        }
        return CompletedRecordingFile(sessionID: id, relativeAudioPath: id.uuidString + ".m4a",
                                      durationSeconds: 1, sourceMode: .dual, isPartial: partial)
    }
    nonisolated func pcmStream(for sessionID: UUID) -> AsyncStream<RecordingPCMChunk> { AsyncStream { $0.finish() } }
}

private actor RetryRecordingStore: RecordingStoreProtocol {
    var unavailable = false
    var items: [UUID: RecordingItem] = [:]
    func setUnavailable(_ flag: Bool) { unavailable = flag }
    func loadAll() -> [RecordingItem] { Array(items.values) }
    func upsert(_ item: RecordingItem) throws {
        if unavailable { throw RecordingFixtureError.injected }
        items[item.id] = item
    }
    func delete(id: UUID) throws {
        if unavailable { throw RecordingFixtureError.injected }
        items[id] = nil
    }
    nonisolated func audioFileURL(for relativePath: String) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(relativePath)
    }
}

private actor NamingProbe: CloudAIServiceProtocol {
    var calls = 0
    var pending: CheckedContinuation<Void, Never>?
    func release() { pending?.resume(); pending = nil }
    nonisolated func startRealtimeASR(sessionID: UUID, pcmStream: AsyncStream<RecordingPCMChunk>, config: ASRConfig) -> AsyncStream<ASREvent> {
        AsyncStream { $0.finish() }
    }
    func generateSmartMetadata(text: String, kind: SmartMetadataKind, config: NamingAPIConfig) async throws -> SmartMetadataResult {
        calls += 1
        await withCheckedContinuation { pending = $0 }
        return .init(title: "自动标题", groupName: "自动分组")
    }
    func summarizeRecordingToNote(transcript: String, recordingTitle: String,
                                  prompt: SummaryPromptPreset, config: NamingAPIConfig) async throws -> RecordingSummaryResult {
        throw RecordingFixtureError.injected
    }
    func testASRConnection(overrideKey: String?, config: ASRConfig) async -> APIConnectionTestResult { .failure(.disabled) }
    func testNamingConnection(overrideKey: String?, config: NamingAPIConfig) async -> APIConnectionTestResult { .failure(.disabled) }
}

@Suite("录音隔离与本地收尾") @MainActor
struct AudioRecordingLifecycleTests {
    private func make(_ audio: DelayedCapture = DelayedCapture(),
                      store: RetryRecordingStore = RetryRecordingStore(), cloud: NamingProbe? = nil) -> AppStore {
        let mock = MockServiceContainer.makeDefault()
        let app = AppStore(services: ServiceContainer(
            todoStore: mock.todoStore, noteStore: mock.noteStore, recordingStore: store,
            clipboardStore: mock.clipboardStore, settingsStore: mock.settingsStore,
            hotkeyService: mock.hotkeyService, audioService: audio, cloudAIService: cloud ?? mock.cloudAIService,
            clipboardMonitor: mock.clipboardMonitor, agentMonitor: mock.agentMonitor, isMockMode: true
        ))
        app.settings.asr.enabled = false
        app.settings.naming.enabled = cloud != nil
        app.hasNamingKey = cloud != nil
        return app
    }

    private func until(_ condition: @MainActor () async -> Bool) async throws {
        for _ in 0..<200 {
            if await condition() { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        throw RecordingFixtureError.timeout
    }

    @Test("实时改名随原录音保存，迟到的定稿沿用名字，下一条录音不继承")
    func speakerNamesAcrossRecordings() async throws {
        let store = RetryRecordingStore()
        let app = make(store: store)
        defer { app.shutdown() }
        await app.startRecording()
        let a = try #require(app.activeRecordingSessionID)
        let gate = AsyncStream<Void>.makeStream()
        defer { gate.continuation.finish() }
        app.activeASRTasks[a] = Task { for await _ in gate.stream {} }
        let first = TranscriptSegment(text: "评审。", start: 0, end: 0.2, speakerID: "1")
        app.handleASREvent(.timedTranscript([first], interimText: "继续"), for: a)
        #expect(app.renameSpeaker(recordingID: a, speakerID: "1", name: "  小林  "))
        #expect(app.speakerName(recordingID: a, speakerID: "1") == "小林")
        await app.toggleRecordingPause()
        await app.toggleRecordingPause()
        await app.stopRecording()
        let finalizer = try #require(app.recordingJobs.finalizers[a])
        #expect(await store.items[a]?.speakerNames == ["1": "小林"])
        #expect(app.renameSpeaker(recordingID: a, speakerID: "1", name: "林老师"))
        await app.startRecording()
        let b = try #require(app.activeRecordingSessionID)
        app.handleASREvent(.timedTranscript([first], interimText: ""), for: b)
        #expect(app.speakerName(recordingID: b, speakerID: "1") == "说话人 1")
        let final = [first, .init(text: "可以。", start: 0.3, speakerID: "2"),
                     .init(text: "继续。", start: 0.5, speakerID: "1")]
        app.handleASREvent(.timedTranscript(final, interimText: ""), for: a)
        gate.continuation.finish()
        await finalizer.value
        await app.stopRecording()
        #expect(await app.finishRecordingsForExit())
        let saved = try #require(await store.items[a])
        #expect(saved.transcriptSegments == final)
        #expect(saved.transcript == "评审。可以。继续。")
        #expect(saved.transcriptForSummary == "【林老师】评审。\n【说话人 2】可以。\n【林老师】继续。")
        #expect(await store.items[b]?.speakerNames == nil)
    }

    @Test("停止后只补回时间也要保存，前一条的迟到回包不影响新录音")
    func lateTiming() async throws {
        let store = RetryRecordingStore()
        let app = make(store: store)
        await app.startRecording()
        let a = try #require(app.activeRecordingSessionID)
        let gate = AsyncStream<Void>.makeStream()
        app.activeASRTasks[a] = Task { for await _ in gate.stream {} }
        app.handleASREvent(.transcript(finalText: "原文", interimText: ""), for: a)
        await app.stopRecording()
        let finalizer = try #require(app.recordingJobs.finalizers[a])
        #expect(app.recordings.first?.transcriptSegments == nil)

        await app.startRecording()
        let b = try #require(app.activeRecordingSessionID)
        let old = [TranscriptSegment(text: "原文", start: 0.103, end: 0.5)]
        let new = [TranscriptSegment(text: "新录音", start: 0.25)]
        app.handleASREvent(.timedTranscript(new, interimText: "待确认"), for: b)
        await app.toggleRecordingPause()
        app.handleASREvent(.timedTranscript(old, interimText: ""), for: a)
        app.handleASREvent(.finished(finalText: "原文"), for: a)
        gate.continuation.finish()
        await finalizer.value
        await app.writes.drain()
        #expect(app.liveTranscriptFinal == "新录音")
        #expect(app.liveTranscriptInterim == "待确认")
        #expect(app.activeTranscriptSegments[b] == new)
        #expect(app.activeTranscriptSegments[a] == nil)
        #expect(await store.items[a]?.transcriptSegments == old)
        await app.toggleRecordingPause()
        await app.stopRecording()
        #expect(await app.finishRecordingsForExit())
        #expect(app.activeTranscriptSegments.isEmpty)
        let saved = try #require(await store.items[b])
        #expect(saved.transcript == "新录音 待确认")
        #expect(saved.transcriptSegments == new + [.init(text: " 待确认", start: nil)])
        app.handleASREvent(.timedTranscript(old, interimText: ""), for: a)
        #expect(app.activeTranscriptSegments.isEmpty)
    }

    @Test("A 延迟完成或失败均不能重置 B", arguments: [true, false])
    func delayedStop(_ success: Bool) async throws {
        let audio = DelayedCapture()
        await audio.configure(stop: true)
        let app = make(audio)
        await app.startRecording()
        let a = try #require(app.activeRecordingSessionID)
        let stop = Task { await app.stopRecording() }
        try await until { await audio.waitingToStop }
        await app.startRecording()
        let b = try #require(app.activeRecordingSessionID)
        app.handleRecorderEvent(.level(mic: 0.2, system: 0.2, mixed: 0.2, sessionID: b))
        app.handleRecorderEvent(.level(mic: 1, system: 1, mixed: 1, sessionID: a))
        #expect(app.mixedLevel == 0.2)
        await app.toggleRecordingPause()
        app.handleRecorderEvent(.started(sessionID: a, sourceMode: .microphone))
        app.handleRecorderEvent(.resumed(sessionID: a))
        app.handleRecorderEvent(.failed("模拟错误", sessionID: a))
        app.handleRecorderEvent(.failed("旧服务错误"))
        app.handleRecorderEvent(.captureInterrupted(sessionID: a))
        await audio.releaseStop(success: success)
        await stop.value
        #expect(app.activeRecordingSessionID == b)
        #expect(app.isRecording && app.isRecordingPaused)
        #expect(!app.isSavingRecording)
        app.isPreparingToExit = true
        let result = await app.finishRecordingsForExit()
        #expect(result == success)
        #expect(app.recordings.count == (success ? 2 : 1))
        #expect(app.activeTranscripts.isEmpty)
        #expect(app.recordingJobs.finishing.isEmpty)
        #expect(app.recordingJobs.finalizers.isEmpty)
    }

    @Test("退出或迁移时拒绝手动编辑，保留自动收尾", arguments: [true, false])
    func lockEdits(_ exiting: Bool) async throws {
        let app = make()
        await app.startRecording()
        let id = try #require(app.activeRecordingSessionID)
        let item = RecordingItem(title: "不变", relativeAudioPath: "test.m4a", durationSeconds: 1, sourceMode: .dual)
        app.recordings = [item]
        app.isPreparingToExit = exiting
        app.isChangingDataDirectory = !exiting
        app.renameRecording(id: item.id, title: "不应写入")
        app.assignRecordingCategory(id: item.id, category: "不应写入")
        app.deleteRecording(id: item.id)
        app.createNote(inCategory: "不应写入")
        #expect(app.addCategory("不应写入", scope: .recording) == nil)
        #expect(app.recordings == [item])
        #expect(app.notes.isEmpty)
        #expect(await app.finishRecordingsForExit())
        #expect(app.recordings.contains { $0.id == id })
        await app.startRecording()
        #expect(!app.isRecording)
    }

    @Test("退出与启动交错时等待本地封包，不允许重复录制")
    func duringStart() async throws {
        let audio = DelayedCapture()
        await audio.configure(start: true, stop: true)
        let app = make(audio)
        let start = Task { await app.startRecording() }
        try await until { await audio.waitingToStart }
        app.isPreparingToExit = true
        let exit = Task { await app.finishRecordingsForExit() }
        try await until { !app.recordingJobs.captureWaiters.isEmpty }
        await audio.releaseStart()
        await start.value
        try await until { await audio.waitingToStop }
        #expect(app.isSavingRecording)
        await app.startRecording()
        #expect(!app.isRecording)
        await audio.releaseStop(success: true)
        #expect(await exit.value)
        #expect(app.recordings.count == 1)
        #expect(!app.isSavingRecording)
        #expect(app.recordingJobs.captureWaiters.isEmpty)
    }

    @Test("写盘中断保留不完整文件并停止计时")
    func interrupted() async throws {
        let audio = DelayedCapture()
        await audio.configure(partial: true)
        let app = make(audio)
        await app.startRecording()
        let id = try #require(app.activeRecordingSessionID)
        app.handleRecorderEvent(.captureInterrupted(sessionID: id))
        try await until { !app.isRecording && !app.isSavingRecording }
        #expect(app.recordingTimerTask == nil)
        #expect(app.recordings.first?.processingStatus == .failed("仅保存部分音频"))
        #expect(await app.finishRecordingsForExit() == false)
    }

    @Test("写索引失败可见、重载保留、恢复写入后重试")
    func indexRetry() async throws {
        let store = RetryRecordingStore()
        await store.setUnavailable(true)
        let app = make(store: store)
        await app.startRecording()
        await app.stopRecording()
        let item = try #require(app.recordings.first)
        #expect(item.processingStatus == .failed("录音索引未保存"))
        #expect(app.transientNotice != nil)
        #expect(await app.finishRecordingsForExit() == false)
        await app.reloadRecordings()
        #expect(app.recordings.first == item)
        app.renameRecording(id: item.id, title: "本地标题")
        await app.writes.drain()
        await store.setUnavailable(false)
        #expect(await app.finishRecordingsForExit())
        let saved = await store.loadAll()
        #expect(saved.first?.title == "本地标题")
        #expect(saved.first?.processingStatus == .ready)
        #expect(app.recordingJobs.unsaved.isEmpty)
    }

    @Test("手动改名、删除、改分类和修改账号后旧命名回包不覆盖用户决定",
          arguments: ["rename", "delete", "group", "config"])
    func staleNaming(_ action: String) async throws {
        let cloud = NamingProbe()
        let store = RetryRecordingStore()
        let app = make(store: store, cloud: cloud)
        let item = RecordingItem(title: "原标题", relativeAudioPath: "test.m4a", durationSeconds: 1,
                                 sourceMode: .dual, transcript: "本地测试")
        app.recordings = [item]
        app.persistRecording(item)
        app.renameRecordingSmartly(id: item.id)
        let task = try #require(app.recordingJobs.naming[item.id]?.task)
        try await until { await cloud.calls == 1 }
        switch action {
        case "rename": app.renameRecording(id: item.id, title: "手动标题")
        case "delete":
            app.deleteRecording(id: item.id)
            await app.reloadRecordings()
            #expect(app.recordings.isEmpty)
            app.commitPendingDeletion()
        case "group": app.assignRecordingCategory(id: item.id, category: "保留分类")
        default: app.invalidateAITasks(asr: false)
        }
        await cloud.release()
        await task.value
        await app.writes.drain()
        let saved = await store.loadAll()
        #expect(app.recordings == saved)
        #expect(app.recordingJobs.naming.isEmpty)
        switch action {
        case "rename": #expect(saved.first?.title == "手动标题")
        case "delete": #expect(saved.isEmpty)
        case "group":
            #expect(saved.first?.title == "自动标题")
            #expect(saved.first?.groupName == "保留分类")
        default: #expect(saved.first?.title == "原标题")
        }
    }

    @Test("转写最终文本已交付但连接未结束，撤销保留最新文本，确认删除不会复活",
          arguments: ["undo", "indexFailure", "partialWithIndexFailure", "delete"])
    func deliveredTranscriptDuringDeletion(_ action: String) async throws {
        let audio = DelayedCapture()
        let store = RetryRecordingStore()
        let cloud = NamingProbe()
        let partial = action == "partialWithIndexFailure"
        let fails = action == "indexFailure" || partial
        await audio.configure(partial: partial)
        await store.setUnavailable(fails)
        let app = make(audio, store: store, cloud: cloud)
        await app.startRecording()
        let id = try #require(app.activeRecordingSessionID)
        let gate = AsyncStream<Void>.makeStream()
        app.activeASRTasks[id] = Task { for await _ in gate.stream {} }
        app.activeTranscripts[id] = "草稿"
        await app.stopRecording()
        let finalizer = try #require(app.recordingJobs.finalizers[id])
        let segments = [TranscriptSegment(text: "最终文字", start: 0.1, end: 0.9)]
        app.handleASREvent(.timedTranscript(segments, interimText: ""), for: id)
        app.deleteRecording(id: id)
        if action == "delete" {
            app.commitPendingDeletion()
        } else {
            app.undoPendingDeletion()
            #expect(app.recordings.first?.transcript == "最终文字")
        }
        gate.continuation.finish()
        await finalizer.value
        await app.writes.drain()
        if fails {
            #expect(app.recordings.first?.processingStatus == .failed("录音索引未保存"))
            #expect(await app.finishRecordingsForExit() == false)
            await store.setUnavailable(false)
        }
        #expect(await app.finishRecordingsForExit())
        let saved = await store.loadAll()
        if action == "delete" {
            #expect(saved.isEmpty)
        } else {
            #expect(saved.first?.transcript == "最终文字")
            #expect(saved.first?.transcriptSegments == segments)
            #expect(saved.first?.processingStatus == (partial ? .failed("仅保存部分音频") : .ready))
        }
        #expect(app.recordings == saved)
        #expect(await cloud.calls == 0)
        #expect(app.activeASRTasks.isEmpty)
        #expect(app.activeTranscripts.isEmpty)
        #expect(app.recordingJobs.finalizers.isEmpty)
    }

    @Test("转写等待期间禁用或切换路由后不再发旧命名，退出也不等待网络",
          arguments: ["allow", "disable", "change", "exit"])
    func delayedTranscript(_ action: String) async throws {
        let cloud = NamingProbe()
        let app = make(cloud: cloud)
        await app.startRecording()
        let id = try #require(app.activeRecordingSessionID)
        let gate = AsyncStream<Void>.makeStream()
        app.activeASRTasks[id] = Task { for await _ in gate.stream {} }
        app.activeTranscripts[id] = "当前已转写"
        await app.stopRecording()
        let task = try #require(app.recordingJobs.finalizers[id])
        app.activeTranscripts[id] = "更多已转写"
        switch action {
        case "disable": app.settings.naming.enabled = false
        case "change": app.invalidateAITasks(asr: false)
        case "exit":
            app.isPreparingToExit = true
            #expect(await app.finishRecordingsForExit())
        default: break
        }
        gate.continuation.finish()
        await task.value
        if action == "allow" {
            try await until { await cloud.calls == 1 }
            let name = app.recordingJobs.naming[id]?.task
            await cloud.release()
            await name?.value
        }
        await app.writes.drain()
        #expect(await cloud.calls == (action == "allow" ? 1 : 0))
        #expect(app.recordings.first?.transcript == "更多已转写")
        #expect(app.recordings.first?.processingStatus == .ready)
        #expect(app.activeTranscripts.isEmpty)
        #expect(app.activeASRTasks.isEmpty)
        #expect(app.recordingJobs.finalizers.isEmpty)
    }
}
