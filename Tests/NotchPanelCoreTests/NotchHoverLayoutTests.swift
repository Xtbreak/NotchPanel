import AppKit
import NotchPanelCore
@testable import NotchPanelUI
import SwiftUI
import Testing

@MainActor
@Suite("NotchHoverLayoutTests")
struct NotchHoverLayoutTests {
    private func layout(_ screen: CGRect, notch: CGFloat?, top: CGFloat) -> NotchGeometrySnapshot {
        let side = (screen.width - (notch ?? 0)) / 2
        let left = CGRect(x: screen.minX, y: screen.maxY - top, width: side, height: top)
        return .calculate(
            screenFrame: screen,
            auxiliaryTopLeft: notch == nil ? nil : left,
            auxiliaryTopRight: notch == nil ? nil : left.offsetBy(dx: screen.width - side, dy: 0),
            menuBarHeight: top
        )
    }

    @Test("内屏、缩放、负坐标外屏与竖屏按各自的刘海条对齐")
    func matchesDisplay() {
        let cases = [
            layout(.init(x: 0, y: 0, width: 1512, height: 982), notch: 185, top: 32),
            layout(.init(x: 0, y: 0, width: 1280, height: 832), notch: 148, top: 28),
            layout(.init(x: 0, y: 0, width: 1728, height: 1117), notch: 210, top: 37),
            layout(.init(x: 1512, y: -300, width: 1920, height: 1248), notch: 238, top: 40),
            layout(.init(x: -1920, y: 468, width: 1920, height: 1080), notch: nil, top: 30),
            layout(.init(x: 0, y: -1920, width: 1080, height: 1920), notch: nil, top: 24)
        ]
        for g in cases {
            let bar = g.collapsedBarFrame
            for height: CGFloat in [44, 89, 280, 960] {
                let frame = g.hoverPopoverFrame(height: height)
                #expect(frame.minX == bar.minX)
                #expect(frame.maxX == bar.maxX)
                #expect(frame.maxY == bar.minY - NotchGeometrySnapshot.belowNotchGap)
                #expect(frame.height == min(460, height))
                #expect(g.screenFrame.contains(frame))
            }
        }
        let retina = cases[0]
        #expect(retina.collapsedBarFrame.minX == 635.5)
        var placed = retina.collapsedBarFrame
        placed.origin.x = floor(placed.minX)
        #expect(retina.hoverPopoverFrame(alignedTo: placed).minX == placed.minX)
        #expect(retina.hoverPopoverFrame(alignedTo: placed).maxX == placed.maxX)
    }

