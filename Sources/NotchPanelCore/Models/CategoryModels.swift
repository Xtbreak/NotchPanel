import Foundation

/// 类别作用域：录音与笔记各自独立维护类别清单。
public enum ContentCategoryScope: String, Codable, Sendable, Equatable, Hashable {
    case recording
    case note

    public var defaultFallbackGroupName: String {
        switch self {
        case .recording: return "录音"
        case .note: return "默认"
        }
    }

    public var presetCategories: [String] {
        switch self {
        case .recording: return ["会议", "评审", "灵感", "备忘"]
        case .note: return ["工作", "产品", "纪要", "学习"]
        }
    }

    public static func isUnassigned(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty || trimmed == "默认" || trimmed == "录音" || trimmed == "未分类"
    }

    public static func normalizedCategoryName(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              trimmed != "全部",
              trimmed != "未分类",
              trimmed != "默认",
              trimmed != "录音" else {
            return nil
        }
        return String(trimmed.prefix(16))
    }
}

/// 持久化在 AppSettings 中的独立类别清单，支持保留空类别、预置类别、重命名与删除。
public struct CategoryPreferences: Codable, Sendable, Equatable {
    public var recordingCategories: [String]
    public var noteCategories: [String]

    public init(
        recordingCategories: [String] = ContentCategoryScope.recording.presetCategories,
        noteCategories: [String] = ContentCategoryScope.note.presetCategories
    ) {
        self.recordingCategories = Self.deduplicated(recordingCategories)
        self.noteCategories = Self.deduplicated(noteCategories)
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let rec = try c.decodeIfPresent([String].self, forKey: .recordingCategories)
        let note = try c.decodeIfPresent([String].self, forKey: .noteCategories)
        self.recordingCategories = Self.deduplicated(rec ?? ContentCategoryScope.recording.presetCategories)
        self.noteCategories = Self.deduplicated(note ?? ContentCategoryScope.note.presetCategories)
    }

    public func categories(for scope: ContentCategoryScope) -> [String] {
        switch scope {
        case .recording: return recordingCategories
        case .note: return noteCategories
        }
    }

    public mutating func setCategories(_ list: [String], for scope: ContentCategoryScope) {
        let clean = Self.deduplicated(list)
        switch scope {
        case .recording: recordingCategories = clean
        case .note: noteCategories = clean
        }
    }

    /// 合并持久化类别与现有条目中的历史类别（保留持久化顺序，历史旧类别按发现顺序追加在后）。
    public func mergedCategories(for scope: ContentCategoryScope, itemGroupNames: [String]) -> [String] {
        var result = categories(for: scope)
        var seen = Set(result)
        for raw in itemGroupNames {
            guard let name = ContentCategoryScope.normalizedCategoryName(raw), !seen.contains(name) else { continue }
            seen.insert(name)
            result.append(name)
        }
        return result
    }

    @discardableResult
    public mutating func addCategory(_ raw: String, for scope: ContentCategoryScope) -> String? {
        guard let clean = ContentCategoryScope.normalizedCategoryName(raw) else { return nil }
        var list = categories(for: scope)
        if !list.contains(clean) {
            list.append(clean)
            setCategories(list, for: scope)
        }
        return clean
    }

    @discardableResult
    public mutating func renameCategory(from oldName: String, to rawNew: String, for scope: ContentCategoryScope) -> String? {
        guard let cleanNew = ContentCategoryScope.normalizedCategoryName(rawNew),
              cleanNew != oldName else { return nil }
        var list = categories(for: scope)
        if let idx = list.firstIndex(of: oldName) {
            list[idx] = cleanNew
        } else {
            list.append(cleanNew)
        }
        setCategories(list, for: scope)
        return cleanNew
    }

    public mutating func removeCategory(_ name: String, for scope: ContentCategoryScope) {
        var list = categories(for: scope)
        list.removeAll { $0 == name }
        setCategories(list, for: scope)
    }

    private static func deduplicated(_ raw: [String]) -> [String] {
        var out: [String] = []
        var seen: Set<String> = []
        for item in raw {
            guard let clean = ContentCategoryScope.normalizedCategoryName(item), !seen.contains(clean) else { continue }
            seen.insert(clean)
            out.append(clean)
        }
        return out
    }
}
