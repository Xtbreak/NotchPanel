import Foundation
import NotchPanelCore
@testable import NotchPanelBackend
import Testing
import os

private actor MemorySecrets: SecretBackend {
    private var values: [SecretAccount: String] = [:]
    func read(_ account: SecretAccount) -> String? { values[account] }
    func save(_ value: String, for account: SecretAccount) { values[account] = value }
    func delete(_ account: SecretAccount) { values[account] = nil }
}

private final class LoginSpy: LaunchAtLoginBackend {
    private let calls = OSAllocatedUnfairLock(initialState: [Bool]())
    var history: [Bool] { calls.withLock { $0 } }
    var isEnabled: Bool { history.last ?? false }
    func setEnabled(_ enabled: Bool) { calls.withLock { $0.append(enabled) } }
}

@Suite("StorageTests")
struct StorageTests {
    private func temporary(_ body: (URL) async throws -> Void) async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        try await body(root.resolvingSymlinksInPath())
    }

    @Test func schemaAndTodoReopen() async throws {
        try await temporary { root in
            let item = TodoItem(priority: .p1, text: "会议 '计划'", isDone: true,
                                deadline: Date(), remindedAt: Date())
            let board = TodoBoardSnapshot(categoryNames: [.p1: "课程\0安排"],
                                          items: [item, TodoItem(priority: .p0, text: "待办")])
            do {
                let db = try SQLiteDatabase(baseDir: root)
                let config = try await db.access { connection in
                    try ["journal_mode", "foreign_keys", "busy_timeout"].flatMap {
                        try connection.strings("PRAGMA \($0)")
                    }
                }
                #expect(config == ["wal", "1", "5000"])
                let store = SQLiteTodoStore(database: db)
                #expect(try await store.loadAll() == TodoBoardSnapshot())
                try await store.save(board)
                await #expect(throws: StorageError.self) {
                    try await store.save(TodoBoardSnapshot(items: [item, item]))
                }
            }
            let reopened = try SQLiteDatabase(baseDir: root)
            let tables = try await reopened.access {
                try $0.strings("SELECT name FROM sqlite_master WHERE type='table' ORDER BY name")
            }
            #expect(tables == ["clipboard_items", "notes", "recordings", "schema_migrations", "todo_categories", "todo_items"])
            let versions = try await reopened.access { try $0.strings("SELECT version FROM schema_migrations") }
            #expect(versions == ["1"])
            let store = SQLiteTodoStore(database: reopened)
            #expect(try await store.loadAll() == board)
            let empty = TodoBoardSnapshot(categoryNames: [:])
            try await store.save(empty)
            #expect(try await store.loadAll() == empty)
        }
    }

    @Test func notes() async throws {
        try await temporary { root in
            let store = SQLiteNoteStore(database: try SQLiteDatabase(baseDir: root))
            var a = NoteItem(title: "草稿", updatedAt: .distantPast)
            let b = NoteItem(content: "文本")
            try await store.upsert(a)
            try await store.upsert(b)
            #expect(try await store.loadAll() == [b, a])
            a.updatedAt = .distantFuture
            a.content = "编辑后的正文"
            a.isArchived = true
            try await store.upsert(a)
            #expect(try await store.loadAll() == [a, b])
            try await store.delete(id: a.id)
            #expect(try await store.loadAll() == [b])
        }
    }

    @Test func recordings() async throws {
        try await temporary { root in
            let store = SQLiteRecordingStore(database: try SQLiteDatabase(baseDir: root))
            var a = RecordingItem(title: "会议", relativeAudioPath: "audio/a.m4a", durationSeconds: 1.25,
                                  sourceMode: .dual, createdAt: .distantPast, processingStatus: .saving)
            let b = RecordingItem(title: "笔记", relativeAudioPath: "b.wav", durationSeconds: 2, sourceMode: .microphone)
            let url = store.audioFileURL(for: a.relativeAudioPath)
            #expect(url.path == root.appendingPathComponent("audio/a.m4a").path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data([1]).write(to: url)
            try await store.upsert(b)
            try await store.upsert(a)
            a.transcript = "转写"
            a.processingStatus = .failed("超时")
            try await store.upsert(a)
            #expect(try await store.loadAll() == [b, a])
            try await store.delete(id: a.id)
            #expect(!FileManager.default.fileExists(atPath: url.path))
            #expect(try await store.loadAll() == [b])
        }
    }

    @Test func traversal() async throws {
        try await temporary { root in
            let db = try SQLiteDatabase(baseDir: root.appendingPathComponent("data", isDirectory: true))
            let audio = SQLiteRecordingStore(database: db)
            let images = SQLiteClipboardStore(database: db)
            try FileManager.default.createSymbolicLink(at: db.baseDir.appendingPathComponent("link"),
                                                       withDestinationURL: root)
            for path in ["../outside", "/outside", "link/outside", "sub/../../outside", "", ".", "settings.json"] {
                #expect(audio.audioFileURL(for: path) == db.baseDir)
                #expect(images.imageFileURL(for: path) == db.baseDir)
                await #expect(throws: StorageError.self) {
                    try await images.save(ClipboardItem(kind: .image, imageRelativePath: path), maxItems: 1)
                }
            }
        }
    }

    @Test func clipboard() async throws {
        try await temporary { root in
            let store = SQLiteClipboardStore(database: try SQLiteDatabase(baseDir: root))
            let pinned = ClipboardItem(kind: .image, imageRelativePath: "keep.png", createdAt: .distantPast, isPinned: true)
            let old = ClipboardItem(kind: .image, imageRelativePath: "old.png", createdAt: .distantPast)
            let newer = ClipboardItem(kind: .image, imageRelativePath: "new.png", imagePixelWidth: 100)
            let shared = ClipboardItem(kind: .image, imageRelativePath: "keep.png", createdAt: .distantFuture)
            func exists(_ name: String) -> Bool {
                FileManager.default.fileExists(atPath: root.appendingPathComponent(name).path)
            }
            for name in ["keep.png", "old.png", "new.png"] {
                try Data([1]).write(to: store.imageFileURL(for: name))
            }
            for item in [pinned, newer, old, shared] { try await store.save(item, maxItems: 3) }
            #expect(try await store.loadRecent(limit: 3) == [pinned, shared, newer])
            #expect(try await store.loadRecent(limit: 1) == [pinned])
            #expect(!exists("old.png"))
            #expect(exists("new.png"))
            try await store.clearAll()
            #expect(!exists("new.png"))
            #expect(exists("keep.png"))
            try await store.save(ClipboardItem(kind: .text, textContent: "文字"), maxItems: 0)
            #expect(try await store.loadRecent(limit: 5) == [pinned])
            try await store.delete(id: pinned.id)
            #expect(!exists("keep.png"))
        }
    }

    @Test func settingsAndSecrets() async throws {
        try await temporary { root in
            let secrets = MemorySecrets()
            let login = LoginSpy()
            let store = KeychainAndSettingsStore(baseDir: root, secretBackend: secrets, launchAtLoginBackend: login)
            let settings = AppSettings(defaultTab: .notes, dataDirectoryPath: root.path)
            let value = UUID().uuidString
            try await store.saveSecret(value, for: .asrAPIKey)
            try await store.saveSecret(UUID().uuidString, for: .namingAPIKey)
            try await store.save(settings)
            let reopened = KeychainAndSettingsStore(baseDir: root, secretBackend: secrets, launchAtLoginBackend: login)
            #expect(await reopened.load() == settings)
            let data = try Data(contentsOf: root.appendingPathComponent("settings.json"))
            let clean = data.range(of: Data(value.utf8)) == nil
            #expect(clean)
            let matches = await reopened.readSecret(for: .asrAPIKey) == value
            #expect(matches)
            try await reopened.deleteSecret(for: .asrAPIKey)
            #expect(await !store.hasSecret(for: .asrAPIKey))
            #expect(await store.hasSecret(for: .namingAPIKey))
            #expect(login.history.isEmpty)
            try await store.setLaunchAtLogin(true)
            #expect(store.isLaunchAtLoginEnabled())
            try await store.setLaunchAtLogin(false)
            #expect(login.history == [true, false])
        }
    }
}
