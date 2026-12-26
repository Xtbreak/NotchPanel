import Foundation
import NotchPanelCore
import Observation

/// 每个待办格独立持有输入。切换页面不销毁草稿，退出时不落盘。
@MainActor
@Observable
final class TodoComposerDraft {
    var text = ""
    private(set) var deadline: Date? = TodoItem.defaultDeadline()
    private(set) var hasCustomDeadline = false

    func chooseDeadline(_ date: Date?) {
        deadline = date
        hasCustomDeadline = true
    }

    func refreshDefault(at now: Date = Date()) {
        guard !hasCustomDeadline else { return }
        let current = TodoItem.defaultDeadline(from: now)
        if current != deadline { deadline = current }
    }

    func submit(at now: Date = Date(), add: (String, Date?) -> Void) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let current = TodoItem.defaultDeadline(from: now)
        add(trimmed, hasCustomDeadline ? deadline : current)
        text = ""
        hasCustomDeadline = false
        deadline = current
    }
}
