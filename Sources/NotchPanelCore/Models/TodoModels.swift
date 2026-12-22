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
}

public struct TodoBoardSnapshot: Codable, Sendable, Equatable {
    public var categoryNames: [TodoPriority: String]
    public var items: [TodoItem]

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
