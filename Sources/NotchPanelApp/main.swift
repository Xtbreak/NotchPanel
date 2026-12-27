import AppKit
import NotchPanelBackend
import NotchPanelCore
import NotchPanelUI

@MainActor
final class NotchPanelAppDelegate: NSObject, NSApplicationDelegate {
    private var coordinator: NotchPanelCoordinator?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        NSApp.appearance = NSAppearance(named: .darkAqua)
        installStandardEditMenu()

        let args = ProcessInfo.processInfo.arguments
        let openOnLaunch = args.contains("--open")
        let useMock = args.contains("--mock")
        let openAPIConfig = args.contains("--open-api-config")
        let initialTab: WorkspaceTab? = args
            .first(where: { $0.hasPrefix("--tab=") })
            .flatMap { WorkspaceTab(rawValue: String($0.dropFirst("--tab=".count))) }
        let customDataDir: URL? = args
            .first(where: { $0.hasPrefix("--data-dir=") })
            .map { URL(fileURLWithPath: String($0.dropFirst("--data-dir=".count)), isDirectory: true) }

        let services: ServiceContainer
        if useMock {
            services = MockServiceContainer.makeDefault()
        } else {
            do {
                services = try LiveServiceContainer.makeDefault(baseDirectory: customDataDir)
            } catch {
                let alert = NSAlert()
                alert.alertStyle = .critical
                alert.messageText = "NotchPanel 初始化存储失败"
                alert.informativeText = "无法初始化本地数据库与数据目录，请检查磁盘空间或目录权限后重试。\n\n\(error.localizedDescription)"
                alert.runModal()
                NSApp.terminate(nil)
                return
            }
        }

        let coordinator = NotchPanelCoordinator(services: services)
        self.coordinator = coordinator
        coordinator.start(
            openWorkspaceOnLaunch: openOnLaunch,
            initialTab: initialTab,
            openAPIConfigOnLaunch: openAPIConfig
        )
    }

    private var awaitingShutdown = false
    private var readyToQuit = false

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // 刘海窗口一直可见，是否需要展开由工作台自己判断。
        if !awaitingShutdown && !readyToQuit { coordinator?.reopenWorkspace() }
        return false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let coordinator else { return .terminateNow }
        if readyToQuit { return .terminateNow }
        guard !awaitingShutdown else { return .terminateCancel }
        // 在主执行器任务内同步进入 AppKit 的退出循环会阻止后续任务执行。
        // 此时先返回，待本地写入完成后再次发起退出。系统发来的请求仍走异步回复。
        let insideTask = withUnsafeCurrentTask { $0 != nil }
        awaitingShutdown = true
        sender.keyWindow?.makeFirstResponder(nil)
        Task { @MainActor in
            let complete = await coordinator.store.prepareForTermination()
            awaitingShutdown = false
            readyToQuit = complete
            if insideTask {
                if complete { sender.terminate(nil) }
            } else {
                sender.reply(toApplicationShouldTerminate: complete)
            }
        }
        return insideTask ? .terminateCancel : .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        coordinator?.stop()
    }

    private func installStandardEditMenu() {
        let mainMenu = NSMenu()
        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "退出 NotchPanel", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "编辑")
        editMenu.addItem(withTitle: "撤销", action: Selector(("undo:")), keyEquivalent: "z")
        let redoItem = NSMenuItem(title: "重做", action: Selector(("redo:")), keyEquivalent: "Z")
        redoItem.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(redoItem)
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "拷贝", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        NSApp.mainMenu = mainMenu
    }
}

let app = NSApplication.shared
let delegate = NotchPanelAppDelegate()
app.delegate = delegate
app.run()
