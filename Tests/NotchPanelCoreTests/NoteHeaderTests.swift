import AppKit
import NotchPanelCore
@testable import NotchPanelUI
import SwiftUI
import Testing

@MainActor
struct NoteHeaderTests {
    @Test("标题仅在手动重命名和新建时出现，提交不改 Markdown，取消及切换不串笔记", .serialized, arguments: [610, 840])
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
        let host = NSHostingView(rootView: NotesWorkspaceView(store: store))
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
        try await waitFor { views(host).contains { ($0 as? NotchHelpAnchor)?.message == "重命名笔记" } }
        let body = try #require(views(host).compactMap { $0 as? LiveMarkdownNSTextView }.first)
        #expect(body.string == first.content)
        #expect(!views(host).contains { ($0 as? NotchHelpAnchor)?.message == first.title })
        let position = body.convert(body.bounds, to: nil)
        try click("重命名笔记")
        try await waitFor { field()?.string == first.title }
        let input = try #require(field())
        #expect(body.convert(body.bounds, to: nil) == position)
        input.insertText("确认稿", replacementRange: NSRange(location: 0, length: first.title.utf16.count))
        input.insertNewline(nil)
        try await waitFor { field() == nil && store.notes[0].title == "确认稿" }
        #expect(store.notes[0].content == first.content)
        #expect(views(host).contains { $0 === body })

        try click("重命名笔记")
        try await waitFor { field()?.string == "确认稿" }
        let cancel = try #require(field())
        cancel.insertText("不要这个", replacementRange: NSRange(location: 0, length: 3))
        let escape = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber, context: nil,
            characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53))
        cancel.keyDown(with: escape)
        try await waitFor { field() == nil }
        #expect(store.notes[0].title == "确认稿")

        try click("重命名笔记")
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
    }
}
