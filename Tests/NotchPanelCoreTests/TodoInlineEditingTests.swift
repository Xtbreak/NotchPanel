import AppKit
import NotchPanelCore
@testable import NotchPanelUI
import SwiftUI
import Testing

@MainActor
@Suite(.serialized)
struct TodoInlineEditingTests {
    enum Finish: CaseIterable {
        case blank, otherCard, checkAnother, enter, escape, empty, switchTab, collapse, changeDeadline
        case inside, unmodified, composition, immediateQuit
    }

    @Test("行内编辑仅在结束时保存，保留原截止和提醒，外点仍执行目标操作", arguments: Finish.allCases)
    func finishEditing(_ finish: Finish) async throws {
        _ = NSApplication.shared
        let store = AppStore(services: MockServiceContainer.makeDefault())
        defer { store.shutdown() }
        let due = Date(timeIntervalSince1970: 1_735_689_600)
        let original = TodoItem(priority: .p2, text: " ** 待编辑 ** ", deadline: due, remindedAt: due)
        let other = TodoItem(priority: .p0, text: "另一条")
        try await store.services.todoStore.save(TodoBoardSnapshot(items: [original, other]))
        await store.reloadTodos()
        store.selectedTab = .todo
        store.isWorkspaceExpanded = true
        let geometry = NotchGeometrySnapshot.calculate(
            screenFrame: CGRect(x: 0, y: 0, width: 864, height: 480),
            auxiliaryTopLeft: nil, auxiliaryTopRight: nil
        )
        let frame = geometry.workspacePanelFrame(width: 840, height: 468)
        let host = NSHostingView(rootView: WorkspaceRootView(store: store, geometry: geometry, panelFrame: frame))
        host.sizingOptions = []
        let panel = NonActivatingPanel(
            contentRect: NSRect(origin: NSPoint(x: -50000, y: -50000), size: frame.size),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
        )
        panel.isReleasedWhenClosed = false
        panel.alphaValue = 0
        panel.ignoresMouseEvents = true
        panel.contentView = host
        defer { panel.close() }
        panel.orderBack(nil)
        host.layoutSubtreeIfNeeded()

        func anchor(_ text: String, in view: NSView) -> NSView? {
            if let area = view as? NotchHelpAnchor, area.message == text { return area }
            for child in view.subviews {
                if let found = anchor(text, in: child) { return found }
            }
            return nil
        }
        func center(_ text: String) throws -> NSPoint {
            let view = try #require(anchor(text, in: host))
            return view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
        }
        func click(_ point: NSPoint, twice: Bool = false) throws {
            // 只向不能成为键盘窗口的离屏面板传本地事件。
            try #require(!panel.canBecomeKey && !panel.isKeyWindow)
            for count in 1...(twice ? 2 : 1) {
                for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    let event = try #require(NSEvent.mouseEvent(
                        with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                        windowNumber: panel.windowNumber, context: nil, eventNumber: count, clickCount: count, pressure: 1
                    ))
                    panel.sendEvent(event)
                }
            }
        }
        func waitForEdit(_ editing: Bool) async throws {
            for _ in 0..<60 {
                host.layoutSubtreeIfNeeded()
                if editing ? panel.firstResponder is NSTextView : panel.inlineEditRegion == nil { return }
                try await Task.sleep(for: .milliseconds(10))
            }
            Issue.record("待办编辑框没有按预期打开或关闭")
        }
        let row = try center(original.text)
        let blank = NSPoint(x: row.x, y: row.y - 52)
        try click(row, twice: true)
        try await waitForEdit(true)
        let editor = try #require(panel.firstResponder as? NSTextView)
        try #require(editor.string == original.text)
        let changed = "第二版 📝"
        let range = NSRange(location: 0, length: editor.string.utf16.count)
        if finish == .composition {
            editor.setMarkedText("pin", selectedRange: NSRange(location: 3, length: 0), replacementRange: range)
            try #require(editor.hasMarkedText())
            host.layoutSubtreeIfNeeded()
            #expect(store.todoBoard.items.first == original)
            editor.insertText(changed, replacementRange: editor.markedRange())
        } else if finish != .unmodified {
            editor.insertText(finish == .empty ? "   " : "  \(changed)  ", replacementRange: range)
        }
        host.layoutSubtreeIfNeeded()
        try #require(panel.inlineEditRegion != nil)
        #expect(store.todoBoard.items.first == original)

        var expected = original
        if ![.escape, .empty, .unmodified].contains(finish) { expected.text = changed }
        switch finish {
        case .blank, .empty, .unmodified, .composition: try click(blank)
        case .inside:
            let region = try #require(panel.inlineEditRegion)
            try click(region.convert(NSPoint(x: 2, y: 2), to: nil))
            host.layoutSubtreeIfNeeded()
            #expect(panel.firstResponder === editor)
            #expect(store.todoBoard.items.first == original)
            try click(blank)
        case .otherCard: try click(NSPoint(x: blank.x + frame.width / 2, y: blank.y))
        case .checkAnother: try click(center("标为已完成"))
        case .enter: editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        case .escape: editor.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        case .switchTab: store.selectedTab = .notes
        case .collapse: store.collapseWorkspace()
        case .immediateQuit:
            try #require(panel.makeFirstResponder(nil))
            #expect(await store.prepareForTermination())
        case .changeDeadline:
            store.updateTodoDeadline(id: original.id, deadline: nil)
            expected.deadline = nil
            expected.remindedAt = nil
            try click(blank)
        }
        try await waitForEdit(false)
        await store.writes.drain()
        let saved = try await store.services.todoStore.loadAll()
        #expect(saved.items.first { $0.id == original.id } == expected)
        #expect(saved.items.first { $0.id == other.id }?.isDone == (finish == .checkAnother))
        #expect(saved.items.count == 2)
        #expect(store.todoBoard == saved)
    }

    @Test("重复编辑同一条，旧的失焦回调和延迟确认的日期不会覆盖新文本")
    func delayedEvents() async throws {
        let store = AppStore(services: MockServiceContainer.makeDefault())
        defer { store.shutdown() }
        await store.reloadTodos()
        let original = try #require(store.todoBoard.items.first)
        let abandoned = store.beginTodoEdit(original)
        abandoned.text = "放弃"
        store.finishTodoEdit(abandoned, save: false)
        let latest = store.beginTodoEdit(original)
        latest.text = "保留"
        store.finishTodoEdit(abandoned)
        #expect(store.editingTodo === latest)
        store.finishTodoEdit(latest)
        store.updateTodoDeadline(id: original.id, deadline: nil)
        await store.writes.drain()
        let saved = try await store.services.todoStore.loadAll()
        let item = try #require(saved.items.first { $0.id == original.id })
        #expect(item.text == "保留")
        #expect(item.deadline == nil)
    }
}
