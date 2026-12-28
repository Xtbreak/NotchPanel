import AppKit
import NotchPanelCore
@testable import NotchPanelUI
import Testing

private actor InboxProbe: TodoInboxServiceProtocol {
    let inboxDirectoryURL = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
    let importStream = AsyncStream<TodoInboxImportEvent> { $0.finish() }
    private(set) var starts = 0
    private(set) var scans = 0

    func start() async { starts += 1 }
    func stop() async {}
    func scanNow() async -> [TodoInboxImportEvent] {
        scans += 1
        return []
    }
}

@MainActor
@Suite("TodoInboxAvailabilityTests")
struct TodoInboxAvailabilityTests {
    @Test("启动与数据服务恢复不会自动扫描，显式导入仍可用")
    func automaticImportIsOff() async throws {
        let inbox = InboxProbe()
        let base = MockServiceContainer.makeDefault()
        let store = AppStore(services: ServiceContainer(
            todoStore: base.todoStore, noteStore: base.noteStore, recordingStore: base.recordingStore,
            clipboardStore: base.clipboardStore, settingsStore: base.settingsStore,
            hotkeyService: base.hotkeyService, audioService: base.audioService,
            cloudAIService: base.cloudAIService, clipboardMonitor: base.clipboardMonitor,
            agentMonitor: base.agentMonitor, todoInboxService: inbox, isMockMode: true
        ))
        defer { store.shutdown() }
        await store.bootstrap()
        #expect(await inbox.starts == 0)
        await store.resumeDataServices()
        try #require(await store.prepareDirectoryChange())
        await store.finishDirectoryChange()
        #expect(await inbox.starts == 0)
        #expect(await inbox.scans == 0)
        await store.services.todoInboxService?.scanNow()
        #expect(await inbox.scans == 1)
    }

    @Test("菜单保留待办和数据文件夹，隐藏收件箱")
    func statusMenu() {
        _ = NSApplication.shared
        let store = AppStore(services: MockServiceContainer.makeDefault())
        defer { store.shutdown() }
        let menu = NSMenu()
        StatusBarMenuController(store: store).menuNeedsUpdate(menu)
        let titles = menu.items.map(\.title)
        #expect(!titles.contains { $0.contains("收件箱") })
        #expect(titles.contains("打开数据文件夹"))
        #expect(titles.contains(WorkspaceTab.todo.title))
    }
}
