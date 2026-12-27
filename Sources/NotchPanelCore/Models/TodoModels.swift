import Foundation

public enum TodoPriority: String, CaseIterable, Identifiable, Codable, Sendable, Hashable {
    case p0 = "P0"
    case p1 = "P1"
    case p2 = "P2"
    case p3 = "P3"

    public var id: String { rawValue }

    public var defaultCategoryName: String {
        switch self {
        case .p0: return "重要紧急"
        case .p1: return "重点推进"
        case .p2: return "近期安排"
        case .p3: return "随手备忘"
        }
    }
}

public struct TodoItem: Identifiable, Codable, Sendable, Equatable {
    public var id: UUID
    public var priority: TodoPriority
    public var text: String
    public var isDone: Bool
    public var createdAt: Date
    public var deadline: Date?
    public var remindedAt: Date?

    public init(
        id: UUID = UUID(),
        priority: TodoPriority,
        text: String,
        isDone: Bool = false,
        createdAt: Date = Date(),
        deadline: Date? = nil,
        remindedAt: Date? = nil
    ) {
        self.id = id
        self.priority = priority
        self.text = text
        self.isDone = isDone
        self.createdAt = createdAt
        self.deadline = deadline
        self.remindedAt = remindedAt
    }

    /// 默认截止时间：当天 23:30（本地时区）
    public static func defaultDeadline(from reference: Date = Date(), calendar: Calendar = .current) -> Date {
        var comps = calendar.dateComponents([.year, .month, .day], from: reference)
        comps.hour = 23
        comps.minute = 30
        comps.second = 0
        return calendar.date(from: comps) ?? reference
    }
}

public struct TodoInboxImportEvent: Sendable, Equatable {
    public let importedCount: Int
    public let skippedCount: Int
    public let sourceFileName: String

    public init(importedCount: Int, skippedCount: Int, sourceFileName: String) {
        self.importedCount = importedCount
        self.skippedCount = skippedCount
        self.sourceFileName = sourceFileName
    }
}

public struct TodoBoardSnapshot: Codable, Sendable, Equatable {
    public var categoryNames: [TodoPriority: String]
    public var items: [TodoItem]

    // 兼容旧的 loadAll → 修改 → save 调用链。基线与数据共享写时复制缓冲，不进入编码或相等性比较。
    private struct Origin: Sendable {
        let names: [TodoPriority: String]
        let items: [TodoItem]
    }
    private var origin: Origin?
    private enum CodingKeys: String, CodingKey { case categoryNames, items }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.items == rhs.items && lhs.categoryNames == rhs.categoryNames
    }

    public func trackingChanges() -> Self {
        var copy = self
        copy.origin = Origin(names: categoryNames, items: items)
        return copy
    }

    public var readSnapshot: Self? {
        origin.map { Self(categoryNames: $0.names, items: $0.items) }
    }

    public init(
        categoryNames: [TodoPriority: String] = TodoBoardSnapshot.defaultCategoryNames,
        items: [TodoItem] = []
    ) {
        self.categoryNames = categoryNames
        self.items = items
    }

    public static var defaultCategoryNames: [TodoPriority: String] {
        Dictionary(uniqueKeysWithValues: TodoPriority.allCases.map { ($0, $0.defaultCategoryName) })
    }

    public func categoryName(for priority: TodoPriority) -> String {
        let name = categoryNames[priority]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return name.isEmpty ? priority.defaultCategoryName : name
    }
}

public struct TodoReminderEvent: Identifiable, Sendable, Equatable {
    public var id: UUID { item.id }
    public let item: TodoItem
    public let categoryName: String

    public init(item: TodoItem, categoryName: String) {
        self.item = item
        self.categoryName = categoryName
    }
}

public enum TodoMergeError: LocalizedError {
    case conflict

    public var errorDescription: String? { "待办已在其他位置修改，请核对后重试" }
}

public extension TodoBoardSnapshot {
    /// self 为最新数据。仅应用相对 base 的本地修改，同时保留另一写入者新增、删除或更新的项。
    func merging(_ local: Self, replacing base: Self) throws -> Self {
        if self == base || self == local { return local }
        if local == base { return self }

        func index(_ board: Self) throws -> [UUID: TodoItem] {
            var result: [UUID: TodoItem] = [:]
            for item in board.items {
                guard result.updateValue(item, forKey: item.id) == nil else { throw TodoMergeError.conflict }
            }
            return result
        }

        let old = try index(base)
        let draft = try index(local)
        let current = try index(self)
        var result = self
        for priority in TodoPriority.allCases where local.categoryNames[priority] != base.categoryNames[priority] {
            guard categoryNames[priority] == base.categoryNames[priority]
                    || categoryNames[priority] == local.categoryNames[priority] else { throw TodoMergeError.conflict }
            result.categoryNames[priority] = local.categoryNames[priority]
        }
        for id in Set(old.keys).union(draft.keys) where old[id] != draft[id] {
            guard current[id] == old[id] || current[id] == draft[id] else { throw TodoMergeError.conflict }
        }

        // 收件箱向末尾追加，保留并发编辑后的当前顺序。手动创建则在最前面，新导入行保留在末尾。
        if local.items.starts(with: base.items) {
            result.items.append(contentsOf: local.items.dropFirst(base.items.count).filter { current[$0.id] == nil })
        } else {
            result.items = local.items.compactMap { old[$0.id] == $0 ? current[$0.id] : $0 }
            result.items.append(contentsOf: items.filter { old[$0.id] == nil && draft[$0.id] == nil })
        }
        return result
    }
}