    @Test("同一浮层在多块屏幕间往返，短内容不留空，长列表在屏内滚到底")
    func followsHostAcrossScreens() throws {
        _ = NSApplication.shared
        let store = AppStore(services: MockServiceContainer.makeDefault())
        defer { store.shutdown() }
        store.settings.agentMonitor.enabled = true
        store.settings.agentMonitor.codexEnabled = true
        store.settings.agentMonitor.claudeEnabled = false
        store.settings.agentMonitor.antigravityEnabled = false
        let regular = layout(.init(x: 0, y: 0, width: 1512, height: 982), notch: 185, top: 32)
        let narrow = layout(.init(x: 0, y: 0, width: 1280, height: 832), notch: 148, top: 28)
        let small = layout(.init(x: -680, y: 150, width: 680, height: 300), notch: nil, top: 24)
        let host = NSHostingView(hoverContent: HoverPopoverHostView(store: store, geometry: regular, onOpen: {}))
        let panel = NonActivatingPanel(contentRect: regular.hoverPopoverFrame(height: 100),
                                       styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        defer { panel.close() }
        let shell = NotchHoverTrackingView.wrap(host, frame: .init(origin: .zero, size: panel.frame.size)) { _ in }
        panel.contentView = shell
        func scroll(in view: NSView) -> NSScrollView? {
            if let scroll = view as? NSScrollView { return scroll }
            for child in view.subviews {
                if let scroll = scroll(in: child) { return scroll }
            }
            return nil
        }
        func measure(_ geometry: NotchGeometrySnapshot) -> CGRect {
            let target = host.hoverFrame(on: geometry)
            panel.setFrame(target, display: false)
            shell.layoutSubtreeIfNeeded()
            #expect(host.frame.size == target.size)
            #expect(target.width == geometry.collapsedBarFrame.width)
            #expect(target == host.hoverFrame(on: geometry))
            return target
        }
        let one = AgentMonitorSnapshot(
            sessions: [.init(id: "s", source: .codex, projectName: "Codex", modelName: "", state: .idle)],
            sourceStatuses: [.init(source: .codex, state: .connected, summary: "", latestQuotaPercent: 17,
                                   weeklyQuota: .init(kind: .weekly, usedPercent: 17, resetsAt: Date(timeIntervalSinceNow: 172800)))]
        )
        store.agentSnapshot = one
        let idle = measure(regular)
        #expect((70...110).contains(idle.height))
        #expect(scroll(in: host) == nil)
        store.refreshingQuotaSources = [.codex]
        #expect(measure(regular) == idle)
        store.refreshingQuotaSources = []
        store.isRecording = true
        store.recordingElapsed = 36001
        let recording = measure(narrow)
        #expect(recording.height > idle.height)
        store.isRecordingPaused = true
        #expect(measure(narrow) == recording)
        store.isRecording = false
        store.isRecordingPaused = false

        let pools = (0..<15).map {
            NamedQuotaWindow(id: "q\($0)", label: "Model \($0) (extended context)", kind: .fiveHour,
                             usedPercent: Double($0 * 7), resetsAt: Date(timeIntervalSinceNow: 9000))
        }
        store.agentSnapshot = .init(sourceStatuses: [.init(source: .codex, state: .connected, summary: "", quotaPools: pools)])
        for screen in [regular, narrow, small, regular] {
            let target = measure(screen)
            #expect(target.height == screen.hoverPopoverFrame().height)
            let list = try #require(scroll(in: host))
            let document = try #require(list.documentView)
            #expect(document.frame.height > list.contentSize.height)
            #expect(document.frame.width <= list.contentSize.width + 1)
            let bottom = document.frame.height - list.contentSize.height
            list.contentView.scroll(to: CGPoint(x: 0, y: bottom))
            list.reflectScrolledClipView(list.contentView)
            #expect(abs(list.contentView.bounds.minY - bottom) <= 1)
        }
        store.agentSnapshot = one
        #expect(measure(regular) == idle)
        #expect(scroll(in: host) == nil)
    }

    @Test("收窄后刷新仍只触发刷新，点额度条仍打开工作台")
    func clickTargets() throws {
        _ = NSApplication.shared
        let g = layout(.init(x: 0, y: 0, width: 1280, height: 832), notch: 148, top: 28)
        var refreshes: [AgentSource] = []
        var opens = 0
        let host = NSHostingView(rootView: NotchHoverPopoverView(
            snapshot: .init(sourceStatuses: [.init(source: .codex, state: .connected, summary: "", latestQuotaPercent: 17)]),
            geometry: g,
            barSlots: [.init(position: .single, source: .codex, usedPercent: 17, quotaLabel: "周额度", connectionState: .connected)],
            isAIMonitorEnabled: true, isRecording: false, recordingSourceMode: .dual, recordingElapsed: 0,
            onRefreshQuota: { refreshes.append($0) }, onOpenWorkspace: { opens += 1 }
        ))
        let panel = NonActivatingPanel(contentRect: .init(origin: .init(x: -50000, y: -50000), size: host.fittingSize),
                                       styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        defer { panel.close() }
        panel.alphaValue = 0
        panel.ignoresMouseEvents = true
        panel.contentView = host
        panel.orderBack(nil)
        host.layoutSubtreeIfNeeded()
        func click(_ point: NSPoint) throws {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = try #require(NSEvent.mouseEvent(
                    with: type, location: host.convert(point, to: nil), modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                    context: nil, eventNumber: 1, clickCount: 1, pressure: 1
                ))
                panel.sendEvent(event)
            }
        }
        try click(.init(x: host.bounds.maxX - 22, y: 20))
        #expect(refreshes == [.codex])
        #expect(opens == 0)
        try click(.init(x: host.bounds.midX, y: host.bounds.maxY - 10))
        #expect(refreshes == [.codex])
        #expect(opens == 1)
        #expect(!panel.isKeyWindow)
    }
}
