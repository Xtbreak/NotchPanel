import Foundation
import Testing
import NotchPanelCore
@testable import NotchPanelBackend

private actor ContainerSecrets: SecretBackend {
    private var values: [SecretAccount: String] = [:]
    private(set) var reads: [SecretAccount] = []
    func read(_ account: SecretAccount) -> String? {
        reads.append(account)
        return values[account]
    }
    func save(_ value: String, for account: SecretAccount) { values[account] = value }
    func delete(_ account: SecretAccount) { values[account] = nil }
}

private struct ContainerLogin: LaunchAtLoginBackend {
    let isEnabled = false
    func setEnabled(_ enabled: Bool) { Issue.record("不应修改开机启动项") }
}

@Suite struct LiveContainerTests {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    private let secrets = ContainerSecrets()

    private func makeContainer() throws -> ServiceContainer {
        let fm = FileManager.default
        let data = root.appendingPathComponent("data", isDirectory: true)
        let link = root.appendingPathComponent("alias", isDirectory: true)
        try fm.createDirectory(at: data, withIntermediateDirectories: true)
        if !fm.fileExists(atPath: link.path) {
            try fm.createSymbolicLink(at: link, withDestinationURL: data)
        }
        return try LiveServiceContainer.make(
            baseDirectory: link, secretBackend: secrets, launchAtLoginBackend: ContainerLogin(),
            agentRoots: (root.appendingPathComponent("codex"), root.appendingPathComponent("claude"),
                         root.appendingPathComponent("anti")), claudeStatuslinePort: nil
        )
    }

    @Test func liveServices() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let c = try makeContainer()
        #expect(!c.isMockMode)
        #expect(c.simulationDriver == nil)
        #expect(c.todoStore is SQLiteTodoStore)
        #expect(c.noteStore is SQLiteNoteStore)
        #expect(c.recordingStore is SQLiteRecordingStore)
        #expect(c.clipboardStore is SQLiteClipboardStore)
        #expect(c.settingsStore is KeychainAndSettingsStore)
        #expect(c.hotkeyService is CGEventTapHotkeyService)
        #expect(c.audioService is LiveAudioRecordingService)
        #expect(c.cloudAIService is LiveCloudAIService)
        #expect(c.clipboardMonitor is PasteboardMonitorService)
        #expect(c.agentMonitor is LiveAgentMonitorService)
        #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("data/notchpanel.db").path))
    }

    @Test func persistenceAndMediaPaths() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let c = try makeContainer()
        let board = TodoBoardSnapshot(items: [TodoItem(priority: .p1, text: "整理记录")])
        let note = NoteItem(content: "会议纪要")
        let recording = RecordingItem(title: "会议", relativeAudioPath: "recordings/rec-test.m4a",
                                      durationSeconds: 1, sourceMode: .dual)
        let image = ClipboardItem(kind: .image, imageRelativePath: "clipboard-images/img-test.png")
        try await c.todoStore.save(board)
        try await c.noteStore.upsert(note)
        try await c.recordingStore.upsert(recording)
        try await c.clipboardStore.save(image, maxItems: 10)

        let reopened = try makeContainer()
        #expect(try await reopened.todoStore.loadAll() == board)
        #expect(try await reopened.noteStore.loadAll() == [note])
        #expect(try await reopened.recordingStore.loadAll() == [recording])
        #expect(try await reopened.clipboardStore.loadRecent(limit: 10) == [image])
        let base = root.appendingPathComponent("data").resolvingSymlinksInPath()
        let audioURL = reopened.recordingStore.audioFileURL(for: recording.relativeAudioPath)
        let imageURL = reopened.clipboardStore.imageFileURL(for: try #require(image.imageRelativePath))
        #expect(audioURL == base.appendingPathComponent("recordings/rec-test.m4a"))
        #expect(imageURL == base.appendingPathComponent("clipboard-images/img-test.png"))
    }

    @Test func settingsAndCloudSecrets() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let c = try makeContainer()
        var settings = await c.settingsStore.load()
        settings.asr.enabled = false
        settings.naming.enabled = false
        try await c.settingsStore.save(settings)
        let saved = await c.settingsStore.load()
        #expect(saved == settings)
        try await c.settingsStore.saveSecret(UUID().uuidString, for: .asrAPIKey)
        #expect(await c.settingsStore.hasSecret(for: .asrAPIKey))
        #expect(await c.cloudAIService.testASRConnection(overrideKey: nil, config: saved.asr) == .failure(.disabled))
        #expect(await c.cloudAIService.testNamingConnection(overrideKey: nil, config: saved.naming) == .failure(.disabled))
        #expect(await secrets.reads == [.asrAPIKey])

        // 缺少密钥时在本地返回，验证云服务确实读取同一个后端。
        try await c.settingsStore.deleteSecret(for: .asrAPIKey)
        #expect(await c.cloudAIService.testASRConnection(overrideKey: nil, config: .init(enabled: true)) == .failure(.auth))
        #expect(await c.cloudAIService.testNamingConnection(overrideKey: nil, config: .init(enabled: true)) == .failure(.auth))
        #expect(await secrets.reads == [.asrAPIKey, .asrAPIKey, .namingAPIKey])
    }

    @Test func monitorLifecycle() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let c = try makeContainer()
        let monitor = try #require(c.agentMonitor as? LiveAgentMonitorService)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy/MM/dd"
        let directory = root.appendingPathComponent("codex/" + formatter.string(from: Date()))
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let row = #"{"type":"event_msg","payload":{"type":"task_started","turn_id":"test"}}"#
        try Data((row + "\n").utf8).write(to: directory.appendingPathComponent("rollout-test.jsonl"))
        var iterator = c.agentMonitor.snapshotStream.makeAsyncIterator()
        await c.agentMonitor.start()
        let active = monitor.debugResourceState()
        #expect(active.watcherCount > 0)
        #expect(!active.listening)
        #expect(!active.snapshot.sessions.isEmpty)
        #expect(await iterator.next() == active.snapshot)
        #expect(await monitor.refreshQuota(for: .claude) == "测试环境未启用命令行查询")
        await c.agentMonitor.stop()
        #expect(await iterator.next() == .empty)
        let stopped = monitor.debugResourceState()
        #expect(stopped.watcherCount == 0)
        #expect(!stopped.timerActive && !stopped.listening)
    }
}
