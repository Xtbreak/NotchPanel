import AppKit
import SwiftUI
import NotchPanelCore
@testable import NotchPanelUI
import Testing

@MainActor
struct ReminderSequenceTests {
    private func due(_ name: String, secondsAgo: Int) -> TodoItem {
        TodoItem(priority: .p2, text: name, deadline: Date().addingTimeInterval(-Double(secondsAgo)))
    }

    private func requiredFrame(_ frame: CGRect?) throws -> CGRect { try #require(frame) }

    private let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
    private var geometry: NotchGeometrySnapshot {
        .calculate(screenFrame: screen,
                   auxiliaryTopLeft: .init(x: 0, y: 950, width: 663.5, height: 32),
                   auxiliaryTopRight: .init(x: 848.5, y: 950, width: 663.5, height: 32))
    }

    private func layout(_ size: CGSize, workspace: CGRect? = nil) -> NotchReminderPlacement {
        .init(geometry: geometry, visibleFrame: .init(x: 0, y: 87, width: 1512, height: 862),
              workspace: workspace, size: size)
    }

    @Test("完成、延后、关闭均沿用首条实际位置，不经过空帧；下一批重新避让", arguments: [false, true])
    func handoff(firstMustMove: Bool) throws {
        let store = AppStore(services: MockServiceContainer.makeDefault())
        defer { store.shutdown() }
        let items = (0..<4).map { due("提醒 \($0)", secondsAgo: 10 - $0) }
        store.todoBoard.items = items
        store.triggerReminder(for: items[0].id)
        let host = NSHostingView(rootView: ReminderToastHostView(store: store, event: store.activeReminder))
        var anchor = NotchReminderAnchor()
        func frame(_ point: CGPoint) throws -> CGRect {
            host.rootView = ReminderToastHostView(store: store, event: store.activeReminder)
            host.layoutSubtreeIfNeeded()
            return try requiredFrame(anchor.resolve(batch: store.reminderBatchID, display: 1,
                                               placement: layout(host.fittingSize), pointer: point))
        }
        let normal = try #require(layout(host.fittingSize).floatingFrame(avoiding: .zero))
        let start = firstMustMove ? CGPoint(x: normal.midX, y: normal.midY) : .zero
        let first = try frame(start)
        #expect((first != normal) == firstMustMove)
        #expect(!first.contains(start))
        let complete = CGPoint(x: first.midX + 73, y: first.midY - 7)
        store.completeActiveReminder()
        try #require(store.activeReminder?.id == items[1].id)
        #expect(try frame(complete) == first)
        #expect(store.todoBoard.items[0].isDone)
        store.snoozeActiveReminder()
        try #require(store.activeReminder?.id == items[2].id)
        #expect(try frame(.init(x: first.midX + 122, y: first.midY)) == first)
        #expect(store.todoBoard.items[1].remindedAt == nil)
        #expect((store.todoBoard.items[1].deadline ?? .distantPast) > Date())
        store.dismissActiveReminder()
        try #require(store.activeReminder?.id == items[3].id)
        #expect(try frame(.init(x: first.maxX - 24, y: first.midY)) == first)
        #expect(!store.todoBoard.items[2].isDone && store.todoBoard.items[2].remindedAt != nil)
        store.completeActiveReminder()
        #expect(store.activeReminder == nil)
        #expect(store.deadlineTimerTask != nil)
        let next = due("下一批", secondsAgo: 1)
        store.todoBoard.items.append(next)
        store.triggerReminder(for: next.id)
        #expect(anchor.display(for: store.reminderBatchID) == nil)
        let pointer = CGPoint(x: normal.midX, y: normal.midY)
        #expect(try !frame(pointer).contains(pointer))
    }

    @Test("内容增高固定顶边，工作台展开或显示器被替换时重新选位")
    func changeOfGeometry() throws {
        var anchor = NotchReminderAnchor()
        let batch = UUID()
        let size = CGSize(width: 376, height: 68)
        let first = try requiredFrame(anchor.resolve(batch: batch, display: 1, placement: layout(size), pointer: .zero))
        let pointer = CGPoint(x: first.midX, y: first.midY)
        let higher = try requiredFrame(anchor.resolve(batch: batch, display: 1,
            placement: layout(.init(width: 376, height: 84)), pointer: pointer))
        #expect(higher.maxY == first.maxY && higher.midX == first.midX && higher.height == 84)
        #expect(anchor.display(for: batch) == 1)
        let workspace = geometry.workspacePanelFrame(width: 840, height: 468)
        let shifted = try requiredFrame(anchor.resolve(batch: batch, display: 1,
            placement: layout(size, workspace: workspace), pointer: pointer))
        #expect(!shifted.intersects(workspace))
        let replaced = try requiredFrame(anchor.resolve(batch: batch, display: 2,
            placement: layout(size, workspace: workspace), pointer: .init(x: shifted.midX, y: shifted.midY)))
        #expect(replaced != shifted && !replaced.intersects(workspace))
    }

    @Test("内嵌提醒同步换成下一条，结束后清空")
    func inlineHandoff() {
        let store = AppStore(services: MockServiceContainer.makeDefault())
        defer { store.shutdown() }
        let first = due("第一条", secondsAgo: 2)
        let next = due("第二条", secondsAgo: 1)
        store.todoBoard.items = [first, next]
        store.triggerReminder(for: first.id)
        store.inlineReminderID = first.id
        store.dismissActiveReminder()
        #expect(store.activeReminder?.id == next.id && store.inlineReminderID == next.id)
        store.dismissActiveReminder()
        #expect(store.activeReminder == nil && store.inlineReminderID == nil)
    }

    @Test("从待办列表勾选、改期和删除也保持同一批次，只剩未来待办时结束")
    func changesFromBoard() {
        let store = AppStore(services: MockServiceContainer.makeDefault())
        defer { store.shutdown() }
        let items = (0..<4).map { due("待办 \($0)", secondsAgo: 10 - $0) }
        store.todoBoard.items = items
        store.triggerReminder(for: items[0].id)
        let batch = store.reminderBatchID
        store.toggleTodoDone(id: items[0].id)
        #expect(store.activeReminder?.id == items[1].id)
        store.updateTodoDeadline(id: items[1].id, deadline: Date().addingTimeInterval(120))
        #expect(store.activeReminder?.id == items[2].id)
        store.deleteTodo(id: items[2].id)
        #expect(store.activeReminder?.id == items[3].id)
        #expect(store.reminderBatchID == batch)
        store.dismissActiveReminder()
        #expect(store.activeReminder == nil && store.deadlineTimerTask != nil)
    }
}
