import AppKit
import SwiftUI
@testable import NotchPanelUI
import Testing

@MainActor
@Suite("NotchScrollingTests")
struct NotchScrollingTests {
    private func firstScrollView(in view: NSView) -> NSScrollView? {
        if let scroll = view as? NSScrollView { return scroll }
        for child in view.subviews {
            if let found = firstScrollView(in: child) { return found }
        }
        return nil
    }

    @Test("列表和横向分类栏在系统常显及浮动模式下都隐藏滚动条，内容仍能滚动")
    func hiddenIndicators() throws {
        for axis in [Axis.Set.vertical, .horizontal] {
            let vertical = axis == .vertical
            let host = NSHostingView(rootView: ScrollView(axis) {
                Color.clear.frame(width: vertical ? 120 : 500, height: vertical ? 500 : 120)
            }.notchScroll(axis))
            host.sizingOptions = []
            host.frame = NSRect(x: 0, y: 0, width: 120, height: 120)
            host.layoutSubtreeIfNeeded()
            let scroll = try #require(firstScrollView(in: host))
            for style in [NSScroller.Style.legacy, .overlay] {
                scroll.scrollerStyle = style
                scroll.layoutSubtreeIfNeeded()
                let clip = scroll.contentView
                #expect(!scroll.hasHorizontalScroller && !scroll.hasVerticalScroller)
                #expect(clip.bounds.size == host.bounds.size)
                let point = vertical ? CGPoint(x: 0, y: 100) : CGPoint(x: 100, y: 0)
                clip.scroll(to: point)
                scroll.reflectScrolledClipView(clip)
                #expect(clip.bounds.origin == point)
                clip.scroll(to: .zero)
            }
        }
    }

    @Test("原生编辑器隐藏两轴滚动条并保留系统样式")
    func nativeEditors() {
        for style in [NSScroller.Style.legacy, .overlay] {
            for view in [NSScrollView(), NSTextView.scrollableTextView()] {
                view.scrollerStyle = style
                view.configureNotchEditorScrolling()
                #expect(view.scrollerStyle == style)
                #expect(!view.hasVerticalScroller)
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
