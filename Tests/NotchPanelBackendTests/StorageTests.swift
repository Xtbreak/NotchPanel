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
            a.transcriptSegments = [.init(text: "转", start: 0.08, end: 0.65), .init(text: "写", start: 0.74)]
            a.processingStatus = .failed("超时")
            try await store.upsert(a)
            #expect(try await store.loadAll() == [b, a])
            let reopened = SQLiteRecordingStore(database: try SQLiteDatabase(baseDir: root))
            #expect(try await reopened.loadAll() == [b, a])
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
            for item in [pinned, newer, old, shared] { try await store.save(item, maxItems: 2) }
            #expect(try await store.loadRecent(limit: 2) == [pinned, shared, newer])
            #expect(try await store.loadRecent(limit: 1) == [pinned, shared])
            #expect(try await store.loadRecent(limit: 0) == [pinned])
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

    @Test func dockVisibilitySurvivesRestart() async throws {
        try await temporary { root in
            let login = LoginSpy()
            func reopen() -> KeychainAndSettingsStore {
                KeychainAndSettingsStore(baseDir: root, secretBackend: MemorySecrets(), launchAtLoginBackend: login)
            }
            #expect(await reopen().load().showInDock == false)
            let legacy = Data(#"{"defaultTab":"notes"}"#.utf8)
            try legacy.write(to: root.appendingPathComponent("settings.json"))
            var settings = await reopen().load()
            #expect(!settings.showInDock)
            #expect(settings.defaultTab == .notes)
            for show in [true, false] {
                settings.showInDock = show
                try await reopen().save(settings)
                #expect(await reopen().load() == settings)
            }
            #expect(login.history.isEmpty)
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

final class KeychainSpy: KeychainIO {
    struct State {
        var items: [String: (data: Data, comment: String)] = [:]
        var attributeReads: [String] = []
        var dataReads: [String] = []
        var rejectWrites = false
    }

    private let state = OSAllocatedUnfairLock(initialState: State())
    var snapshot: State { state.withLock { $0 } }

    init(legacy: [SecretAccount: String] = [:], rejectWrites: Bool = false) {
        state.withLock { storage in
            storage.rejectWrites = rejectWrites
            for (account, value) in legacy {
                storage.items[account.rawValue] = (Data(value.utf8), "")
            }
        }
    }

    func readAttributes(_ name: String) -> String? {
        state.withLock {
            $0.attributeReads.append(name)
            return $0.items[name]?.comment
        }
    }

    func readData(_ name: String) -> Data? {
        state.withLock {
            $0.dataReads.append(name)
            return $0.items[name]?.data
        }
    }

    func write(_ name: String, data: Data, comment: String) throws {
        try state.withLock {
            if $0.rejectWrites { throw StorageError.keychain }
            $0.items[name] = (data, comment)
        }
    }

    func delete(_ name: String) {
        state.withLock { $0.items[name] = nil }
    }
}

extension StorageTests {
    private var bundleName: String { "notchpanel.secrets.bundle" }

    private func settings(_ io: KeychainSpy) -> KeychainAndSettingsStore {
        KeychainAndSettingsStore(baseDir: FileManager.default.temporaryDirectory,
                                 secretBackend: SystemKeychain(io: io), launchAtLoginBackend: LoginSpy())
    }

    @Test func bundleMetadataAndColdReadCache() async throws {
        let io = KeychainSpy()
        let writer = settings(io)
        let asr = UUID().uuidString
        let naming = UUID().uuidString
        try await writer.saveSecret(asr, for: .asrAPIKey)
        try await writer.saveSecret(naming, for: .namingAPIKey)
        let saved = io.snapshot
        #expect(saved.items.count == 1)
        let item = try #require(saved.items[bundleName])
        #expect(item.comment == "notchpanel.asr.apiKey,notchpanel.naming.apiKey")
        let values = try JSONDecoder().decode([String: String].self, from: item.data)
        let matches = values == [SecretAccount.asrAPIKey.rawValue: asr, SecretAccount.namingAPIKey.rawValue: naming]
        #expect(matches)

        let reader = settings(io)
        #expect(await reader.hasSecret(for: .asrAPIKey))
        #expect(await reader.hasSecret(for: .namingAPIKey))
        #expect(io.snapshot.attributeReads == [bundleName, bundleName])
        #expect(io.snapshot.dataReads == saved.dataReads)
        let first = await reader.readSecret(for: .asrAPIKey) == asr
        #expect(first)
        #expect(io.snapshot.dataReads == saved.dataReads + [bundleName])
        let second = await reader.readSecret(for: .namingAPIKey) == naming
        #expect(second)
        #expect(io.snapshot.dataReads == saved.dataReads + [bundleName])
    }

    @Test func legacyMetadataMigrationAndDelete() async throws {
        let asr = UUID().uuidString
        let naming = UUID().uuidString
        let io = KeychainSpy(legacy: [.asrAPIKey: asr, .namingAPIKey: naming])
        let store = settings(io)
        #expect(await store.hasSecret(for: .asrAPIKey))
        #expect(await store.hasSecret(for: .namingAPIKey))
        #expect(io.snapshot.attributeReads == [bundleName, SecretAccount.asrAPIKey.rawValue,
                                               bundleName, SecretAccount.namingAPIKey.rawValue])
        #expect(io.snapshot.dataReads.isEmpty)
        let first = await store.readSecret(for: .asrAPIKey) == asr
        #expect(first)
        #expect(io.snapshot.items[SecretAccount.asrAPIKey.rawValue] == nil)
        #expect(io.snapshot.items[SecretAccount.namingAPIKey.rawValue] != nil)
        let second = await store.readSecret(for: .namingAPIKey) == naming
        #expect(second)
        #expect(Array(io.snapshot.items.keys) == [bundleName])
        let reopened = settings(io)
        let restored = await reopened.readSecret(for: .asrAPIKey) == asr
        #expect(restored)
        let other = await reopened.readSecret(for: .namingAPIKey) == naming
        #expect(other)
        try await reopened.deleteSecret(for: .asrAPIKey)
        #expect(await !reopened.hasSecret(for: .asrAPIKey))
        #expect(io.snapshot.items[bundleName]?.comment == SecretAccount.namingAPIKey.rawValue)
        try await reopened.saveSecret("", for: .namingAPIKey)
        #expect(await !reopened.hasSecret(for: .namingAPIKey))
        #expect(io.snapshot.items.isEmpty)
    }

    @Test func failedMigrationPreservesLegacyAndCache() async {
        let value = UUID().uuidString
        let io = KeychainSpy(legacy: [.asrAPIKey: value], rejectWrites: true)
        let store = settings(io)
        for _ in 0..<2 {
            let matches = await store.readSecret(for: .asrAPIKey) == value
            #expect(matches)
        }
        #expect(io.snapshot.dataReads == [bundleName, SecretAccount.asrAPIKey.rawValue])
        #expect(Array(io.snapshot.items.keys) == [SecretAccount.asrAPIKey.rawValue])
    }
}

extension StorageTests {
    @Test func apiSettingsAreBoundToTheirDestination() async throws {
        try await temporary { root in
            let io = KeychainSpy()
            let store = KeychainAndSettingsStore(baseDir: root, secretBackend: SystemKeychain(io: io))
            let first = UUID().uuidString, second = UUID().uuidString
            var config = AppSettings()
            config.naming = NamingAPIConfig(enabled: true, baseURL: "https://first.example.org/v1")
            try await store.commitAPISettings(config, asrKey: nil, namingKey: first)
            let old = config.naming
            config.naming.baseURL = "https://second.example.org/v1"
            let rejected = (try? await store.commitAPISettings(config, asrKey: nil, namingKey: nil)) == nil
            #expect(rejected)
            #expect(await store.load().naming == old)
            let plainWriteRejected = (try? await store.save(config)) == nil
            #expect(plainWriteRejected)
            let calls = OSAllocatedUnfairLock(initialState: [Bool]())
            let client = SmartNamingClient(transport: { request in
                let host = request.url?.host()
                let expected = host == "first.example.org" ? first : second
                let headerOK = request.value(forHTTPHeaderField: "Authorization") == "Bearer " + expected
                calls.withLock { $0.append(headerOK) }
                return (Data(), 503)
            })
            let cloud = LiveCloudAIService(settings: store, naming: client)
            _ = await cloud.testNamingConnection(overrideKey: nil, config: config.naming)
            #expect(calls.withLock { $0.isEmpty })
            _ = await cloud.testNamingConnection(overrideKey: nil, config: old)
            try await store.commitAPISettings(config, asrKey: nil, namingKey: second)
            _ = await cloud.testNamingConnection(overrideKey: nil, config: old)
            _ = await cloud.testNamingConnection(overrideKey: nil, config: config.naming)
            #expect(calls.withLock { $0 } == [true, true])
            let enabled = config.naming
            config.naming.enabled = false
            try await store.commitAPISettings(config, asrKey: nil, namingKey: nil)
            _ = try? await cloud.generateSmartMetadata(text: "sample", kind: .note, config: enabled)
            #expect(calls.withLock { $0.count } == 2)
            config.naming = old
            try await store.commitAPISettings(config, asrKey: nil, namingKey: first)
            _ = await cloud.testNamingConnection(overrideKey: nil, config: old)
            #expect(calls.withLock { $0 } == [true, true, true])
            let disk = try Data(contentsOf: root.appendingPathComponent("settings.json"))
            let noSecrets = [first, second].allSatisfy { disk.range(of: Data($0.utf8)) == nil }
            #expect(noSecrets)
        }
    }

    @Test func failedSettingsWriteRollsBackBothCredentials() async throws {
        try await temporary { root in
            let io = KeychainSpy()
            let secure = SystemKeychain(io: io)
            let previous = AppSettings()
            let asr = UUID().uuidString, naming = UUID().uuidString
            let store = KeychainAndSettingsStore(baseDir: root, secretBackend: secure)
            try await store.commitAPISettings(previous, asrKey: asr, namingKey: naming)
            let next = NamingAPIConfig(enabled: true, baseURL: "https://second.example.org/v1")
            // 目标是已有的非空目录，原子写入必定失败。
            let result: Void? = try? await secure.commit(
                [(.asr(previous.asr), UUID().uuidString), (.naming(next), UUID().uuidString)],
                settings: Data(), to: root
            )
            #expect(result == nil)
            let reopened = SystemKeychain(io: io)
            let asrOK = await reopened.boundSecret(.asr(previous.asr)) == asr
            let namingOK = await reopened.boundSecret(.naming(previous.naming)) == naming
            let blocked = await reopened.boundSecret(.naming(next)) == nil
            #expect(asrOK && namingOK && blocked)
            #expect(await store.load().naming == previous.naming)
        }
    }

    @Test func keychainFailureDoesNotCommitNewSettings() async throws {
        try await temporary { root in
            let store = KeychainAndSettingsStore(baseDir: root, secretBackend: SystemKeychain(io: KeychainSpy(rejectWrites: true)))
            var next = AppSettings()
            try await store.save(next)
            let before = next.naming
            next.naming.baseURL = "https://second.example.org/v1"
            let failed = (try? await store.commitAPISettings(next, asrKey: nil, namingKey: UUID().uuidString)) == nil
            #expect(failed)
            #expect(await store.load().naming == before)
        }
    }
}

extension StorageTests {
    @Test("首次使用旧密钥时绑定服务，换目录不能复用到其他地址", arguments: [true, false])
    func bindExistingKey(legacy: Bool) async throws {
        try await temporary { root in
            let marker = UUID().uuidString
            let io = KeychainSpy(legacy: legacy ? [.namingAPIKey: marker] : [:])
            if !legacy { try await SystemKeychain(io: io).save(marker, for: .namingAPIKey) }
            for host in ["first", "second", "first"] {
                let config = NamingAPIConfig(enabled: true, baseURL: "https://\(host).example.org/v1")
                let folder = root.appendingPathComponent(host)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try JSONEncoder().encode(AppSettings(naming: config)).write(to: folder.appendingPathComponent("settings.json"))
                let store = KeychainAndSettingsStore(baseDir: folder, secretBackend: SystemKeychain(io: io))
                let matched = try await store.credential(for: .naming(config), probe: false) == marker
                #expect(matched == (host == "first"))
            }
        }
    }
}

extension StorageTests {
    @Test("清空仅处理点击时及之前的未置顶历史")
    func clipboardCutoff() async throws {
        try await temporary { root in
            let store = SQLiteClipboardStore(database: try SQLiteDatabase(baseDir: root))
            let cutoff = Date()
            let old = ClipboardItem(kind: .text, textContent: "old", createdAt: cutoff)
            let pinned = ClipboardItem(kind: .text, textContent: "pinned", createdAt: .distantPast, isPinned: true)
            let new = ClipboardItem(kind: .text, textContent: "new", createdAt: cutoff.addingTimeInterval(0.1))
            for item in [old, pinned, new] { try await store.save(item, maxItems: 10) }
            try await store.clearUnpinned(through: cutoff)
            #expect(try await store.loadRecent(limit: 10) == [pinned, new])
        }
    }
}
