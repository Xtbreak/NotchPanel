import Foundation
import NotchPanelCore

/// 录音与笔记独立类别管理扩展：
/// - 支持独立预设类别、保留空类别、重命名批量同步与安全删除（原条目回落未分类，绝不误删）
extension AppStore {
    public var recordingCategories: [String] {
        settings.categories.mergedCategories(for: .recording, itemGroupNames: recordings.map(\.groupName))
    }

    public var noteCategories: [String] {
        settings.categories.mergedCategories(for: .note, itemGroupNames: notes.map(\.groupName))
    }

    public func categories(for scope: ContentCategoryScope) -> [String] {
        switch scope {
        case .recording: return recordingCategories
        case .note: return noteCategories
        }
    }

    public func itemCount(inCategory category: String?, scope: ContentCategoryScope) -> Int {
        switch scope {
        case .recording:
            guard let category else { return recordings.count }
            if category.isEmpty {
                return recordings.filter { ContentCategoryScope.isUnassigned($0.groupName) }.count
            }
            return recordings.filter { $0.groupName.trimmingCharacters(in: .whitespacesAndNewlines) == category }.count
        case .note:
            guard let category else { return notes.count }
            if category.isEmpty {
                return notes.filter { ContentCategoryScope.isUnassigned($0.groupName) }.count
            }
            return notes.filter { $0.groupName.trimmingCharacters(in: .whitespacesAndNewlines) == category }.count
        }
    }

    public func createNote(inCategory category: String?) {
        flushPendingNoteSaves()
        let resolvedGroup = category.flatMap { ContentCategoryScope.normalizedCategoryName($0) }
            ?? ContentCategoryScope.note.defaultFallbackGroupName
        let note = NoteItem(title: "新建笔记", groupName: resolvedGroup, content: "")
        notes.insert(note, at: 0)
        selectedNoteID = note.id
        if let clean = ContentCategoryScope.normalizedCategoryName(resolvedGroup) {
            ensureCategoryPersisted(clean, scope: .note)
        }
        scheduleNoteSave(id: note.id, immediate: true)
    }

    public func assignNoteCategory(id: UUID, category: String?) {
        let target: String
        if let raw = category, let clean = ContentCategoryScope.normalizedCategoryName(raw) {
            target = clean
            ensureCategoryPersisted(clean, scope: .note)
        } else {
            target = ContentCategoryScope.note.defaultFallbackGroupName
        }
        updateNoteGroup(id: id, groupName: target)
    }

    public func assignRecordingCategory(id: UUID, category: String?) {
        guard let idx = recordings.firstIndex(where: { $0.id == id }) else { return }
        let target: String
        if let raw = category, let clean = ContentCategoryScope.normalizedCategoryName(raw) {
            target = clean
            ensureCategoryPersisted(clean, scope: .recording)
        } else {
            target = ContentCategoryScope.recording.defaultFallbackGroupName
        }
        guard recordings[idx].groupName != target else { return }
        recordings[idx].groupName = target
        let updated = recordings[idx]
        Task { try? await services.recordingStore.upsert(updated) }
    }

    @discardableResult
    public func addCategory(_ rawName: String, scope: ContentCategoryScope) -> String? {
        guard let clean = ContentCategoryScope.normalizedCategoryName(rawName) else {
            showNotice("类别名称无效或不可使用保留词")
            return nil
        }
        var next = settings
        let existed = next.categories.categories(for: scope).contains(clean)
        _ = next.categories.addCategory(clean, for: scope)
        saveSettings(next)
        if !existed {
            showNotice("已创建类别「\(clean)」")
        }
        return clean
    }

    @discardableResult
    public func renameCategory(from oldName: String, to rawNewName: String, scope: ContentCategoryScope) -> String? {
        guard let cleanNew = ContentCategoryScope.normalizedCategoryName(rawNewName) else {
            showNotice("类别名称无效或不可使用保留词")
            return nil
        }
        guard cleanNew != oldName else { return cleanNew }

        var next = settings
        _ = next.categories.renameCategory(from: oldName, to: cleanNew, for: scope)
        saveSettings(next)

        switch scope {
        case .recording:
            var changed: [RecordingItem] = []
            for i in recordings.indices where recordings[i].groupName.trimmingCharacters(in: .whitespacesAndNewlines) == oldName {
                recordings[i].groupName = cleanNew
                changed.append(recordings[i])
            }
            if !changed.isEmpty {
                Task {
                    for item in changed { try? await services.recordingStore.upsert(item) }
                }
            }
        case .note:
            var changedIDs: [UUID] = []
            for i in notes.indices where notes[i].groupName.trimmingCharacters(in: .whitespacesAndNewlines) == oldName {
                notes[i].groupName = cleanNew
                notes[i].updatedAt = Date()
                changedIDs.append(notes[i].id)
            }
            for id in changedIDs {
                scheduleNoteSave(id: id, immediate: true)
            }
        }
        showNotice("已将类别重命名为「\(cleanNew)」")
        return cleanNew
    }

    public func deleteCategory(_ name: String, scope: ContentCategoryScope) {
        var next = settings
        next.categories.removeCategory(name, for: scope)
        saveSettings(next)

        let fallback = scope.defaultFallbackGroupName
        switch scope {
        case .recording:
            var changed: [RecordingItem] = []
            for i in recordings.indices where recordings[i].groupName.trimmingCharacters(in: .whitespacesAndNewlines) == name {
                recordings[i].groupName = fallback
                changed.append(recordings[i])
            }
            if !changed.isEmpty {
                Task {
                    for item in changed { try? await services.recordingStore.upsert(item) }
                }
            }
        case .note:
            var changedIDs: [UUID] = []
            for i in notes.indices where notes[i].groupName.trimmingCharacters(in: .whitespacesAndNewlines) == name {
                notes[i].groupName = fallback
                notes[i].updatedAt = Date()
                changedIDs.append(notes[i].id)
            }
            for id in changedIDs {
                scheduleNoteSave(id: id, immediate: true)
            }
        }
        showNotice("已删除类别「\(name)」，原有内容已保留为未分类")
    }

    func ensureCategoryPersisted(_ rawName: String, scope: ContentCategoryScope) {
        guard let clean = ContentCategoryScope.normalizedCategoryName(rawName) else { return }
        if !settings.categories.categories(for: scope).contains(clean) {
            var next = settings
            _ = next.categories.addCategory(clean, for: scope)
            saveSettings(next)
        }
    }
}
