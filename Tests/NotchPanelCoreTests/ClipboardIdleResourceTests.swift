import AppKit
import NotchPanelCore
@testable import NotchPanelUI
import SwiftUI
import Testing

@MainActor
struct ClipboardIdleResourceTests {
    @Test("快速收起保留缩略图，长时间隐藏后重新加载同一地址，记录和滚动位置不变")
    func hiddenGridRestoresContents() async throws {
        _ = NSApplication.shared
        let store = AppStore(services: MockServiceContainer.makeDefault())
        defer { store.shutdown() }
        let name = UUID().uuidString + ".png"
        let file = store.services.clipboardStore.imageFileURL(for: name)
        defer { try? FileManager.default.removeItem(at: file) }
        func paint(red: CGFloat, green: CGFloat) throws {
            let context = try #require(CGContext(data: nil, width: 128, height: 96, bitsPerComponent: 8,
                bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
            context.setFillColor(CGColor(red: red, green: green, blue: 0, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: 128, height: 96))
            let image = NSBitmapImageRep(cgImage: try #require(context.makeImage()))
            try #require(image.representation(using: .png, properties: [:])).write(to: file)
        }
        try paint(red: 1, green: 0)
        let items = (0..<60).map { i in
            ClipboardItem(kind: .image, imageRelativePath: name, sourceAppName: "示例 \(i)")
        }
        store.clipboardItems = items
        store.selectedTab = .clipboard
        store.isWorkspaceExpanded = true
        let host = NSHostingView(rootView: ClipboardWorkspaceView(store: store))
        host.sizingOptions = []
        let panel = NSPanel(contentRect: CGRect(x: -50000, y: -50000, width: 840, height: 428),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.ignoresMouseEvents = true
        panel.alphaValue = 0
        panel.isReleasedWhenClosed = false
        panel.contentView = host
        defer { panel.close() }
        func open() {
            store.isWorkspaceExpanded = true
            panel.orderBack(nil)
            host.layoutSubtreeIfNeeded()
        }
        func hide() async throws {
            store.collapseWorkspace()
            try await Task.sleep(for: .milliseconds(220))
            panel.orderOut(nil)
        }
        func hasColor(green: Bool) throws -> Bool {
            host.layoutSubtreeIfNeeded()
            let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            let color = try #require(bitmap.colorAt(x: bitmap.pixelsWide / 10, y: bitmap.pixelsHigh / 5)?.usingColorSpace(.sRGB))
            return green ? color.greenComponent > 0.85 : color.redComponent > 0.85
        }
        func waitForColor(green: Bool) async throws {
            let deadline = ContinuousClock.now + .seconds(3)
            repeat {
                try await Task.sleep(for: .milliseconds(55))
                if try hasColor(green: green) { return }
            } while ContinuousClock.now < deadline
            try #require(try hasColor(green: green))
        }
        func grid(_ root: NSView) -> NSScrollView? {
            if let view = root as? NSScrollView, (view.documentView?.bounds.height ?? 0) > 600 { return view }
            for child in root.subviews {
                if let scroll = grid(child) { return scroll }
            }
            return nil
        }
        open()
        try await waitForColor(green: false)
        let scroll = try #require(grid(host))
        scroll.contentView.scroll(to: CGPoint(x: 0, y: 240))
        scroll.reflectScrolledClipView(scroll.contentView)
        try await waitForColor(green: false)
        let offset = scroll.contentView.bounds.minY
        try #require(offset > 0)
        try await hide()
        try paint(red: 0, green: 1)
        open()
        try await waitForColor(green: false)
        try await hide()
        try await Task.sleep(for: .seconds(9))
        open()
        try await waitForColor(green: true)
        #expect(grid(host) === scroll)
        #expect(abs(scroll.contentView.bounds.minY - offset) < 1)
        #expect(store.clipboardItems == items)
    }
}
