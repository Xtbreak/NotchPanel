import AppKit
import NotchPanelCore
@testable import NotchPanelUI
import SwiftUI
import Testing

@MainActor
@Suite(.serialized)
struct ReadingAndTodoStyleTests {
    @Test("笔记和录音共用浅色详情底，列表未选文字减弱，正文、选中项和增强对比度保留原色")
    func readingPaneColors() {
        let idle = ReadingSidebarStyle(selected: false, hovered: false, contrast: .standard)
        let selected = ReadingSidebarStyle(selected: true, hovered: false, contrast: .standard)
        let hover = ReadingSidebarStyle(selected: false, hovered: true, contrast: .standard)
        let high = ReadingSidebarStyle(selected: false, hovered: false, contrast: .increased)
        #expect(NotchPalette.readingCard == NotchPalette.rgb(0x191B1F))
        #expect(NotchPalette.readingSelection == NotchPalette.rgb(0x282B31))
        #expect(idle.title == NotchPalette.rgb(0xB1B5BD))
        #expect(idle.metadata == NotchPalette.rgb(0x8B9099))
        #expect(hover.title == NotchPalette.rgb(0xD5D8DE))
        #expect(hover.metadata == NotchPalette.textSecondary)
        for style in [selected, high] {
            #expect(style.title == NotchPalette.textPrimary)
            #expect(style.metadata == NotchPalette.textSecondary)
        }
        #expect(LiveMarkdownStyler.bodyColor == NSColor(NotchPalette.rgb(0xEBECEE)))
    }

    @Test("五页顶栏下方均为纯色，笔记和录音使用同位描边卡片",
          arguments: WorkspaceTab.allCases, [610, 720, 840])
    func workspaceSurface(tab: WorkspaceTab, width: Int) throws {
        _ = NSApplication.shared
        let store = AppStore(services: MockServiceContainer.makeDefault())
        defer { store.shutdown() }
        store.selectedTab = tab
        store.isWorkspaceExpanded = true
        let geometry = NotchGeometrySnapshot.calculate(
            screenFrame: CGRect(x: 0, y: 0, width: width + 24, height: 480),
            auxiliaryTopLeft: nil, auxiliaryTopRight: nil
        )
        let frame = geometry.workspacePanelFrame(width: 840, height: 468)
        let panel = NSPanel(contentRect: NSRect(origin: NSPoint(x: -50000, y: -50000), size: frame.size),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        defer { panel.close() }
        let root = WorkspaceRootView(store: store, geometry: geometry, panelFrame: frame)
            .environment(\.colorScheme, .dark)
        let host = NSHostingView(rootView: root)
        host.sizingOptions = []
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.contentView = host
        host.layoutSubtreeIfNeeded()
        let image = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: image)
        let scale = image.pixelsWide / width
        func green(_ x: Int, _ y: Int) throws -> Int {
            let color = try #require(image.colorAt(x: x * scale, y: y * scale)?.usingColorSpace(.sRGB))
            return Int((255 * color.greenComponent).rounded())
        }
        // 顶栏下第一行至底部的留白应为纯色，首尾包含旧版过渡区域。
        let outside = try green(width - 4, 200)
        #expect(outside > 10)
        for y in [40, 44, 50, 62, 80, 260, 435] {
            #expect(try green(width - 4, y) == outside)
        }
        guard tab == .notes || tab == .recordings else { return }
        let edge = width == 840 ? 244 : (width == 720 ? 238 : 204)
        let inside = try green(edge + 5, 200)
        #expect(try green(edge - 3, 200) == outside)
        #expect(inside > outside + 5)
        // 顶部和底部沿卡片内侧空白取样，避免采到按钮、标题和滚动内容。
        for y in [62, 75, 85, 260, 435] {
            #expect(abs(try green(edge + 5, y) - inside) <= 3)
        }
        for (x, y) in [(edge, 200), (width - 9, 200), (width / 2, 48), (width / 2, 459)] {
            #expect(try green(x, y) > inside + 8)
        }
        #expect(try green(width - 4, 200) < inside)
        #expect(try green(width / 2, 44) < inside)
        #expect(try green(width / 2, 464) < inside)
    }

    @Test("待办只在确实完成时从原按钮中心触发反馈，取消和写入受阻不触发")
    func checkFeedback() throws {
        _ = NSApplication.shared
        let store = AppStore(services: MockServiceContainer.makeDefault())
        defer { store.shutdown() }
        let item = TodoItem(priority: .p0, text: "测试勾选")
        store.todoBoard = TodoBoardSnapshot(items: [item])
        var centers: [CGPoint] = []
        let row = TodoRowView(store: store, item: item, compact: false, accentColor: .red) {
            centers.append($0)
        }
        // 使用完整视口的坐标空间，与生产中的滚动列表一致，不能用单行的固有高度。
        let viewport = row.padding(.leading, 16)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .coordinateSpace(name: item.priority)
        let host = NSHostingView(rootView: viewport)
        host.sizingOptions = []
        let panel = NonActivatingPanel(
            contentRect: NSRect(x: -50000, y: -50000, width: 340, height: 40),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
        )
        panel.isReleasedWhenClosed = false
        panel.alphaValue = 0
        panel.ignoresMouseEvents = true
        panel.contentView = host
        defer { panel.close() }
        panel.orderBack(nil)
        host.layoutSubtreeIfNeeded()

        func click() throws {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = try #require(NSEvent.mouseEvent(
                    with: type, location: NSPoint(x: 37, y: 20), modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                    context: nil, eventNumber: 1, clickCount: 1, pressure: 1
                ))
                panel.sendEvent(event)
            }
            host.layoutSubtreeIfNeeded()
        }
        try click()
        #expect(store.todoBoard.items.first?.isDone == true)
        let expected = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? [] : [CGPoint(x: 37, y: 20)]
        #expect(centers == expected)
        try click()
        #expect(store.todoBoard.items.first?.isDone == false)
        store.isChangingDataDirectory = true
        try click()
        store.isChangingDataDirectory = false
        #expect(store.todoBoard.items.first?.isDone == false)
        #expect(centers == expected)
    }
}
