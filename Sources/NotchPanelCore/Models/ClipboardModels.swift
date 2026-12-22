import Foundation

public enum ClipboardContentKind: String, CaseIterable, Codable, Sendable, Equatable {
    case text
    case image
}

public struct ClipboardItem: Identifiable, Codable, Sendable, Equatable {
    public var id: UUID
    public var kind: ClipboardContentKind
    public var textContent: String?
    public var imageRelativePath: String?
    public var imagePixelWidth: Int?
    public var imagePixelHeight: Int?
    public var sourceAppName: String?
    public var createdAt: Date
    public var isPinned: Bool

    public init(
        id: UUID = UUID(),
        kind: ClipboardContentKind,
        textContent: String? = nil,
        imageRelativePath: String? = nil,
        imagePixelWidth: Int? = nil,
        imagePixelHeight: Int? = nil,
        sourceAppName: String? = nil,
        createdAt: Date = Date(),
        isPinned: Bool = false
    ) {
        self.id = id
        self.kind = kind
        self.textContent = textContent
        self.imageRelativePath = imageRelativePath
        self.imagePixelWidth = imagePixelWidth
        self.imagePixelHeight = imagePixelHeight
        self.sourceAppName = sourceAppName
        self.createdAt = createdAt
        self.isPinned = isPinned
    }

    public var previewTitle: String {
        switch kind {
        case .text:
            let collapsed = (textContent ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "\n", with: " ")
            return collapsed.isEmpty ? "(空文本)" : collapsed
        case .image:
            if let w = imagePixelWidth, let h = imagePixelHeight, w > 0, h > 0 {
                return "图片 \(w) × \(h)"
            }
            return "剪贴板图片"
        }
    }
}
