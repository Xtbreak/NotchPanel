import AppKit
import SwiftUI
@testable import NotchPanelUI
import Testing

@MainActor
@Suite("TodoInboxHoverTests")
struct TodoInboxHoverTests {
    @Test("首次布局前注册整行热区，后台也可触发，重新布局不重复注册")
    func trackingArea() throws {
        let view = NotchHoverTrackingView(frame: .zero)
        view.updateTrackingAreas()
        let initial = try #require(view.trackingAreas.first)
        #expect(initial.options.isSuperset(of: [.activeAlways, .mouseEnteredAndExited, .inVisibleRect]))
        view.frame.size = NSSize(width: 580, height: 44)
        view.updateTrackingAreas()
        #expect(view.trackingAreas.count == 1)
        #expect(view.trackingAreas.first === initial)

        // 显式热区用于刘海额度环，不能因为整行跟踪而扩大或丢失。
        let ring = NSRect(x: 4, y: 12, width: 20, height: 20)
        view.trackingRectInBounds = ring
        #expect(view.trackingAreas.count == 1)
        #expect(view.trackingAreas.first?.rect == ring)
        #expect(view.trackingAreas.first?.options.contains(.inVisibleRect) == false)
        view.trackingRectInBounds = .zero
        #expect(view.trackingAreas.isEmpty)
    }

    @Test("非激活面板首次悬停会显示，划过、移出和关闭无残留，按钮仍能单击")
    func hoverLifecycle() async throws {
        _ = NSApplication.shared
        let panel = NonActivatingPanel(
            contentRect: NSRect(x: -50000, y: -50000, width: 520, height: 180),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
        )
        panel.isReleasedWhenClosed = false
        panel.ignoresMouseEvents = true
        panel.alphaValue = 0
        defer { panel.close() }

        var actions = 0
        // 其他并行测试会收起自己的工作台，隔离它们发出的全局关闭通知。
        let notifications = NotificationCenter()
        let host = NSHostingView(rootView: TodoInboxSettingsRow(notifications: notifications) { actions += 1 }
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(NotchPalette.canvas)
            .transaction { $0.animation = nil })
        host.sizingOptions = []
        panel.contentView = host
        panel.orderBack(nil)
        host.layoutSubtreeIfNeeded()
        func tracker(in view: NSView) -> NotchHoverTrackingView? {
            if let tracker = view as? NotchHoverTrackingView { return tracker }
            for child in view.subviews {
                if let found = tracker(in: child) { return found }
            }
            return nil
        }
        let area = try #require(tracker(in: host))
        #expect(area.trackingAreas.contains { $0.options.contains(.activeAlways) })
        #expect(area.visibleRect == area.bounds)
        #expect(area.bounds.width == host.bounds.width - 32)
        let frame = area.convert(area.bounds, to: host)
        let below = NSRect(x: frame.minX, y: frame.maxY + 8, width: 260, height: 50)
        func snapshot() throws -> Data {
            host.layoutSubtreeIfNeeded()
            let rep = try #require(host.bitmapImageRepForCachingDisplay(in: below))
            host.cacheDisplay(in: below, to: rep)
            return try #require(rep.representation(using: .png, properties: [:]))
        }
        func hover(_ inside: Bool, x: CGFloat) throws {
            let event = try #require(NSEvent.enterExitEvent(
                with: inside ? .mouseEntered : .mouseExited,
                location: area.convert(NSPoint(x: x, y: area.bounds.midY), to: nil),
                modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: panel.windowNumber, context: nil, eventNumber: 1, trackingNumber: 0, userData: nil
            ))
            if inside { area.mouseEntered(with: event) } else { area.mouseExited(with: event) }
        }

        let idle = try snapshot()
        func waitForHint(visible: Bool) async throws {
            // 其他 AppKit 测试可能长时间独占主线程。按可实际检查的渲染次数限制等待。
            for _ in 0..<66 {
                if try (snapshot() != idle) == visible { return }
                try await Task.sleep(for: .milliseconds(30))
            }
            Issue.record("收件箱悬停说明未切换到预期状态，visible=\(visible)")
        }
        try hover(true, x: 24)
        try await waitForHint(visible: true)
        #expect(area.convert(area.bounds, to: host) == frame)
        #expect(!panel.isKeyWindow && actions == 0)
        try hover(false, x: -1)
        try await waitForHint(visible: false)
        try hover(true, x: 74)
        try await Task.sleep(for: .milliseconds(40))
        try hover(false, x: -1)
        try await Task.sleep(for: .milliseconds(380))
        #expect(try snapshot() == idle)

        let buttonX = area.bounds.maxX - 36
        try hover(true, x: buttonX)
        try await waitForHint(visible: true)
        // 只向隔离面板传递本地事件，不移动光标，也不打开访达。
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try #require(NSEvent.mouseEvent(
                with: type, location: area.convert(NSPoint(x: buttonX, y: area.bounds.midY), to: nil),
                modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: panel.windowNumber, context: nil, eventNumber: 2, clickCount: 1, pressure: 1
            ))
            panel.sendEvent(event)
        }
        try await waitForHint(visible: false)
        #expect(actions == 1)
        try hover(true, x: area.bounds.midX)
        try await waitForHint(visible: true)
        notifications.post(name: .notchClosePopovers, object: nil)
        try await waitForHint(visible: false)
    }
}
