import Foundation
import NotchPanelCore

extension AppStore {
    // MARK: - Notes

    func reloadNotes() async {
        flushPendingNoteSaves()
        let previous = notes
        _ = await writes.enqueue { [self] in
            guard previous == notes else { return false }
            do {
                let saved = try await services.noteStore.loadAll()
                // 读取期间用户仍可编辑，不能用较旧的内容替换本地改动。
                guard previous == notes, pendingDeletion == nil, writes.failedNotes.isEmpty else { return false }
                notes = saved
                if selectedNoteID == nil { selectedNoteID = saved.first?.id }
                return true
            } catch {
                showNotice("笔记读取失败，已保留本地内容")
                return false
            }
        }.value
    }

    public func createNote() {
        guard acceptsEdits else { return }
        flushPendingNoteSaves()
        let note = NoteItem(title: "新建笔记", groupName: "默认", content: "")
        notes.insert(note, at: 0)
        selectedNoteID = note.id
        scheduleNoteSave(id: note.id, immediate: true)
    }

    public func selectNote(id: UUID) {
        if selectedNoteID != id {
            flushPendingNoteSaves()
            selectedNoteID = id
        }
    }

    /// 仅更新已存在的笔记，绝不将已删除笔记重新插回列表
    public func updateNote(_ note: NoteItem) {
        guard acceptsEdits else { return }
        guard let idx = notes.firstIndex(where: { $0.id == note.id }) else { return }
        var modified = note
        modified.updatedAt = Date()
        notes[idx] = modified
        scheduleNoteSave(id: modified.id, immediate: false)
    }

    public func updateNoteTitle(id: UUID, title: String) {
        guard acceptsEdits else { return }
        guard let idx = notes.firstIndex(where: { $0.id == id }), notes[idx].title != title else { return }
        notes[idx].title = title
        notes[idx].updatedAt = Date()
        scheduleNoteSave(id: id, immediate: false)
    }

    public func updateNoteGroup(id: UUID, groupName: String) {
        guard acceptsEdits else { return }
        guard let idx = notes.firstIndex(where: { $0.id == id }), notes[idx].groupName != groupName else { return }
        notes[idx].groupName = groupName
        notes[idx].updatedAt = Date()
        scheduleNoteSave(id: id, immediate: false)
    }

    public func updateNoteContent(id: UUID, content: String) {
        guard acceptsEdits else { return }
        guard let idx = notes.firstIndex(where: { $0.id == id }), notes[idx].content != content else { return }
        notes[idx].content = content
        notes[idx].updatedAt = Date()
        scheduleNoteSave(id: id, immediate: false)
    }

    public func deleteNote(id: UUID) {
        guard acceptsEdits else { return }
        guard let idx = notes.firstIndex(where: { $0.id == id }) else { return }
        noteSaveTasks.removeValue(forKey: id)?.cancel()
        noteNamingTasks.removeValue(forKey: id)?.cancel()
        let removed = notes.remove(at: idx)
        if selectedNoteID == id {
            selectedNoteID = notes.isEmpty ? nil : notes[min(idx, notes.count - 1)].id
        }
        stageDeletion(.note(item: removed, index: idx))
    }

    public func smartNameNote(id: UUID) {
        guard canUseNaming else {
            showNotice("请先开启智能命名并配置密钥")
            return
        }
        guard let snapshot = notes.first(where: { $0.id == id }) else { return }
        let text = snapshot.content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            showNotice("笔记正文为空")
            return
        }
        let originalTitle = snapshot.title
        let originalGroup = snapshot.groupName
        let namingConfig = settings.naming
        let revision = aiConfigRevision
        let candidateCategories = noteCategories
        noteNamingTasks[id]?.cancel()
        noteNamingTasks[id] = Task { [weak self] in
            guard let self else { return }
            defer { if !Task.isCancelled { self.noteNamingTasks.removeValue(forKey: id) } }
            guard !Task.isCancelled, self.canUseNaming, revision == self.aiConfigRevision else { return }
            guard let meta = try? await self.services.cloudAIService.generateSmartMetadata(
                text: text,
                kind: .note,
                existingCategories: candidateCategories,
                config: namingConfig
            ) else {
                guard !Task.isCancelled else { return }
                self.showNotice("智能命名请求失败")
                return
            }
            guard !Task.isCancelled, self.canUseNaming, revision == self.aiConfigRevision,
                  let liveIdx = self.notes.firstIndex(where: { $0.id == id }) else {
                return
            }
            // 仅在最新笔记实例上合并标题与分组，绝不覆盖等待期间新输入的正文，也不恢复已删除笔记
            var changed = false
            if self.notes[liveIdx].title == originalTitle {
                self.notes[liveIdx].title = meta.title
                changed = true
            }
            if let grp = meta.groupName, !grp.isEmpty, self.notes[liveIdx].groupName == originalGroup {
                self.notes[liveIdx].groupName = grp
                self.ensureCategoryPersisted(grp, scope: .note)
                changed = true
            }
            if changed {
                self.notes[liveIdx].updatedAt = Date()
                self.scheduleNoteSave(id: id, immediate: true)
                self.showNotice("已生成智能标题与分组")
            }
        }
    }

    func scheduleNoteSave(id: UUID, immediate: Bool) {
        let nextVersion = (noteSaveVersions[id] ?? 0) + 1
        noteSaveVersions[id] = nextVersion
        noteSaveTasks.removeValue(forKey: id)?.cancel()

        noteSaveTasks[id] = Task { [weak self] in
            if !immediate {
                try? await Task.sleep(for: .milliseconds(250))
            }
            guard !Task.isCancelled, let self else { return }
            guard self.noteSaveVersions[id] == nextVersion,
                  let current = self.notes.first(where: { $0.id == id }) else {
                self.noteSaveTasks.removeValue(forKey: id)
                return
            }
            self.noteSaveTasks.removeValue(forKey: id)
            self.persistNote(current)
        }
    }

    public func flushPendingNoteSaves() {
        let pendingIDs = Array(noteSaveTasks.keys)
        for id in pendingIDs {
            noteSaveTasks.removeValue(forKey: id)?.cancel()
            guard let current = notes.first(where: { $0.id == id }) else { continue }
            persistNote(current)
        }
    }
}
