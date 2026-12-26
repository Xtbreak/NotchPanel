import AppKit
import SwiftUI
@testable import NotchPanelUI
import Testing

@MainActor
@Suite("NotchScrollingTests")
struct NotchScrollingTests {
    @Test("浮动模式不扣空间，常显模式按系统滚动条厚度留白")
    func trackThickness() {
        #expect(NotchScrollMetrics.trackThickness(for: .overlay) == 0)
        let thickness = NotchScrollMetrics.trackThickness(for: .legacy)
        #expect(thickness > 0)
        #expect(thickness == NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy))
    }

    @Test("原生编辑器保留系统样式并启用可滚动的深色纵向轨道")
    func nativeEditors() {
        for style in [NSScroller.Style.legacy, .overlay] {
            for view in [NSScrollView(), NSTextView.scrollableTextView()] {
                view.scrollerStyle = style
                view.configureNotchEditorScrolling()
                #expect(view.scrollerStyle == style)
                #expect(view.hasVerticalScroller)
                #expect(!view.hasHorizontalScroller)
                #expect(view.autohidesScrollers)
                #expect(!view.drawsBackground)
                #expect(view.borderType == .noBorder)
                #expect(view.appearance?.name == .darkAqua)
            }
        }
    }

    @Test("长提示词在首次拖到底后能看见最后一行，编辑区仍能输入")
    func promptAtEnd() throws {
        let text = String(repeating: "逐行检查总结提示词与模板。\n", count: 31) + "结束"
        let size = NSSize(width: 364, height: 112)
        let host = NSHostingView(rootView: ObsidianPromptTextEditor(text: .constant(text), disabled: false))
        host.sizingOptions = []
        host.frame = NSRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()

        func firstScrollView(in view: NSView) -> NSScrollView? {
            if let scroll = view as? NSScrollView { return scroll }
            for child in view.subviews {
                if let found = firstScrollView(in: child) { return found }
            }
            return nil
        }

        let scroll = try #require(firstScrollView(in: host))
        let editor = try #require(scroll.documentView as? NSTextView)
        #expect(editor.isEditable && editor.allowsUndo)
        for style in [NSScroller.Style.legacy, .overlay] {
            scroll.scrollerStyle = style
            scroll.layoutSubtreeIfNeeded()
            let clip = scroll.contentView
            let bottom = clip.documentRect.maxY - clip.bounds.height
            #expect(clip.documentRect.height > clip.bounds.height)
            clip.scroll(to: CGPoint(x: 0, y: bottom))
            scroll.reflectScrolledClipView(clip)
            let manager = try #require(editor.layoutManager)
            let container = try #require(editor.textContainer)
            let rect = editor.visibleRect.offsetBy(dx: -editor.textContainerOrigin.x, dy: -editor.textContainerOrigin.y)
            let visible = manager.glyphRange(forBoundingRect: rect, in: container)
            #expect(NSMaxRange(visible) == manager.numberOfGlyphs)
        }
        editor.insertText("。", replacementRange: NSRange(location: text.utf16.count, length: 0))
        #expect(editor.string == text + "。")
    }
}
