import AppKit
import NotchPanelCore
@testable import NotchPanelUI
import SwiftUI
import Testing

@MainActor
struct NoteHeaderTests {
    @Test("笔记与录音常驻标题均可点击重命名，提交、取消和切换保留原文", .serialized, arguments: [610, 840])
    func rename(width: Int) async throws {
        _ = NSApplication.shared
        let store = AppStore(services: MockServiceContainer.makeDefault())
        defer { store.shutdown() }
        let first = NoteItem(title: "原名", groupName: "会议纪要", content: "# 原名\n\n正文")
        let second = NoteItem(title: "第二篇", content: "无标题段落")
        store.notes = [first, second]
        store.selectedNoteID = first.id
        store.selectedTab = .notes
        store.isWorkspaceExpanded = true
        let host = NSHostingView(rootView: AnyView(NotesWorkspaceView(store: store)))
        host.sizingOptions = []
        let panel = NSPanel(contentRect: NSRect(x: -50000, y: -50000, width: width, height: 330),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.alphaValue = 0
        panel.ignoresMouseEvents = true
        panel.contentView = host
        defer { panel.close() }
        panel.orderBack(nil)
        func views(_ root: NSView) -> [NSView] { [root] + root.subviews.flatMap(views) }
        func field() -> NSTextView? {
            guard let editor = panel.firstResponder as? NSTextView, editor.isFieldEditor else { return nil }
            return editor
        }
        func waitFor(at location: SourceLocation = #_sourceLocation, _ condition: () -> Bool) async throws {
            let deadline = ContinuousClock.now + .seconds(3)
            repeat {
                host.layoutSubtreeIfNeeded()
                if condition() { return }
                try await Task.sleep(for: .milliseconds(15))
            } while ContinuousClock.now < deadline
            try #require(condition(), sourceLocation: location)
        }
        func click(_ label: String) throws {
            let anchor = try #require(views(host).compactMap { $0 as? NotchHelpAnchor }.first {
                $0.message.hasPrefix(label) && !$0.visibleRect.isEmpty
            })
            let rect = anchor.convert(anchor.visibleRect, to: nil)
            let point = NSPoint(x: rect.midX, y: rect.midY)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = try #require(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber, context: nil,
                    eventNumber: 1, clickCount: 1, pressure: 1))
                panel.sendEvent(event)
            }
        }
        func hasHelp(_ text: String) -> Bool {
            views(host).contains { ($0 as? NotchHelpAnchor)?.message == text && !$0.visibleRect.isEmpty }
        }
        try await waitFor { hasHelp("原名 · 点击修改标题") && hasHelp("更多操作") }
        let body = try #require(views(host).compactMap { $0 as? LiveMarkdownNSTextView }.first)
        #expect(body.string == first.content)
        let layout = try #require(body.liveLayoutManager)
        let storage = try #require(body.textStorage)
        #expect(layout.isHiddenCharacter(at: 2, in: storage))
        try click("源码模式")
        try await waitFor { layout.isSourceMode && hasHelp("退出源码模式 (⌘/)") }
        #expect(!layout.isHiddenCharacter(at: 2, in: storage))
        #expect(body.string == first.content)
        try click("退出源码模式")
        try await waitFor { !layout.isSourceMode && layout.isHiddenCharacter(at: 2, in: storage) }
        #expect(store.notes[0] == first)
        let position = body.convert(body.bounds, to: nil)
        try click("原名 · 点击修改标题")
        try await waitFor { field()?.string == first.title }
        let input = try #require(field())
        #expect(body.convert(body.bounds, to: nil) == position)
        input.insertText("确认稿", replacementRange: NSRange(location: 0, length: first.title.utf16.count))
        input.insertNewline(nil)
        try await waitFor { field() == nil && store.notes[0].title == "确认稿" }
        #expect(store.notes[0].content == first.content)
        #expect(views(host).contains { $0 === body })
        try await waitFor { !layout.isHiddenCharacter(at: 2, in: storage) && hasHelp("确认稿 · 点击修改标题") }

        try click("确认稿 · 点击修改标题")
        try await waitFor { field()?.string == "确认稿" }
        let cancel = try #require(field())
        cancel.insertText("不要这个", replacementRange: NSRange(location: 0, length: 3))
        let escape = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber, context: nil,
            characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53))
        cancel.keyDown(with: escape)
        try await waitFor { field() == nil }
        #expect(store.notes[0].title == "确认稿")

        try click("确认稿 · 点击修改标题")
        try await waitFor { field()?.string == "确认稿" }
        field()?.insertText("最终稿", replacementRange: NSRange(location: 0, length: 3))
        store.selectNote(id: second.id)
        try await waitFor { body.string == second.content && store.notes[0].title == "最终稿" }
        #expect(store.notes[1] == second)
        #expect(field() == nil)
        try click("新建笔记 (")
        try await waitFor { field()?.string == "新建笔记" && store.notes.count == 3 }
        #expect(store.notes.first?.id == store.selectedNoteID)
        #expect(store.notes[1].content == first.content)

        let item = RecordingItem(title: "录音原名", groupName: "会议纪要",
                                 relativeAudioPath: "demo.m4a", durationSeconds: 30,
                                 sourceMode: .dual, transcript: "保留录音原文")
        store.recordings = [item]
        store.selectedRecordingID = item.id
        store.selectedTab = .recordings
        host.rootView = AnyView(RecordingsWorkspaceView(store: store))
        try await waitFor { hasHelp("录音原名 · 点击修改标题") && hasHelp("更多操作") }
        try click("录音原名 · 点击修改标题")
        try await waitFor { field()?.string == item.title }
        field()?.insertText("录音定稿", replacementRange: NSRange(location: 0, length: item.title.utf16.count))
        field()?.insertNewline(nil)
        try await waitFor { field() == nil && hasHelp("录音定稿 · 点击修改标题") }
        try click("录音定稿 · 点击修改标题")
        try await waitFor { field()?.string == "录音定稿" }
        field()?.insertText("取消", replacementRange: NSRange(location: 0, length: 4))
        field()?.keyDown(with: escape)
        try await waitFor { field() == nil }
        #expect(store.recordings[0].title == "录音定稿")
        #expect(store.recordings[0].transcript == item.transcript)
        try click("选择总结样式")
        try await waitFor { store.summarizingRecordingID == item.id }
    }
}
