import Foundation
import NotchPanelCore
@testable import NotchPanelUI
import Testing

@Suite @MainActor
struct LocalPersistenceTests {
    @Test("退出保留撤销时未过防抖期的正文，并提交另一条删除")
    func quitImmediately() async throws {
        let store = AppStore(services: MockServiceContainer.makeDefault())
        await store.bootstrap()
        defer { store.shutdown() }
        store.createNote()
        let first = try #require(store.selectedNoteID)
        store.updateNoteContent(id: first, content: "last edit")
        store.deleteNote(id: first)
        store.undoPendingDeletion()
        store.createNote()
        let second = try #require(store.selectedNoteID)
        store.deleteNote(id: second)
        #expect(await store.prepareForTermination())
        #expect(await store.prepareForTermination())
        let saved = try await store.services.noteStore.loadAll()
        #expect(saved.first(where: { $0.id == first })?.content == "last edit")
        #expect(!saved.contains { $0.id == second })
    }

    @Test("并发编辑在迁移前落盘，禁止复制期间以及待重启时再次迁移")
    func migrationBarrier() async throws {
        let store = AppStore(services: MockServiceContainer.makeDefault())
        await store.bootstrap()
        defer { store.shutdown() }
        store.createNote()
        let id = try #require(store.selectedNoteID)
        for i in 1...100 {
            store.updateNoteContent(id: id, content: String(i))
            store.addTodo(priority: .p0, text: "local \(i)")
        }
        #expect(await store.prepareDirectoryChange())
        store.updateNoteContent(id: id, content: "late")
        store.addTodo(priority: .p0, text: "late")
        let fresh = try await store.services.todoStore.loadAll()
        #expect(fresh == store.todoBoard)
        #expect(fresh.items.filter { $0.text.hasPrefix("local ") }.count == 100)
        #expect(try await store.services.noteStore.loadAll().first(where: { $0.id == id })?.content == "100")
        #expect(store.notes.first(where: { $0.id == id })?.content == "100")
        store.writes.pendingRelaunch = true
        await store.finishDirectoryChange()
        #expect(await !store.prepareDirectoryChange())
        #expect(await store.prepareForTermination())
    }

    @Test("同秒到期逐项处理，修改当前截止时间后让下一条接替")
    func simultaneousDeadlines() async throws {
        let store = AppStore(services: MockServiceContainer.makeDefault())
        await store.bootstrap()
        defer { store.shutdown() }
        let due = Date.distantPast
        for i in 1...3 { store.addTodo(priority: .p0, text: "due \(i)", deadline: due) }
        func active() async throws -> UUID {
            for _ in 0..<100 {
                if let event = store.activeReminder { return event.id }
                try await Task.sleep(for: .milliseconds(10))
            }
            return try #require(store.activeReminder?.id)
        }
        let first = try await active()
        #expect(store.todoBoard.items.filter { $0.deadline == due && $0.remindedAt != nil }.count == 1)
        store.updateTodo(id: first, text: "later", deadline: Date().addingTimeInterval(700))
        let second = try await active()
        store.snoozeActiveReminder()
        let third = try await active()
        store.completeActiveReminder()
        #expect(Set([first, second, third]).count == 3)
        #expect(await store.prepareForTermination())
        let todo = try await store.services.todoStore.loadAll()
        #expect(todo.items.first(where: { $0.id == third })?.isDone == true)
        #expect(todo.items.first(where: { $0.id == second })?.remindedAt == nil)
    }

    @Test("重复的 Fn 与键盘组合绑定在加载及保存时都不会同时触发")
    func shortcutConflicts() async throws {
        let store = AppStore(services: MockServiceContainer.makeDefault())
        var current = store.settings
        current.summonShortcut = .fnSingle
        current.recordingShortcut = .fnSingle
        try await store.services.settingsStore.save(current)
        await store.bootstrap()
        defer { store.shutdown() }
        #expect(store.settings.summonShortcut == .fnSingle && store.settings.recordingShortcut == nil)
        current.summonShortcut = .combo(keyCode: 12, modifiers: 0x100000, displayLabel: "Q")
        current.recordingShortcut = .combo(keyCode: 12, modifiers: 0x110000, displayLabel: "Other")
        store.saveSettings(current)
        #expect(store.settings.summonShortcut == .fnSingle && store.settings.recordingShortcut == nil)
    }

    @Test("排队重载不能覆盖稍后的笔记和录音编辑，停监控无需等待磁盘")
    func reloadWhileEditing() async throws {
        let app = AppStore(services: MockServiceContainer.makeDefault())
        await app.bootstrap()
        defer { app.shutdown() }
        let note = try #require(app.notes.first)
        let item = try #require(app.recordings.first)
        let gate = AsyncStream<Void>.makeStream()
        app.writes.enqueue {
            for await _ in gate.stream {}
            return true
        }
        let reloadNotes = Task { await app.reloadNotes() }
        let reloadRecordings = Task { await app.reloadRecordings() }
        try await Task.sleep(for: .milliseconds(35))
        app.updateNoteContent(id: note.id, content: "last")
        app.renameRecording(id: item.id, title: "last")
        var next = app.settings
        next.agentMonitor.enabled = false
        app.saveSettings(next)
        await app.writes.monitorUpdate?.value
        for _ in 0..<100 where !app.agentSnapshot.sessions.isEmpty {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(app.agentSnapshot.sessions.isEmpty)
        gate.continuation.finish()
        await reloadNotes.value
        await reloadRecordings.value
        #expect(await app.prepareForTermination())
        #expect(app.recordings.first(where: { $0.id == item.id })?.title == "last")
        #expect(app.notes.first(where: { $0.id == note.id })?.content == "last")
        #expect(try await app.services.recordingStore.loadAll().first(where: { $0.id == item.id })?.title == "last")
        #expect(try await app.services.noteStore.loadAll().first(where: { $0.id == note.id })?.content == "last")
    }
}
