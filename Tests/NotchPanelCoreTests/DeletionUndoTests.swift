import Foundation
import NotchPanelCore
import NotchPanelUI
import Testing

@Suite("DeletionUndoTests")
struct DeletionUndoTests {
    @MainActor
    @Test("删除笔记可临时撤销并还原到原索引，不会提前落盘删除")
    func undoNoteDeletionRestoresOriginalPosition() async throws {
        let services = MockServiceContainer.makeDefault()
        let store = AppStore(services: services)
        await store.reloadAllData()

        let initialNotes = store.notes
        try #require(initialNotes.count >= 2)
        let target = initialNotes[1]

        store.deleteNote(id: target.id)
        #expect(store.notes.count == initialNotes.count - 1)
        #expect(store.pendingDeletion != nil)
        // 撤销窗口内尚未物理删除
        let persistedDuringUndo = try await services.noteStore.loadAll()
        #expect(persistedDuringUndo.contains(where: { $0.id == target.id }))

        store.undoPendingDeletion()
        #expect(store.pendingDeletion == nil)
        #expect(store.notes.count == initialNotes.count)
        #expect(store.notes[1].id == target.id)
        #expect(store.selectedNoteID == target.id)
    }

    @MainActor
    @Test("删除录音支持临时撤销，且连续删除第二条时提交第一条")
    func undoRecordingDeletionAndCommitPreviousOnSecondDelete() async throws {
        let services = MockServiceContainer.makeDefault()
        let store = AppStore(services: services)
        await store.reloadAllData()

        let initialRecs = store.recordings
        try #require(initialRecs.count >= 2)
        let first = initialRecs[0]
        let second = initialRecs[1]

        store.deleteRecording(id: first.id)
        #expect(store.recordings.count == initialRecs.count - 1)
        #expect(store.pendingDeletion != nil)

        // 连续删除第二条：第一条立即落盘提交，第二条进入可撤销窗口
        store.deleteRecording(id: second.id)
        try await Task.sleep(for: .milliseconds(60))
        let persistedAfterSecond = try await services.recordingStore.loadAll()
        #expect(!persistedAfterSecond.contains(where: { $0.id == first.id }))
        #expect(persistedAfterSecond.contains(where: { $0.id == second.id }))

        store.undoPendingDeletion()
        #expect(store.recordings.contains(where: { $0.id == second.id }))
        #expect(store.selectedRecordingID == second.id)
    }
}
