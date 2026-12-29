import AppKit
import NotchPanelCore
@testable import NotchPanelUI
import SwiftUI
import Testing

@MainActor
@Suite("NotchMouseClickTests")
struct NotchMouseClickTests {
    @Test("同一位置按鼠标左右键分别打开预设页，整条刘海生效，每次只触发一次")
    func mouseButtonPresets() throws {
        _ = NSApplication.shared
        let store = AppStore(services: MockServiceContainer.makeDefault())
        defer { store.shutdown() }
        store.settings.defaultTab = .notes
        store.settings.notchClicks.left = nil
        store.settings.notchClicks.right = .clipboard
        let geometry = NotchGeometrySnapshot.calculate(
            screenFrame: CGRect(x: 0, y: 0, width: 1512, height: 982),
            auxiliaryTopLeft: CGRect(x: 0, y: 950, width: 663.5, height: 32),
            auxiliaryTopRight: CGRect(x: 848.5, y: 950, width: 663.5, height: 32)
        )
        let size = geometry.collapsedBarFrame.size
        var opened: [WorkspaceTab?] = []
        let host = NSHostingView(rootView: NotchBarContainerView(
            store: store, geometry: geometry, onTap: { opened.append($0) }, onHoverChange: { _ in }
        ))
        let panel = NotchBarPanel(
            contentRect: NSRect(origin: NSPoint(x: -50000, y: -50000), size: size),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
        )
        panel.isReleasedWhenClosed = false
        panel.barHost = host
        panel.allowsKeyWindow = false
        panel.alphaValue = 0
        panel.ignoresMouseEvents = true
        defer { panel.close() }
        let padding = NotchGeometrySnapshot.ringLeadingPadding
        let ring = CGRect(x: padding, y: 0, width: geometry.leftStripWidth - padding, height: size.height)
        let shell = NotchHoverTrackingView.wrap(host, frame: .init(origin: .zero, size: size),
                                               trackingRect: ring) { _ in }
        panel.contentView = shell
        panel.orderBack(nil)
        shell.layoutSubtreeIfNeeded()
        try #require(host.bounds.size == size)

        func click(_ down: NSEvent.EventType, at x: CGFloat, expecting tab: WorkspaceTab) throws {
            try #require(!panel.canBecomeKey && !panel.isKeyWindow)
            try #require(down == .leftMouseDown || store.settings.notchClicks.right != nil)
            let up: NSEvent.EventType = down == .leftMouseDown ? .leftMouseUp : .rightMouseUp
            let point = host.convert(NSPoint(x: x, y: host.bounds.midY), to: nil)
            let before = opened.count
            // 只在离屏面板内分发，不向系统事件队列发送鼠标或键盘事件。
            for type in [down, up] {
                let event = try #require(NSEvent.mouseEvent(
                    with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: panel.windowNumber, context: nil, eventNumber: before + 1, clickCount: 1, pressure: 1
                ))
                panel.sendEvent(event)
            }
            shell.layoutSubtreeIfNeeded()
            #expect(Array(opened.dropFirst(before)) == [tab], "x=\(x), \(down)")
            #expect(!panel.isKeyWindow)
        }

        for x in [1, ring.midX, host.bounds.midX, host.bounds.maxX - 1] {
            try click(.leftMouseDown, at: x, expecting: .notes)
            try click(.rightMouseDown, at: x, expecting: .clipboard)
        }
        // 同一个宿主不重建，跟随默认页和显式指定页均应实时生效。
        store.settings.defaultTab = .todo
        shell.layoutSubtreeIfNeeded()
        try click(.leftMouseDown, at: ring.midX, expecting: .todo)
        store.settings.notchClicks.left = .recordings
        store.settings.notchClicks.right = .notes
        shell.layoutSubtreeIfNeeded()
        try click(.rightMouseDown, at: ring.midX, expecting: .notes)
        try click(.leftMouseDown, at: ring.midX, expecting: .recordings)
        #expect(opened.count == 11)
        #expect(!store.isRecording)

        for (type, x) in [(NSEvent.EventType.rightMouseDown, ring.midX),
                          (.rightMouseDragged, size.width + 20), (.rightMouseUp, size.width + 20)] {
            let event = try #require(NSEvent.mouseEvent(
                with: type, location: NSPoint(x: x, y: size.height / 2),
                modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: panel.windowNumber, context: nil, eventNumber: 12, clickCount: 1, pressure: 1
            ))
            panel.sendEvent(event)
        }
        #expect(opened.count == 11)
        try click(.rightMouseDown, at: ring.midX, expecting: .notes)
    }

    @Test("配置菜单或带修饰键的右键交还原生菜单，不激活预设页")
    func menuFallback() {
        var settings = AppSettings(defaultTab: .clipboard)
        #expect(NotchBarPanel.secondaryTarget(settings: settings, modifiers: []) == .todo)
        #expect(NotchBarPanel.secondaryTarget(settings: settings, modifiers: .control) == nil)
        #expect(NotchBarPanel.secondaryTarget(settings: settings, modifiers: .option) == nil)
        settings.notchClicks.right = nil
        #expect(NotchBarPanel.secondaryTarget(settings: settings, modifiers: []) == nil)
    }

    @Test("同页收起、异页切换，切页保存已编辑待办，保留新增草稿和原默认入口")
    func route() async throws {
        let coordinator = NotchPanelCoordinator(services: MockServiceContainer.makeDefault())
        let store = coordinator.store
        defer { store.shutdown() }
        await store.reloadTodos()
        store.settings = AppSettings(defaultTab: .notes, notchClicks: .init(left: .recordings, right: .todo))
        let tap = try #require(coordinator.notchWindowController.onToggleWorkspaceOnDisplay)
        // 不调用 start，测试不会在桌面上创建工作台或启动服务。
        tap(1, .todo)
        #expect(store.isWorkspaceExpanded && store.selectedTab == .todo)
        let original = try #require(store.todoBoard.items.first)
        store.beginTodoEdit(original).text = "已改好"
        store.todoDrafts[.p0]?.text = "只保留草稿"
        tap(1, .recordings)
        #expect(store.isWorkspaceExpanded && store.selectedTab == .recordings)
        #expect(!store.isRecording)
        #expect(store.editingTodo == nil)
        #expect(store.todoDrafts[.p0]?.text == "只保留草稿")
        await store.writes.drain()
        let board = try await store.services.todoStore.loadAll()
        #expect(board.items.first(where: { $0.id == original.id })?.text == "已改好")
        #expect(!board.items.contains { $0.text == "只保留草稿" })
        store.summarizingRecordingID = UUID()
        tap(1, .settings)
        #expect(store.isWorkspaceExpanded && store.selectedTab == .recordings)
        store.summarizingRecordingID = nil
        tap(1, .recordings)
        #expect(!store.isWorkspaceExpanded)
        tap(1, nil)
        #expect(store.isWorkspaceExpanded && store.selectedTab == .notes)
        tap(1, nil)
        #expect(!store.isWorkspaceExpanded)
        tap(1, .settings)
        #expect(store.isWorkspaceExpanded && store.selectedTab == .settings)
        store.toggleWorkspace()
        store.toggleWorkspace()
        #expect(store.isWorkspaceExpanded && store.selectedTab == .notes)
        #expect(store.settings.notchClicks == .init(left: .recordings, right: .todo))
    }

    @Test("左右键直接显示目标页面，旧设置保留原落点，只有右键可选快捷菜单")
    func explicitPageChoices() throws {
        let left = SettingsWorkspaceView.NotchButton.left
        let right = SettingsWorkspaceView.NotchButton.right
        let pages = WorkspaceTab.allCases.map(\.title)
        #expect(left.options.map(\.title) == pages)
        #expect(right.options.map(\.title) == ["快捷菜单"] + pages)
        var settings = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"defaultTab":"clipboard"}"#.utf8))
        #expect(left.selection(in: settings) == .clipboard)
        #expect(right.selection(in: settings) == .todo)
        settings.notchClicks = .init(left: .notes, right: nil)
        #expect(left.selection(in: settings) == .notes)
        #expect(right.selection(in: settings) == nil)
        #expect(settings.defaultTab == .clipboard)
    }

    @Test("两条刘海预设在紧凑和常规设置页都完整显示，悬停范围互不重叠", arguments: [610, 840])
    func settingsRows(width: Int) throws {
        let store = AppStore(services: MockServiceContainer.makeDefault())
        defer { store.shutdown() }
        store.settings = AppSettings(defaultTab: .clipboard)
        let host = NSHostingView(rootView: SettingsWorkspaceView(store: store, compact: width == 610))
        host.sizingOptions = []
        host.frame = NSRect(x: 0, y: 0, width: width, height: 428)
        host.layoutSubtreeIfNeeded()
        func rows(in v: NSView) -> [NotchHelpAnchor] {
            if let area = v as? NotchHelpAnchor, area.title?.hasPrefix("刘海") == true { return [area] }
            return v.subviews.flatMap { rows(in: $0) }
        }
        let areas = rows(in: host)
        #expect(Set(areas.compactMap(\.title)) == ["刘海左键", "刘海右键"])
        try #require(areas.count == 2)
        let rects = areas.map { $0.convert($0.bounds, to: host) }
        #expect(!rects[0].intersects(rects[1]))
        #expect(rects[0].width == rects[1].width)
        #expect(rects.allSatisfy { host.bounds.contains($0) && $0.height >= 44 })
    }
}
