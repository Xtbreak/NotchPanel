import AppKit
import NotchPanelCore
@testable import NotchPanelUI
import SwiftUI
import Testing

@MainActor
struct NotesArrivalTests {
    @Test("首条与连续插入触发动效，初次打开、筛选、改名、排序、删除和减少动态效果不触发")
    func insertionOnly() {
        let a = NoteItem(title: "甲")
        let b = NoteItem(title: "乙")
        let empty = NotesArrival([])
        let first = NotesArrival([a])
        let next = NotesArrival([b, a])
        #expect(first.shouldAnimate(after: empty, visibleFirst: a.id, reduceMotion: false))
        #expect(next.shouldAnimate(after: first, visibleFirst: b.id, reduceMotion: false))
        #expect(!next.shouldAnimate(after: nil, visibleFirst: b.id, reduceMotion: false))
        #expect(!next.shouldAnimate(after: first, visibleFirst: a.id, reduceMotion: false))
        #expect(!next.shouldAnimate(after: next, visibleFirst: b.id, reduceMotion: false))
        #expect(!next.shouldAnimate(after: first, visibleFirst: b.id, reduceMotion: true))
        #expect(!first.shouldAnimate(after: next, visibleFirst: a.id, reduceMotion: false))
        #expect(!next.shouldAnimate(after: NotesArrival([a, b]), visibleFirst: b.id, reduceMotion: false))
        var edited = b
        edited.title = "新标题"
        #expect(next == NotesArrival([edited, a]))
    }

    @Test("后台插入不影响已有编辑器及光标，连续新建不会重建正文视图", arguments: [610, 840])
    func editorStaysMounted(width: Int) throws {
        let store = AppStore(services: MockServiceContainer.makeDefault())
        defer { store.shutdown() }
        let original = NoteItem(title: "正在编辑", content: "保持光标位置")
        store.notes = [original]
        store.selectedNoteID = original.id
        store.selectedTab = .notes
        store.isWorkspaceExpanded = true

        let panel = NSPanel(contentRect: NSRect(x: -50000, y: -50000, width: width, height: 320),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        defer { panel.close() }
        let host = NSHostingView(rootView: NotesWorkspaceView(store: store))
        host.sizingOptions = []
        panel.contentView = host
        host.layoutSubtreeIfNeeded()
        func editor(in view: NSView) -> LiveMarkdownNSTextView? {
            if let editor = view as? LiveMarkdownNSTextView { return editor }
            for child in view.subviews {
                if let editor = editor(in: child) { return editor }
            }
            return nil
        }
        let text = try #require(editor(in: host))
        try #require(panel.makeFirstResponder(text))
        let caret = NSRange(location: 2, length: 0)
        text.setSelectedRange(caret)
        store.notes.insert(NoteItem(title: "后台总结"), at: 0)
        host.layoutSubtreeIfNeeded()
        #expect(store.selectedNoteID == original.id)
        #expect(panel.firstResponder === text)
        #expect(text.selectedRange() == caret)
        #expect(text.string == original.content)
        for _ in 0..<3 {
            store.createNote(inCategory: "工作")
            host.layoutSubtreeIfNeeded()
            #expect(store.selectedNoteID == store.notes.first?.id)
            #expect(editor(in: host) === text)
        }
    }
}
