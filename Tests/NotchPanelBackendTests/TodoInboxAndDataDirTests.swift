import Foundation
import NotchPanelCore
@testable import NotchPanelBackend
import Testing

@Suite struct TodoInboxAndDataDirTests {
    private let fm = FileManager.default
    private let key = "notchpanel.customDataDirectoryPath"

    private func temporaryRoot() throws -> URL {
        let url = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private struct Report: Decodable {
        let status: String
        let imported: Int
        let skipped: Int
        let warnings: [String]
    }

    private func reports(_ inbox: URL) throws -> [Report] {
        let folder = inbox.appendingPathComponent("processed")
        let names = try fm.contentsOfDirectory(atPath: folder.path)
        let receipts = names.filter { $0.hasSuffix(".report.json") }
        #expect(names.count == 2 * receipts.count)
        return try receipts.map { name in
            #expect(names.contains(String(name.dropLast(".report.json".count))))
            #expect(name.firstMatch(of: /^[0-9]{8}-[0-9]{6}-[0-9]{3}-/) != nil)
            return try JSONDecoder().decode(Report.self, from: Data(contentsOf: folder.appendingPathComponent(name)))
        }
    }

    @Test func importAndReplay() async throws {
        let root = try temporaryRoot()
        defer { try? fm.removeItem(at: root) }
        let store = SQLiteTodoStore(database: try SQLiteDatabase(baseDir: root))
        let original = TodoItem(priority: .p2, text: "保留", isDone: true)
        var board = TodoBoardSnapshot(items: [original])
        board.categoryNames[.p1] = "  Work "
        board.categoryNames[.p3] = "P0"
        try await store.save(board)
        let service = LiveTodoInboxService(baseDir: root, todoStore: store)
        let inbox = service.inboxDirectoryURL
        try fm.createDirectory(at: inbox, withIntermediateDirectories: true)
        let wrapped = Data("""
        {"todos":[{"text":"  A  ","category":"p0","id":"a.b_1:-","deadline":"2026-01-01T08:00:00+08:00"},
        {"text":"B","category":" wOrK ","deadline":"2026-01-02"},{"text":"C","category":"P2"}]}
        """.utf8)
        try wrapped.write(to: inbox.appendingPathComponent("first.json"))
        var stream = service.importStream.makeAsyncIterator()
        let today = TodoItem.defaultDeadline()
        await service.start()
        await service.start()
        await service.stop()
        let first = try await store.loadAll()
        try #require(first.items.count == 4)
        #expect(await stream.next() == TodoInboxImportEvent(importedCount: 3, skippedCount: 0, sourceFileName: "first.json"))
        #expect(first.items[0] == original)
        #expect(first.categoryNames == board.categoryNames)
        #expect(first.items.map(\.text) == ["保留", "A", "B", "C"])
        #expect(first.items.map(\.priority) == [.p2, .p0, .p1, .p2])
        #expect(first.items[1].deadline == Date(timeIntervalSince1970: 1767225600))
        #expect(first.items[2].deadline == Calendar.current.date(from: DateComponents(year: 2026, month: 1, day: 2, hour: 23, minute: 30)))
        #expect(first.items[3].deadline == today)

        try wrapped.write(to: inbox.appendingPathComponent("again.json"))
        let second = LiveTodoInboxService(baseDir: root, todoStore: store)
        let replay = await second.scanNow()
        #expect(replay.map(\.skippedCount) == [3])
        let array = Data("""
        [{"text":"修改","id":"a.b_1:-","category":"P1"},{"text":"D","category":"p3","deadline":1767225600000},
        {"text":"E","category":"P1","deadline":1767225600},{"text":"F","category":"P2","deadline":"2026-01-02T23:30:00"},
        {"text":"G","category":"P1","id":"非法 ID"},{"text":"H","category":"P0","id":"\(original.id)"}]
        """.utf8)
        try array.write(to: inbox.appendingPathComponent("array.json"))
        let result = await second.scanNow()
        #expect(result == [TodoInboxImportEvent(importedCount: 3, skippedCount: 3, sourceFileName: "array.json")])
        let final = try await store.loadAll()
        try #require(final.items.count == 7)
        #expect(Array(final.items.prefix(4)) == first.items)
        #expect(final.items[4].priority == .p3)
        #expect(final.items[4].deadline == first.items[1].deadline)
        #expect(final.items[5].deadline == first.items[1].deadline)
        #expect(final.items[6].deadline == first.items[2].deadline)
        let all = try reports(inbox)
        #expect(all.map(\.status).sorted() == ["imported", "none", "partial"])
        #expect(all.first { $0.status == "partial" }?.skipped == 3)
    }

    @Test func rejectsAndLimits() async throws {
        let root = try temporaryRoot()
        defer { try? fm.removeItem(at: root) }
        let store = SQLiteTodoStore(database: try SQLiteDatabase(baseDir: root))
        let service = LiveTodoInboxService(baseDir: root, todoStore: store)
        await service.start()
        await service.stop()
        let inbox = service.inboxDirectoryURL
        try Data("{".utf8).write(to: inbox.appendingPathComponent("broken.json"))
        try Data(repeating: 32, count: 1_048_577).write(to: inbox.appendingPathComponent("large.json"))
        let hidden = inbox.appendingPathComponent(".ignored.json")
        try Data("[]".utf8).write(to: hidden)
        try fm.createSymbolicLink(at: inbox.appendingPathComponent("link.json"), withDestinationURL: hidden)
        try fm.createDirectory(at: inbox.appendingPathComponent("folder.json"), withIntermediateDirectories: false)
        let rows = Array(repeating: ["text": String(repeating: "字", count: 121), "category": "P0"], count: 201)
        try JSONEncoder().encode(rows).write(to: inbox.appendingPathComponent("many.json"))
        let results = await service.scanNow()
        #expect(results.count == 3)
        let all = try reports(inbox)
        #expect(all.filter { $0.status == "rejected" && !$0.warnings.isEmpty }.count == 2)
        #expect(all.contains { $0.imported == 200 && $0.skipped == 1 })
        let board = try await store.loadAll()
        #expect(board.items.count == 200)
        #expect(board.items.allSatisfy { $0.text.count == 120 })
        #expect(try fm.contentsOfDirectory(atPath: inbox.path).sorted() == [".ignored.json", "folder.json", "link.json", "processed"])
    }

    @Test func pollingStopsAndRestarts() async throws {
        let root = try temporaryRoot()
        defer { try? fm.removeItem(at: root) }
        let store = SQLiteTodoStore(database: try SQLiteDatabase(baseDir: root))
        let service = LiveTodoInboxService(baseDir: root, todoStore: store, pollInterval: .milliseconds(20))
        await service.start()
        await service.start()
        let file = service.inboxDirectoryURL.appendingPathComponent("poll.json")
        try Data(#"[{"text":"A","category":"P0"}]"#.utf8).write(to: file, options: .atomic)
        for _ in 0..<100 {
            if !fm.fileExists(atPath: file.path) { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        await service.stop()
        try #require(!fm.fileExists(atPath: file.path))
        try Data(#"[{"text":"B","category":"P1"}]"#.utf8).write(to: file, options: .atomic)
        try await Task.sleep(for: .milliseconds(80))
        #expect(fm.fileExists(atPath: file.path))
        await service.start()
        await service.stop()
        let board = try await store.loadAll()
        #expect(board.items.map(\.text) == ["A", "B"])
    }

    @Test func switchAndReset() async throws {
        // 固定使用 macOS 的系统别名，避免临时目录已是物理路径时漏测 NOFOLLOW。
        let root = URL(fileURLWithPath: "/tmp", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        let suite = UUID().uuidString
        let prefs = try #require(UserDefaults(suiteName: suite))
        defer {
            prefs.removePersistentDomain(forName: suite)
            try? fm.removeItem(at: root)
        }
        let source = root.appendingPathComponent("old", isDirectory: true)
        let target = root.appendingPathComponent("new", isDirectory: true)
        let service = LiveDataDirectoryService(currentDirectoryURL: source, defaults: UserDefaults(suiteName: suite)!,
                                               defaultDirectory: source)
        let store = SQLiteTodoStore(database: try SQLiteDatabase(baseDir: source))
        let item = TodoItem(priority: .p1, text: "迁移")
        try await store.save(TodoBoardSnapshot(items: [item]))
        let settings = KeychainAndSettingsStore(baseDir: source)
        try await settings.save(AppSettings(dataDirectoryPath: "stale"))
        #expect(await settings.load().dataDirectoryPath == source.path)
        for folder in ["recordings", "clipboard-images", "todo-inbox", "NoteFiles"] {
            let dir = source.appendingPathComponent(folder)
            try fm.createDirectory(at: dir, withIntermediateDirectories: false)
            try Data(folder.utf8).write(to: dir.appendingPathComponent("sample"))
        }
        await #expect(throws: StorageError.self) {
            try await service.switchDirectory(to: source.appendingPathComponent("nested"), migrateExisting: true)
        }
        let link = root.appendingPathComponent("link", isDirectory: true)
        try fm.createSymbolicLink(at: link, withDestinationURL: source)
        prefs.set(link.path, forKey: key)
        #expect(LiveDataDirectoryService.resolveActiveDirectory(defaults: prefs).path == AppSettings.defaultDataDirectoryPath)
        await #expect(throws: StorageError.self) {
            try await service.switchDirectory(to: link, migrateExisting: false)
        }
        let nestedLink = source.appendingPathComponent("recordings/unsafe")
        try fm.createSymbolicLink(at: nestedLink, withDestinationURL: root)
        await #expect(throws: StorageError.self) {
            try await service.switchDirectory(to: target, migrateExisting: true)
        }
        #expect(prefs.string(forKey: key) == link.path)
        #expect(service.currentDirectoryURL == source)
        try fm.removeItem(at: nestedLink)
        let active = try await service.switchDirectory(to: target, migrateExisting: true)
        #expect(active.path == target.path)
        #expect(service.isCustomDirectory)
        #expect(service.currentDirectoryURL == active)
        #expect(LiveDataDirectoryService.resolveActiveDirectory(defaults: prefs) == active)
        #expect(!fm.fileExists(atPath: target.appendingPathComponent("notchpanel.db-shm").path))
        // 迁移在目标库中提交一份独立事务，不直接拷贝源库进程的 WAL。
        #expect(!fm.fileExists(atPath: target.appendingPathComponent("notchpanel.db-wal").path))
        for name in ["notchpanel.db", "settings.json",
                     "recordings/sample", "clipboard-images/sample", "todo-inbox/sample", "NoteFiles/sample"] {
            #expect(fm.fileExists(atPath: target.appendingPathComponent(name).path))
        }
        let data = try Data(contentsOf: target.appendingPathComponent("settings.json"))
        #expect(try JSONDecoder().decode(AppSettings.self, from: data).dataDirectoryPath == target.path)
        // 重启后打开目标库，新的迁移服务才以该目录作为源。
        let reopened = LiveDataDirectoryService(currentDirectoryURL: target, defaults: UserDefaults(suiteName: suite)!,
                                                defaultDirectory: source)
        let migrated = SQLiteTodoStore(database: try SQLiteDatabase(baseDir: target))
        #expect(try await migrated.loadAll().items == [item])
        let extra = TodoItem(priority: .p2, text: "迁移后新增")
        try await migrated.save(TodoBoardSnapshot(items: [item, extra]))
        #expect(try await migrated.loadAll().items == [item, extra])
        try Data("new".utf8).write(to: target.appendingPathComponent("recordings/extra"))
        try Data("different".utf8).write(to: target.appendingPathComponent("recordings/sample"))
        await #expect(throws: StorageError.self) {
            try await reopened.resetToDefault(migrateExisting: true)
        }
        #expect(reopened.currentDirectoryURL == target)
        #expect(try await migrated.loadAll().items == [item, extra])
        #expect(!fm.fileExists(atPath: source.appendingPathComponent("recordings/extra").path))
        let reset = try await reopened.resetToDefault(migrateExisting: false)
        #expect(reset.path == source.path)
        #expect(!reopened.isCustomDirectory)
        #expect(prefs.object(forKey: key) == nil)
        #expect(try Data(contentsOf: target.appendingPathComponent("recordings/extra")) == Data("new".utf8))
        #expect(try Data(contentsOf: source.appendingPathComponent("recordings/sample")) == Data("recordings".utf8))
        #expect(try await store.loadAll().items == [item])
    }
}
