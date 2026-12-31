import AppKit
import NotchPanelCore
@testable import NotchPanelUI
import SwiftUI
import Testing

@MainActor
struct ClipboardTileRenderingTests {
    @Test("白色缩略图底栏为纯色，圆角不漏白，键盘焦点可见", arguments: [false, true])
    func imageFooter(focused: Bool) async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: url) }
        let source = try #require(CGContext(data: nil, width: 32, height: 32, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        source.setFillColor(CGColor(gray: 1, alpha: 1))
        source.fill(CGRect(x: 0, y: 0, width: 32, height: 32))
        let bitmap = NSBitmapImageRep(cgImage: try #require(source.makeImage()))
        try #require(bitmap.representation(using: .png, properties: [:])).write(to: url)

        let tile = ClipboardGridTile(
            item: ClipboardItem(kind: .image, sourceAppName: "Test"),
            imageURL: url, isKeyboardFocused: focused, autoPaste: false,
            onSelect: {}, onPreview: {}, onTogglePin: {}, onToggleFavorite: {}, onEditFavorite: {}, onDelete: {}
        )
        let host = NSHostingView(rootView: tile.frame(width: 158).background(NotchPalette.canvas))
        host.sizingOptions = []
        let panel = NSPanel(contentRect: CGRect(x: 0, y: 0, width: 158, height: 112),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        defer { panel.close() }
        panel.contentView = host
        let image = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        let w = image.pixelsWide, h = image.pixelsHigh
        func color(_ x: Int, _ y: Int) throws -> NSColor {
            try #require(image.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
        }
        // 在未上屏的宿主中等待 ImageIO 完成，不能让加载占位符通过检查。
        let deadline = ContinuousClock.now + .seconds(3)
        repeat {
            host.layoutSubtreeIfNeeded()
            host.cacheDisplay(in: host.bounds, to: image)
            if try color(w / 2, h / 3).greenComponent > 0.95 { break }
            try await Task.sleep(for: .milliseconds(20))
        } while ContinuousClock.now < deadline
        try #require(color(w / 2, h / 3).greenComponent > 0.95)
        let scale = h / 112
        // 在来源和时间之间采样，检查底栏实色以及上方原图未被压暗。
        let fill = try color(w / 2, h - 10 * scale)
        #expect(fill.greenComponent < 0.2)
        for y in [4, 16, 22] {
            #expect(try color(w / 2, h - y * scale) == fill)
        }
        #expect(try color(w / 2, h - 34 * scale).greenComponent > 0.95)
        let edge = try color(w / 2, h - 1)
        if focused {
            #expect(edge.blueComponent > 0.85 && edge.redComponent < 0.5)
        } else {
            #expect(edge.greenComponent < 0.5)
            for x in [0, w - 1] {
                #expect(try color(x, h - 16 * scale).greenComponent < 0.75)
            }
            // 圆角处只能向深色背景过渡，不能比同一行的中间更亮。
            for y in (h - 5 * scale)..<h {
                let center = try color(w / 2, y).greenComponent
                let row = try (0..<w).map { x in try color(x, y).greenComponent }
                let peak = try #require(row.max())
                #expect(peak < 0.6)
                #expect(peak <= center + 4.0 / 255, "底边第 \(h - y) 行出现亮边")
            }
        }
    }
}
