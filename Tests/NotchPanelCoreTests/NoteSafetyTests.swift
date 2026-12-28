import Foundation
import NotchPanelCore
@testable import NotchPanelUI
import Testing

private final class DelayedNamingCloudAI: CloudAIServiceProtocol, @unchecked Sendable {
    var delayNanoseconds: UInt64 = 120_000_000
    var returnedTitle = "AI 标题"
    var returnedGroup = "工作"

    func startRealtimeASR(sessionID: UUID, pcmStream: AsyncStream<RecordingPCMChunk>, config: ASRConfig) -> AsyncStream<ASREvent> {
        AsyncStream { $0.finish() }
    }

    func generateSmartMetadata(text: String, kind: SmartMetadataKind, config: NamingAPIConfig) async throws -> SmartMetadataResult {
        try await Task.sleep(nanoseconds: delayNanoseconds)
        return SmartMetadataResult(title: returnedTitle, groupName: returnedGroup)
    }

    func summarizeRecordingToNote(
        transcript: String,
        recordingTitle: String,
        prompt: SummaryPromptPreset,
        config: NamingAPIConfig
    ) async throws -> RecordingSummaryResult {
        RecordingSummaryResult(title: recordingTitle, groupName: "默认", markdownBody: transcript)
    }

    func testASRConnection(overrideKey: String?, config: ASRConfig) async -> APIConnectionTestResult {
        APIConnectionTestResult(ok: true, message: "ok")
    }

    func testNamingConnection(overrideKey: String?, config: NamingAPIConfig) async -> APIConnectionTestResult {
        APIConnectionTestResult(ok: true, message: "ok")
    }
}

@MainActor
@Suite("NoteSafetyTests")
struct NoteSafetyTests {
    private func makeStore(ai: CloudAIServiceProtocol) -> AppStore {
        let base = MockServiceContainer.makeDefault()
        let services = ServiceContainer(
            todoStore: base.todoStore,
            noteStore: base.noteStore,
            recordingStore: base.recordingStore,
            clipboardStore: base.clipboardStore,
            settingsStore: base.settingsStore,
            hotkeyService: base.hotkeyService,
            audioService: base.audioService,
            cloudAIService: ai,
            clipboardMonitor: base.clipboardMonitor,
            agentMonitor: base.agentMonitor,
            todoInboxService: base.todoInboxService,
            dataDirectoryService: base.dataDirectoryService,
            simulationDriver: base.simulationDriver,
            isMockMode: true
        )
        let store = AppStore(services: services)
        store.settings.naming.enabled = true
        store.hasNamingKey = true
        return store
    }

    @Test("P0-03 回归：AI 智能命名等待期间继续编辑正文，返回后保留最新正文并仅更新未改动的标题与分组")
    func smartNamingDoesNotOverwriteNewlyTypedContent() async throws {
        let ai = DelayedNamingCloudAI()
        let store = makeStore(ai: ai)
        let note = NoteItem(title: "新建笔记", groupName: "默认", content: "初始内容")
        store.notes = [note]
        store.selectedNoteID = note.id

        store.smartNameNote(id: note.id)
        store.updateNoteContent(id: note.id, content: "初始内容\n新增关键段落")

        for _ in 0..<60 {
            if store.notes.first(where: { $0.id == note.id })?.title == "AI 标题" {
                break
            }
            try await Task.sleep(nanoseconds: 25_000_000)
        }

        let updated = try #require(store.notes.first(where: { $0.id == note.id }))
        #expect(updated.content == "初始内容\n新增关键段落")
        #expect(updated.title == "AI 标题")
        #expect(updated.groupName == "工作")
    }

    @Test("P0-04 回归：已删除笔记不会被 updateNote 或迟到的 AI 命名回调重新插入，撤销删除也不产生重复 ID")
    func deletedNoteIsNeverResurrectedAndUndoDeduplicates() async throws {
        let ai = DelayedNamingCloudAI()
        let store = makeStore(ai: ai)
        let note = NoteItem(title: "待删除笔记", groupName: "默认", content: "正文内容")
        store.notes = [note]
        store.selectedNoteID = note.id

        store.smartNameNote(id: note.id)
        store.deleteNote(id: note.id)

        store.updateNote(note)
        #expect(store.notes.isEmpty)

        for _ in 0..<60 {
            if store.notes.first(where: { $0.id == note.id })?.title == "AI 标题" {
                break
            }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        #expect(store.notes.isEmpty)

        store.undoPendingDeletion()
        #expect(store.notes.count == 1)
        #expect(store.notes[0].id == note.id)
    }
}
