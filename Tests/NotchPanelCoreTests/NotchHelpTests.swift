import AppKit
import NotchPanelCore
@testable import NotchPanelUI
import SwiftUI
import Testing

@Suite("NotchHelpTests")
@MainActor
struct NotchHelpTests {
    private func anchors(in root: NSView) -> [NotchHelpAnchor] {
        if let anchor = root as? NotchHelpAnchor { return [anchor] }
        return root.subviews.flatMap { anchors(in: $0) }
    }

    @Test("剪贴板设置三行都有独立的整行热区，下拉框不会叠出第二条")
    func settingsRows() {
        let store = AppStore(services: MockServiceContainer.makeDefault())
        defer { store.shutdown() }
        for width: CGFloat in [408, 632] {
            let host = NSHostingView(rootView: SettingsMonitorAndDataSections(store: store, page: .clipboard))
            host.sizingOptions = []
            host.frame = NSRect(x: 0, y: 0, width: width, height: 340)
            host.layoutSubtreeIfNeeded()
            let targets = anchors(in: host)
            #expect(Set(targets.compactMap(\.title)) == ["历史记录上限", "快捷粘贴", "忽略密码管理器内容"])
            #expect(targets.count == 3)
            for target in targets {
                #expect(target.bounds.width >= width - 24)
                #expect(target.bounds.height >= 44)
                #expect(target.trackingAreas.count == 1)
                #expect(target.trackingAreas.first?.options.isSuperset(of: [.activeAlways, .inVisibleRect, .mouseEnteredAndExited]) == true)
                #expect(target.hitTest(.zero) == nil)
            }
        }
    }

    @Test("屏幕边缘与负坐标副屏上自动避开触发区域")
    func edges() {
        for x: CGFloat in [-1920, 0, 1512] {
            let safe = CGRect(x: x, y: -580, width: 1280, height: 780)
            for y in [safe.minY, safe.maxY - 24] {
                for left in [safe.minX, safe.maxX - 24] {
                    let rect = CGRect(x: left, y: y, width: 24, height: 24)
                    for leading in [true, false] {
                        let hint = NotchHelpPresenter.frame(anchor: rect, size: .init(width: 300, height: 55),
                                                           safe: safe, leading: leading)
                        #expect(safe.contains(hint))
                        #expect(!hint.intersects(rect))
                    }
                }
            }
        }
    }

    @Test("非激活面板可在多个提示间切换，快速划过、点击、切页、收起均不残留")
    func switching() async throws {
        _ = NSApplication.shared
        let panel = NonActivatingPanel(contentRect: NSRect(x: -50000, y: -50000, width: 410, height: 160),
                                       styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.alphaValue = 0
        defer { panel.close() }
        let notices = NotificationCenter()
        panel.helpPresenter = NotchHelpPresenter(notifications: notices)
        var clicks = 0
        let host = NSHostingView(rootView: HStack {
            NotchIconButton(systemName: "play.fill", helpText: "播放") { clicks += 1 }
            NotchIconButton(systemName: "trash", helpText: "删除录音") { }
            NotchIconButton(systemName: "plus", helpText: nil) { }
            Text("被遮挡").notchHelp("不可见").environment(\.notchHelpSuppressed, true)
        })
        host.sizingOptions = []
        panel.contentView = host
        panel.orderBack(nil)
        host.layoutSubtreeIfNeeded()
        let targets = anchors(in: host)
        #expect(targets.count == 2)
        let play = try #require(targets.first { $0.message == "播放" })
        let trash = try #require(targets.first { $0.message == "删除录音" })
        func hover(_ area: NotchHelpAnchor, inside: Bool) throws {
            let event = try #require(NSEvent.enterExitEvent(
                with: inside ? .mouseEntered : .mouseExited,
                location: area.convert(.init(x: area.bounds.midX, y: area.bounds.midY), to: nil),
                modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: panel.windowNumber, context: nil, eventNumber: 1, trackingNumber: 0, userData: nil
            ))
            if inside { area.mouseEntered(with: event) } else { area.mouseExited(with: event) }
        }
        func expectBubble(for area: NotchHelpAnchor) async throws {
            for _ in 0..<70 {
                if panel.childWindows?.first?.isVisible == true { break }
                try await Task.sleep(for: .milliseconds(30))
            }
            let tip = try #require(panel.childWindows?.first)
            #expect(tip.isVisible && tip.ignoresMouseEvents && !tip.isKeyWindow && !panel.isKeyWindow)
            #expect(tip.frame.width > 20 && tip.frame.height > 15)
            #expect(panel.childWindows?.count == 1)
            #expect(panel.helpPresenter.source === area)
        }

        try hover(play, inside: true)
        try hover(play, inside: false)
        try await Task.sleep(for: .milliseconds(370))
        #expect(panel.childWindows?.isEmpty ?? true)
        try hover(trash, inside: true)
        try await expectBubble(for: trash)
        let short = try #require(panel.childWindows?.first?.frame.size)
        trash.message = String(repeating: "长说明应在实际行宽内换行。", count: 15)
        let wrapped = try #require(panel.childWindows?.first?.frame.size)
        #expect(wrapped.width <= 310 && wrapped.height > short.height * 2)
        trash.message = "删除录音"
        #expect(panel.childWindows?.first?.frame.size == short)
        try hover(play, inside: true)
        try hover(trash, inside: false)
        try await expectBubble(for: play)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try #require(NSEvent.mouseEvent(
                with: type, location: play.convert(.init(x: play.bounds.midX, y: play.bounds.midY), to: nil),
                modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: panel.windowNumber, context: nil, eventNumber: 2, clickCount: 1, pressure: 1
            ))
            panel.sendEvent(event)
        }
        #expect(clicks == 1)
        #expect(panel.childWindows?.isEmpty ?? true)
        try hover(play, inside: true)
        notices.post(name: .notchClosePopovers, object: nil)
        #expect(panel.helpPresenter.source == nil)
        try hover(trash, inside: true)
        try await expectBubble(for: trash)
        panel.orderOut(nil)
        #expect(panel.childWindows?.isEmpty ?? true)
    }
}
