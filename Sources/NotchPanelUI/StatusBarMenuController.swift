import AppKit
import NotchPanelCore

/// 原生 macOS 菜单栏常驻图标：在刘海被遮挡或需要快速退出、打开设置与数据目录时作为兜底入口
@MainActor
final class StatusBarMenuController: NSObject, NSMenuDelegate {
    private let store: AppStore
    private var statusItem: NSStatusItem?
    private let menu = NSMenu()

    init(store: AppStore) {
        self.store = store
        super.init()
        self.menu.delegate = self
    }

    func start() {
        guard statusItem == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            // 两张模板图的导出 DPI 高于屏幕倍率，显式指定菜单栏的逻辑尺寸。
            let icon = NSImage(named: "NotchPanelTemplate")
            icon?.size = NSSize(width: 18, height: 18)
            let symbol = icon ?? NSImage(
                systemSymbolName: "rectangle.topthird.inset.filled",
                accessibilityDescription: "NotchPanel"
            )
            symbol?.isTemplate = true
            button.image = symbol
            button.setAccessibilityLabel("NotchPanel")
            button.toolTip = "NotchPanel"
        }
        item.menu = menu
        statusItem = item
    }

    func stop() {
        if let item = statusItem {
            NSStatusBar.system.removeStatusItem(item)
            statusItem = nil
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        let toggleTitle = store.isWorkspaceExpanded ? "收起工作台" : "展开工作台"
        let toggleItem = NSMenuItem(title: toggleTitle, action: #selector(toggleWorkspace), keyEquivalent: "")
        toggleItem.target = self
        menu.addItem(toggleItem)

        let recTitle: String = {
            if store.isRecording {
                let dur = NotchFormatters.clockDuration(store.recordingElapsed)
                return store.isRecordingPaused ? "停止并保存录音（已暂停 \(dur)）" : "停止并保存录音（\(dur)）"
            }
            return "开始后台录音"
        }()
        let recItem = NSMenuItem(title: recTitle, action: #selector(toggleRecording), keyEquivalent: "")
        recItem.target = self
        menu.addItem(recItem)

        menu.addItem(.separator())

        for tab in WorkspaceTab.defaultLandingCandidates {
            let tabItem = NSMenuItem(title: tab.title, action: #selector(openTab(_:)), keyEquivalent: "")
            tabItem.target = self
            tabItem.representedObject = tab.rawValue
            menu.addItem(tabItem)
        }

        menu.addItem(.separator())

        let settingsItem = NSMenuItem(title: "设置…", action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        let dataDirItem = NSMenuItem(title: "打开数据文件夹", action: #selector(openDataDirectory), keyEquivalent: "")
        dataDirItem.target = self
        menu.addItem(dataDirItem)

        let inboxItem = NSMenuItem(title: "打开待办收件箱", action: #selector(openTodoInbox), keyEquivalent: "")
        inboxItem.target = self
        menu.addItem(inboxItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "退出 NotchPanel", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
    }

    @objc private func toggleWorkspace() {
        store.toggleWorkspace()
    }

    @objc private func toggleRecording() {
        Task { await store.toggleRecording() }
    }

    @objc private func openTab(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let tab = WorkspaceTab(rawValue: raw) else { return }
        store.expandWorkspace(tab: tab)
    }

    @objc private func openSettings() {
        store.expandWorkspace(tab: .settings)
    }

    @objc private func openDataDirectory() {
        let url = URL(fileURLWithPath: store.settings.dataDirectoryPath, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        NSWorkspace.shared.open(url)
    }

    @objc private func openTodoInbox() {
        let url = store.services.todoInboxService?.inboxDirectoryURL
            ?? URL(fileURLWithPath: store.settings.dataDirectoryPath, isDirectory: true)
                .appendingPathComponent("todo-inbox", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        NSWorkspace.shared.open(url)
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }
}
