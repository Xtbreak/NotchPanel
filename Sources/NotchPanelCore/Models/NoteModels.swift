import Foundation

public struct NoteItem: Identifiable, Codable, Sendable, Equatable {
    public var id: UUID
    public var title: String
    public var groupName: String
    public var content: String
    public var createdAt: Date
    public var updatedAt: Date
    public var isArchived: Bool

    public init(
        id: UUID = UUID(),
        title: String = "未命名笔记",
        groupName: String = "默认",
        content: String = "",
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        isArchived: Bool = false
    ) {
        self.id = id
        self.title = title
        self.groupName = groupName
        self.content = content
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.isArchived = isArchived
    }
}
