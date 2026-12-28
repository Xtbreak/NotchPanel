import Foundation
import NotchPanelCore
@testable import NotchPanelBackend
import Testing

// 让手动编辑和投递准确落在读取与保存之间，无需依赖任务调度或 sleep。
private actor InterleavedTodoStore: TodoStoreProtocol {
    let source: SQLiteTodoStore
    let beforeWrite: @Sendable (SQLiteTodoStore) async throws -> Void

    init(_ source: SQLiteTodoStore, beforeWrite: @escaping @Sendable (SQLiteTodoStore) async throws -> Void) {
        self.source = source
        self.beforeWrite = beforeWrite
    }

    func loadAll() async throws -> TodoBoardSnapshot {
        let snapshot = try await source.loadAll()
        try await beforeWrite(source)
        return snapshot
    }

    func save(_ board: TodoBoardSnapshot) async throws { try await source.save(board) }
}

struct StorageReliabilityTests {
    private let fm = FileManager.default
    private func temporaryRoot() throws -> URL {
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    @Test func simultaneousEditAndSameNameDelivery() async throws {
        let root = try temporaryRoot()
        defer { try? fm.removeItem(at: root) }
        let store = SQLiteTodoStore(database: try SQLiteDatabase(baseDir: root))
        try await store.save(TodoBoardSnapshot(items: [TodoItem(priority: .p0, text: "旧")]))
        let inbox = root.appendingPathComponent("todo-inbox")
        try fm.createDirectory(at: inbox, withIntermediateDirectories: false)
        let file = inbox.appendingPathComponent("input.json")
        let first = Data(#"[{"category":"P1","text":"导入一"}]"#.utf8)
        let second = Data(#"[{"category":"P1","text":"导入二"}]"#.utf8)
        try first.write(to: file)
        let injected = InterleavedTodoStore(store) { source in
            var edited = try await source.loadAll()
            edited.items[0].text = "新"
            edited.categoryNames[.p3] = "新分类"
            edited.items.append(TodoItem(priority: .p3, text: "手写"))
            try await source.save(edited)
            try second.write(to: file, options: .atomic)
        }
        let service = LiveTodoInboxService(baseDir: root, todoStore: injected)
        #expect(await service.scanNow().first?.importedCount == 1)
        let after = try await store.loadAll()
        #expect(after.items.map(\.text) == ["新", "手写", "导入一"])
        #expect(after.categoryNames[.p3] == "新分类")
        #expect(try Data(contentsOf: file) == second)
        let archived = try fm.contentsOfDirectory(at: inbox.appendingPathComponent("processed"),
                                                  includingPropertiesForKeys: nil)
        let savedFile = try #require(archived.first { $0.lastPathComponent.hasSuffix("-input.json") })
        #expect(try Data(contentsOf: savedFile) == first)

        // 反向竞态，导入完成后才保存稍早的手动修改。
        let normal = LiveTodoInboxService(baseDir: root, todoStore: store)
        #expect(await normal.scanNow().first?.importedCount == 1)
        var edit = after
        edit.items.remove(at: 0)
        let saved = try await store.merge(edit, replacing: after)
        #expect(saved.items.map(\.text) == ["手写", "导入一", "导入二"])
        var conflict = after
        conflict.items[0].text = "不能恢复已删除的旧条目"
        let stale = conflict
        await #expect(throws: TodoMergeError.self) { try await store.merge(stale, replacing: after) }
        #expect(try await SQLiteTodoStore(database: SQLiteDatabase(baseDir: root)).loadAll() == saved)
    }

    @Test func brokenRowBlocksReplacementAndPendingFileSurvivesRestart() async throws {
        let root = try temporaryRoot()
        defer { try? fm.removeItem(at: root) }
        let db = try SQLiteDatabase(baseDir: root)
        let store = SQLiteTodoStore(database: db)
        let good = TodoItem(priority: .p0, text: "正常")
        let faulty = TodoItem(priority: .p1, text: "异常")
        try await store.save(TodoBoardSnapshot(items: [good, faulty]))
        try await db.access { try $0.execute("UPDATE todo_items SET payload='{}' WHERE position=1") }
        let service = LiveTodoInboxService(baseDir: root, todoStore: store)
        let inbox = service.inboxDirectoryURL
        try fm.createDirectory(at: inbox, withIntermediateDirectories: true)
        try Data(#"[{"category":"P1","text":"等待恢复"}]"#.utf8).write(to: inbox.appendingPathComponent("a.json"))
        #expect(await service.scanNow().isEmpty)
        await #expect(throws: DecodingError.self) { try await store.save(TodoBoardSnapshot()) }
        let keys = try await db.access { try $0.strings("SELECT id FROM todo_items ORDER BY position") }
        #expect(keys == [good.id.uuidString, faulty.id.uuidString])
        try await db.access { try $0.execute("UPDATE todo_items SET payload=? WHERE position=1", [try .json(faulty)]) }
        let restarted = LiveTodoInboxService(baseDir: root, todoStore: store)
        #expect(await restarted.scanNow().first?.importedCount == 1)
        #expect(await restarted.scanNow().isEmpty)
        #expect(try await store.loadAll().items.map(\.text) == ["正常", "异常", "等待恢复"])
    }

    @Test func pinsAboveCapacityKeepNewestUnpinned() async throws {
        let root = try temporaryRoot()
        defer { try? fm.removeItem(at: root) }
        let store = SQLiteClipboardStore(database: try SQLiteDatabase(baseDir: root))
        let pins = (0...50).map { ClipboardItem(kind: .text, textContent: String($0), isPinned: true) }
        let old = ClipboardItem(kind: .text, textContent: "旧", createdAt: .distantPast)
        let new = ClipboardItem(kind: .text, textContent: "新")
        for item in pins + [old, new] { try await store.save(item, maxItems: 50) }
        let visible = try await store.loadRecent(limit: 50)
        #expect(visible.count == 53)
        #expect(Set(visible.filter(\.isPinned).map(\.id)) == Set(pins.map(\.id)))
        #expect(visible.filter { !$0.isPinned } == [new, old])
        #expect(try await store.lookup(id: old.id) == old)
        #expect(try await store.lookup(id: new.id) == new)
        try await store.clearAll()
        #expect(try await store.lookup(id: new.id) == nil)
        #expect(try await store.loadRecent(limit: 50).count == pins.count)
    }

    @Test("收藏独立于置顶，备注不改原文，重启、清理和迁移都保留图文收藏")
    func clipboardFavoritesSurviveRetentionAndMigration() async throws {
        let root = try temporaryRoot()
        defer { try? fm.removeItem(at: root) }
        let source = root.appendingPathComponent("source")
        let target = root.appendingPathComponent("target")
        let store = SQLiteClipboardStore(database: try SQLiteDatabase(baseDir: source))
        var image = ClipboardItem(kind: .image, imageRelativePath: "clipboard-images/a.png", createdAt: .distantPast)
        let url = store.imageFileURL(for: "clipboard-images/a.png")
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let bytes = Data([2, 4, 8])
        try bytes.write(to: url)
        try await store.save(image, maxItems: 1)
        try await store.setFavoriteNote("", id: image.id)
        try await store.setPinned(true, id: image.id)
        try await store.setFavoriteNote("设计参考📐", id: image.id)
        try await store.setPinned(false, id: image.id)
        image.favoriteNote = "设计参考📐"
        var text = ClipboardItem(kind: .text, textContent: "原始\n内容", createdAt: .init(timeIntervalSince1970: 10),
                                 isPinned: true, favoriteNote: "备注")
        try await store.save(text, maxItems: 1)
        try await store.setFavoriteNote(nil, id: text.id)
        text.favoriteNote = nil
        #expect(try await store.lookup(id: text.id) == text)
        let latest = ClipboardItem(kind: .text, textContent: "最新", createdAt: .init(timeIntervalSince1970: 30))
        let older = ClipboardItem(kind: .text, textContent: "旧", createdAt: .init(timeIntervalSince1970: 20))
        try await store.save(older, maxItems: 1)
        try await store.save(latest, maxItems: 1)
        #expect(try await store.lookup(id: older.id) == nil)
        let reopened = SQLiteClipboardStore(database: try SQLiteDatabase(baseDir: source))
        #expect(try await reopened.loadRecent(limit: 1) == [text, latest, image])
        #expect(try await reopened.loadRecent(limit: 0) == [text, image])
        try await reopened.clearUnpinned(through: .distantFuture)
        #expect(try await reopened.loadRecent(limit: 10) == [text, image])
        let directory = LiveDataDirectoryService(currentDirectoryURL: source, defaults: EphemeralPreferences())
        _ = try await directory.switchDirectory(to: target, migrateExisting: true)
        let moved = SQLiteClipboardStore(database: try SQLiteDatabase(baseDir: target))
        #expect(try await moved.loadRecent(limit: 10) == [text, image])
        try await moved.clearAll()
        let movedURL = moved.imageFileURL(for: "clipboard-images/a.png")
        #expect(try Data(contentsOf: movedURL) == bytes)
        try await moved.setFavoriteNote(nil, id: image.id)
        #expect(try Data(contentsOf: movedURL) == bytes)
        try await moved.clearAll()
        #expect(!fm.fileExists(atPath: movedURL.path))
        await #expect(throws: StorageError.self) { try await moved.setFavoriteNote("迟到编辑", id: image.id) }
        #expect(try await moved.loadRecent(limit: 10) == [text])
    }

    @Test func unpinAndRepinAtCapacityKeepMediaAndNeverRestoreDeletedRow() async throws {
        let root = try temporaryRoot()
        defer { try? fm.removeItem(at: root) }
        let store: any ClipboardStoreProtocol = SQLiteClipboardStore(database: try SQLiteDatabase(baseDir: root))
        let image = ClipboardItem(kind: .image, imageRelativePath: "old.png", createdAt: .distantPast, isPinned: true)
        let file = root.appendingPathComponent("old.png")
        let bytes = Data([1, 2, 3])
        try bytes.write(to: file)
        try await store.save(image, maxItems: 100)
        for i in 0..<50 {
            try await store.save(ClipboardItem(kind: .text, textContent: String(i), isPinned: true), maxItems: 100)
        }
        let latest = ClipboardItem(kind: .text, textContent: "新复制")
        try await store.save(latest, maxItems: 50)
        try await store.setPinned(false, id: image.id)
        let reopened = SQLiteClipboardStore(database: try SQLiteDatabase(baseDir: root))
        let unpinned = try await reopened.loadRecent(limit: 50)
        #expect(unpinned.count == 52)
        #expect(unpinned.filter { !$0.isPinned }.map(\.id) == [latest.id, image.id])
        #expect(try Data(contentsOf: file) == bytes)
        try await store.setPinned(true, id: image.id)
        #expect(try await reopened.lookup(id: image.id) == image)
        #expect(try Data(contentsOf: file) == bytes)
        try await store.delete(id: image.id)
        await #expect(throws: StorageError.self) { try await store.setPinned(true, id: image.id) }
        #expect(try await reopened.lookup(id: image.id) == nil)
        #expect(!fm.fileExists(atPath: file.path))
    }

    @Test func repeatedMigrationCopiesActualOpenLibrary() async throws {
        let root = try temporaryRoot()
        defer { try? fm.removeItem(at: root) }
        let active = root.appendingPathComponent("active", isDirectory: true)
        let selection = root.appendingPathComponent("selection", isDirectory: true)
        let final = root.appendingPathComponent("final", isDirectory: true)
        let store = SQLiteNoteStore(database: try SQLiteDatabase(baseDir: active))
        let service = LiveDataDirectoryService(currentDirectoryURL: active, defaults: EphemeralPreferences())
        let first = NoteItem(title: "已经存在", updatedAt: .distantPast)
        try await store.upsert(first)
        _ = try await service.switchDirectory(to: selection, migrateExisting: true)
        let second = NoteItem(title: "重启前新增")
        try await store.upsert(second)
        _ = try await service.switchDirectory(to: final, migrateExisting: true)
        let result = SQLiteNoteStore(database: try SQLiteDatabase(baseDir: final))
        #expect(try await result.loadAll() == [second, first])
        let previous = SQLiteNoteStore(database: try SQLiteDatabase(baseDir: selection))
        #expect(try await previous.loadAll() == [first])
    }

    @Test(arguments: [false, true])
    func cannotSelectSameColumnsWithoutRequiredPrimaryKey(migrate: Bool) async throws {
        let root = try temporaryRoot()
        defer { try? fm.removeItem(at: root) }
        let active = root.appendingPathComponent("active", isDirectory: true)
        let target = root.appendingPathComponent("target", isDirectory: true)
        let store = SQLiteNoteStore(database: try SQLiteDatabase(baseDir: active))
        let first = NoteItem(title: "原记录")
        try await store.upsert(first)
        let db = try SQLiteDatabase(baseDir: target)
        try await db.access {
            try $0.execute("DROP TABLE notes")
            try $0.execute("CREATE TABLE notes(id TEXT,updatedAt REAL NOT NULL,payload TEXT NOT NULL)")
        }
        let service = LiveDataDirectoryService(currentDirectoryURL: active, defaults: EphemeralPreferences())
        await #expect(throws: StorageError.self) { try await service.switchDirectory(to: target, migrateExisting: migrate) }
        #expect(service.currentDirectoryURL == active)
        #expect(try await store.loadAll() == [first])
        #expect(try await SQLiteNoteStore(database: db).loadAll().isEmpty)
    }

    @Test func migrateOpenEmptyLibraryAndRoundTripEqualLibrary() async throws {
        let root = try temporaryRoot()
        defer { try? fm.removeItem(at: root) }
        let source = root.appendingPathComponent("source", isDirectory: true)
        let target = root.appendingPathComponent("target", isDirectory: true)
        let original = try SQLiteDatabase(baseDir: source)
        let destination = try SQLiteDatabase(baseDir: target)
        let service = LiveDataDirectoryService(currentDirectoryURL: source, defaults: EphemeralPreferences(),
                                               defaultDirectory: source)
        let notes = SQLiteNoteStore(database: original)
        let note = NoteItem(title: "保留", content: "原记录")
        try await notes.upsert(note)
        let media = "recordings/sample.wav"
        try fm.createDirectory(at: source.appendingPathComponent("recordings"), withIntermediateDirectories: false)
        try Data([7]).write(to: source.appendingPathComponent(media))
        let item = RecordingItem(title: "测试", relativeAudioPath: media, durationSeconds: 1, sourceMode: .microphone)
        try await SQLiteRecordingStore(database: original).upsert(item)
        let unrelated = target.appendingPathComponent("unrelated")
        try Data([99]).write(to: unrelated)
        _ = try await service.switchDirectory(to: target, migrateExisting: true)
        #expect(try await SQLiteNoteStore(database: destination).loadAll() == [note])
        #expect(try await SQLiteRecordingStore(database: destination).loadAll() == [item])
        #expect(try Data(contentsOf: target.appendingPathComponent(media)) == Data([7]))
        let reopened = LiveDataDirectoryService(currentDirectoryURL: target, defaults: EphemeralPreferences(),
                                                defaultDirectory: source)
        _ = try await reopened.resetToDefault(migrateExisting: true)
        #expect(try await notes.loadAll() == [note])
        #expect(try Data(contentsOf: unrelated) == Data([99]))
        #expect(!fm.fileExists(atPath: source.appendingPathComponent("unrelated").path))
    }

    @Test func failedMigrationRollsBackMediaAndData() async throws {
        let root = try temporaryRoot()
        defer { try? fm.removeItem(at: root) }
        let source = root.appendingPathComponent("source", isDirectory: true)
        let target = root.appendingPathComponent("target", isDirectory: true)
        let from = SQLiteTodoStore(database: try SQLiteDatabase(baseDir: source))
        let to = SQLiteTodoStore(database: try SQLiteDatabase(baseDir: target))
        let board = TodoBoardSnapshot(items: [TodoItem(priority: .p1, text: "源数据")])
        try await from.save(board)
        let service = LiveDataDirectoryService(currentDirectoryURL: source, defaults: EphemeralPreferences())
        for base in [source, target] {
            try fm.createDirectory(at: base.appendingPathComponent("clipboard-images"), withIntermediateDirectories: false)
        }
        let path = "clipboard-images/same.png"
        try Data([7]).write(to: source.appendingPathComponent(path))
        try Data([9]).write(to: target.appendingPathComponent(path))
        try fm.createDirectory(at: source.appendingPathComponent("recordings"), withIntermediateDirectories: false)
        try Data([99]).write(to: source.appendingPathComponent("recordings/sample"))
        await #expect(throws: StorageError.self) { try await service.switchDirectory(to: target, migrateExisting: true) }
        #expect(try await to.loadAll().items.isEmpty)
        #expect(try await from.loadAll() == board)
        #expect(try Data(contentsOf: target.appendingPathComponent(path)) == Data([9]))
        #expect(!fm.fileExists(atPath: target.appendingPathComponent("recordings").path))
        #expect(service.currentDirectoryURL == source)
    }

    @Test func invalidMediaOrMismatchedKeyCannotBecomeActive() async throws {
        let root = try temporaryRoot()
        defer { try? fm.removeItem(at: root) }
        let source = root.appendingPathComponent("source", isDirectory: true)
        let target = root.appendingPathComponent("target", isDirectory: true)
        let db = try SQLiteDatabase(baseDir: source)
        let service = LiveDataDirectoryService(currentDirectoryURL: source, defaults: EphemeralPreferences())
        let path = "legacy/images/sample.png"
        let store = SQLiteClipboardStore(database: db)
        let item = ClipboardItem(kind: .image, imageRelativePath: path, isPinned: true)
        try await store.save(item, maxItems: 50)
        await #expect(throws: StorageError.self) { try await service.switchDirectory(to: target, migrateExisting: true) }
        #expect(!fm.fileExists(atPath: target.appendingPathComponent("notchpanel.db").path))
        let file = source.appendingPathComponent(path)
        try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data([17]).write(to: file)
        _ = try await service.switchDirectory(to: target, migrateExisting: true)
        #expect(try Data(contentsOf: target.appendingPathComponent(path)) == Data([17]))
        try await db.access { try $0.execute("UPDATE clipboard_items SET id='wrong'") }
        await #expect(throws: StorageError.self) { try await service.switchDirectory(to: source, migrateExisting: false) }
        #expect(service.currentDirectoryURL.path == target.path)
    }

    @Test func divergentSettingsDoNotReplaceEitherConfiguration() async throws {
        let root = try temporaryRoot()
        defer { try? fm.removeItem(at: root) }
        let source = root.appendingPathComponent("source", isDirectory: true)
        let target = root.appendingPathComponent("target", isDirectory: true)
        let service = LiveDataDirectoryService(currentDirectoryURL: source, defaults: EphemeralPreferences())
        func writeSettings(_ url: URL, limit: Int) throws -> Data {
            try fm.createDirectory(at: url, withIntermediateDirectories: true)
            var settings = AppSettings(dataDirectoryPath: url.path)
            settings.clipboard.maxItems = limit
            let encoded = try JSONEncoder().encode(settings)
            try encoded.write(to: url.appendingPathComponent("settings.json"))
            return encoded
        }
        let original = try writeSettings(source, limit: 50)
        let previous = try writeSettings(target, limit: 100)
        await #expect(throws: StorageError.self) { try await service.switchDirectory(to: target, migrateExisting: true) }
        #expect(try Data(contentsOf: target.appendingPathComponent("settings.json")) == previous)
        #expect(try Data(contentsOf: source.appendingPathComponent("settings.json")) == original)
        #expect(service.currentDirectoryURL == source)
    }

    @Test(arguments: [false, true])
    func refuseInvalidTarget(migrate: Bool) async throws {
        let root = try temporaryRoot()
        defer { try? fm.removeItem(at: root) }
        let source = root.appendingPathComponent("source", isDirectory: true)
        let target = root.appendingPathComponent("target", isDirectory: true)
        let store = SQLiteTodoStore(database: try SQLiteDatabase(baseDir: source))
        let board = TodoBoardSnapshot(items: [TodoItem(priority: .p1, text: "保留")])
        try await store.save(board)
        let service = LiveDataDirectoryService(currentDirectoryURL: source, defaults: EphemeralPreferences())
        try fm.createDirectory(at: target, withIntermediateDirectories: false)
        let broken = target.appendingPathComponent("notchpanel.db")
        let bytes = Data("invalid SQLite".utf8)
        try bytes.write(to: broken)
        await #expect(throws: StorageError.self) { try await service.switchDirectory(to: target, migrateExisting: migrate) }
        #expect(try await store.loadAll() == board)
        #expect(try Data(contentsOf: broken) == bytes)
        #expect(service.currentDirectoryURL == source)
    }
}

private final class EphemeralPreferences: UserDefaults, @unchecked Sendable {
    private var ephemeral: [String: String] = [:]
    override func set(_ value: Any?, forKey key: String) { ephemeral[key] = value as? String }
    override func removeObject(forKey key: String) { ephemeral[key] = nil }
    override func string(forKey key: String) -> String? { ephemeral[key] }
}
