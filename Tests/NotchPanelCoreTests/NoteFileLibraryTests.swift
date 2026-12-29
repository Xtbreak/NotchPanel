import Foundation
import NotchPanelCore
@testable import NotchPanelUI
import Testing

@MainActor
struct NoteFileLibraryTests {
    private func root() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        return root.resolvingSymlinksInPath()
    }

    private func library(_ root: URL, notes: [NoteItem]) -> AppStore {
        let store = AppStore(services: MockServiceContainer.makeDefault())
        store.noteFiles = NoteFileSession(root: root)
        store.notes = notes
        store.selectedNoteID = notes.first?.id
        store.startNoteFiles()
        return store
    }

    private func waitFor(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(6)
        while !condition(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(25)) }
        try #require(condition())
    }

    @Test("旧笔记完整落成普通 md，重启保持同路径，标题改名避开同名项")
    func backfillAndRename() async throws {
        let dir = try root()
        defer { try? FileManager.default.removeItem(at: dir) }
        let item = NoteItem(title: "迭代", content: "# 结果\n|事项|时间|\n|---|---|\n|验收|周二|")
        let other = NoteItem(title: "迭代", content: item.content)
        let first = library(dir, notes: [item, other])
        await first.writes.drain()
        let a = try #require(first.noteFiles?.urls[item.id])
        let b = try #require(first.noteFiles?.urls[other.id])
        #expect(a != b)
        #expect(a.lastPathComponent == "迭代.md")
        #expect(b.lastPathComponent == "迭代 (2).md")
        #expect(try Data(contentsOf: a) == Data(item.content.utf8))
        first.shutdown()
        let second = library(dir, notes: [other, item])
        defer { second.shutdown() }
        await second.writes.drain()
        #expect(second.noteFiles?.urls[item.id] == a)
        #expect(second.noteFiles?.urls[other.id] == b)
        let existing = a.deletingLastPathComponent().appendingPathComponent("计划.md")
        try Data("保留".utf8).write(to: existing)
        second.updateNoteTitle(id: item.id, title: "计划")
        second.updateNoteContent(id: item.id, content: "已修改")
        let next = try #require(await second.noteURLForFinder(id: item.id))
        #expect(next.lastPathComponent == "计划 (2).md")
        #expect(try String(contentsOf: next, encoding: .utf8) == "已修改")
        #expect(!FileManager.default.fileExists(atPath: a.path))
        #expect(try String(contentsOf: existing, encoding: .utf8) == "保留")
        #expect(try String(contentsOf: b, encoding: .utf8) == item.content)
    }

    @Test("编辑自动保存、换页和退出冲刷待写正文，不依赖打开访达")
    func autosave() async throws {
        let dir = try root()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = library(dir, notes: [])
        defer { store.shutdown() }
        store.createNote()
        let id = try #require(store.selectedNoteID)
        store.updateNoteContent(id: id, content: "自动保存")
        try await waitFor { store.noteFiles?.urls[id] != nil }
        await store.writes.drain()
        let file = try #require(store.noteFiles?.urls[id])
        #expect(try String(contentsOf: file, encoding: .utf8) == "自动保存")
        store.updateNoteContent(id: id, content: "切换前")
        store.createNote()
        await store.writes.drain()
        #expect(try String(contentsOf: file, encoding: .utf8) == "切换前")
        store.updateNoteContent(id: id, content: "退出前📝")
        #expect(await store.prepareForTermination())
        #expect(try String(contentsOf: file, encoding: .utf8) == "退出前📝")
    }

    @Test("文件的外部编辑自动回到原笔记，保留 id、分组和标题")
    func externalChanges() async throws {
        let dir = try root()
        defer { try? FileManager.default.removeItem(at: dir) }
        let item = NoteItem(title: "回归", groupName: "会议", content: "版本 A")
        let store = library(dir, notes: [item])
        defer { store.shutdown() }
        await store.writes.drain()
        let url = try #require(store.noteFiles?.urls[item.id])
        for body in ["版本 B", "版本 C"] {
            try Data(body.utf8).write(to: url, options: .atomic)
            try await waitFor { store.notes.first?.content == body }
            await store.writes.drain()
            let saved = try await store.services.noteStore.loadAll().first { $0.id == item.id }
            #expect(saved?.content == body)
            #expect(saved?.title == item.title && saved?.groupName == item.groupName)
            #expect(store.noteFiles?.urls[item.id] == url)
        }
    }

    @Test("两边都改过时保留两版，不用旧写入覆盖外部修改")
    func conflict() async throws {
        let dir = try root()
        defer { try? FileManager.default.removeItem(at: dir) }
        var note = NoteItem(title: "回归", content: "版本 A")
        let io = NoteFileIO()
        let original = try await io.synchronize(note, root: dir)
        try Data("外部版本".utf8).write(to: original.url, options: .atomic)
        note.content = "面板版本"
        let conflict = try await io.synchronize(note, root: dir)
        #expect(conflict.keptBoth && conflict.url != original.url)
        #expect(try String(contentsOf: original.url, encoding: .utf8) == "外部版本")
        #expect(try String(contentsOf: conflict.url, encoding: .utf8) == "面板版本")
        #expect(try await io.synchronize(note, root: dir).url == conflict.url)
    }

    @Test("撤销删除仍指向同一个文件，数据库删除后也不动外部改过的版本")
    func deletion() async throws {
        let dir = try root()
        defer { try? FileManager.default.removeItem(at: dir) }
        let note = NoteItem(title: "保留", content: "原文")
        let store = library(dir, notes: [note])
        defer { store.shutdown() }
        await store.writes.drain()
        let url = try #require(store.noteFiles?.urls[note.id])
        store.deleteNote(id: note.id)
        store.undoPendingDeletion()
        await store.writes.drain()
        #expect(store.noteFiles?.urls[note.id] == url)
        store.deleteNote(id: note.id)
        try Data("外部修改".utf8).write(to: url)
        store.commitPendingDeletion()
        await store.writes.drain()
        #expect(try String(contentsOf: url, encoding: .utf8) == "外部修改")
        #expect(store.noteFiles?.urls[note.id] == nil)
    }

    @Test("原文件移走后仍保留所有权，新建同名笔记不能接管，重启后顺序无关")
    func reservedNames() async throws {
        let dir = try root()
        defer { try? FileManager.default.removeItem(at: dir) }
        let original = NoteItem(title: "里程碑", content: "甲")
        let io = NoteFileIO()
        let a = try await io.synchronize(original, root: dir)
        let moved = dir.appendingPathComponent("移走.md")
        try FileManager.default.moveItem(at: a.url, to: moved)
        #expect(await io.modified([original.id: a.url]) == [original.id])
        let reopened = NoteFileIO()
        let b = try await reopened.synchronize(NoteItem(title: original.title, content: "乙"), root: dir)
        #expect(a.url != b.url)
        let restored = try await reopened.synchronize(original, root: dir)
        #expect(restored.url == a.url)
        #expect(try String(contentsOf: restored.url, encoding: .utf8) == "甲")
        #expect(try String(contentsOf: b.url, encoding: .utf8) == "乙")
        #expect(try String(contentsOf: moved, encoding: .utf8) == "甲")
    }

    @Test("在访达中同目录改名后继续维护原文件")
    func finderRename() async throws {
        let dir = try root()
        defer { try? FileManager.default.removeItem(at: dir) }
        var note = NoteItem(title: "原名", content: "原文")
        let io = NoteFileIO()
        let first = try await io.synchronize(note, root: dir)
        let moved = first.url.deletingLastPathComponent().appendingPathComponent("新名.md")
        try FileManager.default.moveItem(at: first.url, to: moved)
        note.content = "更新"
        let updated = try await io.synchronize(note, root: dir)
        #expect(updated.url == moved)
        #expect(try String(contentsOf: moved, encoding: .utf8) == "更新")
        #expect(!FileManager.default.fileExists(atPath: first.url.path))
    }
}
