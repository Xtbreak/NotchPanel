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
    /// nil 表示未收藏，空字符串表示已收藏但尚无备注。旧记录缺少此字段时照常读取。
    public var favoriteNote: String?
    public var isFavorite: Bool { favoriteNote != nil }
    public var isProtected: Bool { isPinned || isFavorite }

    public init(
        id: UUID = UUID(),
        kind: ClipboardContentKind,
        textContent: String? = nil,
        imageRelativePath: String? = nil,
        imagePixelWidth: Int? = nil,
        imagePixelHeight: Int? = nil,
        sourceAppName: String? = nil,
        createdAt: Date = Date(),
        isPinned: Bool = false,
        favoriteNote: String? = nil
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
        self.favoriteNote = favoriteNote
    }

    /// 只有置顶改变展示位置。收藏与置顶即使重叠，也都不消耗普通历史额度。
    public static func recent(_ items: [Self], limit: Int) -> [Self] {
        var available = max(0, limit)
        let ordered = items.sorted {
            if $0.isPinned != $1.isPinned { return $0.isPinned }
            return $0.createdAt > $1.createdAt
        }
        return ordered.filter { item in
            if item.isProtected { return true }
            guard available > 0 else { return false }
            available -= 1
            return true
        }
    }

    public func matchesClipboardSearch(_ query: String) -> Bool {
        query.isEmpty || (textContent ?? previewTitle).localizedCaseInsensitiveContains(query)
            || sourceAppName?.localizedCaseInsensitiveContains(query) == true
            || favoriteNote?.localizedCaseInsensitiveContains(query) == true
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
