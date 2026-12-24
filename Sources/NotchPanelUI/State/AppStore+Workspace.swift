import AppKit
import Foundation
import NotchPanelCore

extension AppStore {
    // MARK: - Todo

    public func addTodo(priority: TodoPriority, text: String, deadline: Date? = nil) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let item = TodoItem(priority: priority, text: trimmed, deadline: deadline)
        todoBoard.items.insert(item, at: 0)
        persistTodoBoard()
        rescheduleNextDeadlineTimer()
    }

    public func toggleTodoDone(id: UUID) {
        guard let idx = todoBoard.items.firstIndex(where: { $0.id == id }) else { return }
        todoBoard.items[idx].isDone.toggle()
        if activeReminder?.item.id == id && todoBoard.items[idx].isDone {
            activeReminder = nil
        }
        persistTodoBoard()
        rescheduleNextDeadlineTimer()
    }

    public func updateTodo(id: UUID, text: String, deadline: Date?) {
        guard let idx = todoBoard.items.firstIndex(where: { $0.id == id }) else { return }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let deadlineChanged = todoBoard.items[idx].deadline != deadline
        todoBoard.items[idx].text = trimmed
        todoBoard.items[idx].deadline = deadline
        if deadlineChanged { todoBoard.items[idx].remindedAt = nil }
        persistTodoBoard()
        rescheduleNextDeadlineTimer()
    }

    public func moveTodo(id: UUID, to priority: TodoPriority) {
        guard let idx = todoBoard.items.firstIndex(where: { $0.id == id }) else { return }
        todoBoard.items[idx].priority = priority
        persistTodoBoard()
    }

    public func deleteTodo(id: UUID) {
        todoBoard.items.removeAll { $0.id == id }
        if activeReminder?.item.id == id { activeReminder = nil }
        persistTodoBoard()
        rescheduleNextDeadlineTimer()
    }

    public func clearDoneTodos(in priority: TodoPriority) {
        todoBoard.items.removeAll { $0.priority == priority && $0.isDone }
        persistTodoBoard()
    }

    public func renameTodoCategory(_ priority: TodoPriority, name: String) {
        let trimmed = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(20))
        todoBoard.categoryNames[priority] = trimmed.isEmpty ? priority.defaultCategoryName : trimmed
        persistTodoBoard()
    }

    public func completeActiveReminder() {
        guard let reminder = activeReminder else { return }
        activeReminder = nil
        if let idx = todoBoard.items.firstIndex(where: { $0.id == reminder.item.id }) {
            todoBoard.items[idx].isDone = true
            persistTodoBoard()
        }
        rescheduleNextDeadlineTimer()
    }

    public func snoozeActiveReminder(minutes: Int = 10) {
        guard let reminder = activeReminder else { return }
        activeReminder = nil
        if let idx = todoBoard.items.firstIndex(where: { $0.id == reminder.item.id }) {
            todoBoard.items[idx].deadline = Date().addingTimeInterval(TimeInterval(minutes * 60))
            todoBoard.items[idx].remindedAt = nil
            persistTodoBoard()
        }
        rescheduleNextDeadlineTimer()
        showNotice("已延后 \(minutes) 分钟提醒")
    }

    public func dismissActiveReminder() {
        activeReminder = nil
    }

    func persistTodoBoard() {
        let snapshot = todoBoard
        Task { try? await services.todoStore.save(snapshot) }
    }

    // MARK: - Notes

    public func createNote() {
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
        guard let idx = notes.firstIndex(where: { $0.id == note.id }) else { return }
        var modified = note
        modified.updatedAt = Date()
        notes[idx] = modified
        scheduleNoteSave(id: modified.id, immediate: false)
    }

    public func updateNoteTitle(id: UUID, title: String) {
        guard let idx = notes.firstIndex(where: { $0.id == id }), notes[idx].title != title else { return }
        notes[idx].title = title
        notes[idx].updatedAt = Date()
        scheduleNoteSave(id: id, immediate: false)
    }

    public func updateNoteGroup(id: UUID, groupName: String) {
        guard let idx = notes.firstIndex(where: { $0.id == id }), notes[idx].groupName != groupName else { return }
        notes[idx].groupName = groupName
        notes[idx].updatedAt = Date()
        scheduleNoteSave(id: id, immediate: false)
    }

    public func updateNoteContent(id: UUID, content: String) {
        guard let idx = notes.firstIndex(where: { $0.id == id }), notes[idx].content != content else { return }
        notes[idx].content = content
        notes[idx].updatedAt = Date()
        scheduleNoteSave(id: id, immediate: false)
    }

    public func deleteNote(id: UUID) {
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
        guard settings.naming.enabled, hasNamingKey else {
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
        let candidateCategories = noteCategories
        noteNamingTasks[id]?.cancel()
        noteNamingTasks[id] = Task { [weak self] in
            guard let self else { return }
            defer { self.noteNamingTasks.removeValue(forKey: id) }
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
            guard !Task.isCancelled,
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
            do {
                try await self.services.noteStore.upsert(current)
            } catch {
                self.showNotice("笔记保存失败，请重试")
            }
        }
    }

    public func flushPendingNoteSaves() {
        let pendingIDs = Array(noteSaveTasks.keys)
        for id in pendingIDs {
            noteSaveTasks.removeValue(forKey: id)?.cancel()
            guard let current = notes.first(where: { $0.id == id }) else { continue }
            Task { [services] in
                try? await services.noteStore.upsert(current)
            }
        }
    }

    // MARK: - Clipboard

    public func handleClipboardTileSelection(_ item: ClipboardItem) {
        if settings.clipboard.autoPasteOnSelect {
            pasteClipboardItem(item)
        } else {
            copyClipboardItemOnly(item)
        }
    }

    public func copyClipboardItemOnly(_ item: ClipboardItem) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await self.services.clipboardMonitor.pasteItem(item, targetAppPID: nil)
                self.showNotice(item.kind == .image ? "已复制图片到剪贴板" : "已复制到剪贴板")
            } catch {
                self.showNotice("复制失败：\(error.localizedDescription)")
            }
        }
    }

    public func pasteClipboardItem(_ item: ClipboardItem) {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let fallbackPID = NSWorkspace.shared.frontmostApplication.flatMap {
            $0.processIdentifier != ownPID ? $0.processIdentifier : nil
        }
        let targetPID = previousFrontmostPID ?? fallbackPID
        suppressNextCollapseAnimation = true
        collapseWorkspace()
        Task { @MainActor [weak self] in
            guard let self else { return }
            // 等待面板立即 orderOut 并交还键盘焦点，避免 Cmd+V 落回未收完的悬浮窗触发系统提示音
            try? await Task.sleep(for: .milliseconds(80))
            if let targetPID, let app = NSRunningApplication(processIdentifier: targetPID) {
                NSApp.yieldActivation(to: app)
                app.activate(options: [])
                try? await Task.sleep(for: .milliseconds(40))
            }
            do {
                try await self.services.clipboardMonitor.pasteItem(item, targetAppPID: targetPID)
                self.showNotice("已粘贴到原应用")
            } catch {
                self.showNotice("已写入剪贴板（\(error.localizedDescription)）")
            }
        }
    }

    public func togglePinClipboardItem(id: UUID) {
        guard let idx = clipboardItems.firstIndex(where: { $0.id == id }) else { return }
        clipboardItems[idx].isPinned.toggle()
        let updated = clipboardItems[idx]
        let maxItems = settings.clipboard.maxItems
        Task { try? await services.clipboardStore.save(updated, maxItems: maxItems) }
    }

    public func deleteClipboardItem(id: UUID) {
        clipboardItems.removeAll { $0.id == id }
        Task { try? await services.clipboardStore.delete(id: id) }
    }

    public func clearUnpinnedClipboard() {
        clipboardItems.removeAll { !$0.isPinned }
        Task { try? await services.clipboardStore.clearAll() }
        showNotice("已清空未置顶剪贴板历史")
    }

    // MARK: - Settings & Preview

    public func saveSettings(_ updated: AppSettings) {
        let normalized = updated
        let oldAgent = settings.agentMonitor
        let oldHotkeys = (settings.summonShortcut, settings.recordingShortcut)
        let oldClip = settings.clipboard
        settings = normalized
        recordingSourceMode = normalized.audio.defaultSourceMode
        if !normalized.agentMonitor.hoverPopoverEnabled {
            hoverDelayTask?.cancel()
            isRingHovered = false
            isPopoverHovered = false
            isHoverPopoverVisible = false
        }

        Task { [weak self] in
            guard let self else { return }
            try? await self.services.settingsStore.save(normalized)
            if oldHotkeys.0 != normalized.summonShortcut || oldHotkeys.1 != normalized.recordingShortcut {
                await self.services.hotkeyService.apply(
                    summon: normalized.summonShortcut,
                    recording: normalized.recordingShortcut
                )
            }
            if oldAgent != normalized.agentMonitor {
                await self.services.agentMonitor.updateSettings(normalized.agentMonitor)
                if normalized.agentMonitor.enabled {
                    await self.services.agentMonitor.start()
                } else {
                    await self.services.agentMonitor.stop()
                }
            }
            if oldClip != normalized.clipboard {
                await self.services.clipboardMonitor.start(maxItems: normalized.clipboard.maxItems)
            }
        }
    }

    public func handleNotchHover(_ hovering: Bool) {
        isRingHovered = hovering
        syncHoverPopoverState()
    }

    public func handlePopoverHover(_ hovering: Bool) {
        isPopoverHovered = hovering
        syncHoverPopoverState()
    }

    private func syncHoverPopoverState() {
        hoverDelayTask?.cancel()
        guard settings.agentMonitor.hoverPopoverEnabled, !isWorkspaceExpanded, activeReminder == nil else {
            isHoverPopoverVisible = false; isRingHovered = false; isPopoverHovered = false
            return
        }
        if isRingHovered || isPopoverHovered {
            isHoverPopoverVisible = true
        } else if isHoverPopoverVisible {
            hoverDelayTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(220))
                guard !Task.isCancelled, let self, !self.isRingHovered, !self.isPopoverHovered else { return }
                self.isHoverPopoverVisible = false
            }
        }
    }

    public func refreshAgentConnectionStatus() async {
        guard !isRefreshingAgentStatus else { return }
        isRefreshingAgentStatus = true
        await services.agentMonitor.refreshNow()
        try? await Task.sleep(for: .milliseconds(180))
        isRefreshingAgentStatus = false
    }

    public func refreshQuota(for source: AgentSource) async {
        guard settings.agentMonitor.isSourceEnabled(source),
              !refreshingQuotaSources.contains(source) else { return }
        refreshingQuotaSources.insert(source)
        defer { refreshingQuotaSources.remove(source) }
        let errorMessage = await services.agentMonitor.refreshQuota(for: source)
        if let errorMessage, !errorMessage.isEmpty {
            showNotice(errorMessage)
        } else {
            showNotice("\(source.displayName) 额度已刷新")
        }
    }

    public func triggerTestBarBlink(for source: AgentSource) {
        let event = AgentCompletionEvent(
            source: source,
            sessionID: "preview-\(source.rawValue)",
            projectName: source.displayName
        )
        lastCompletedAgent = event
        completionFlashToken = event.id
    }

    public func saveAPIConfiguration(
        asr: ASRConfig,
        asrKeyInput: String,
        naming: NamingAPIConfig,
        namingKeyInput: String
    ) async {
        var next = settings
        next.asr = asr
        next.naming = naming
        saveSettings(next)

        let trimmedASR = asrKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedASR.isEmpty {
            try? await services.settingsStore.saveSecret(trimmedASR, for: .asrAPIKey)
            hasASRKey = true
        }
        let trimmedNaming = namingKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedNaming.isEmpty {
            try? await services.settingsStore.saveSecret(trimmedNaming, for: .namingAPIKey)
            hasNamingKey = true
        }
        showNotice("API 配置已保存")
    }

    public func setLaunchAtLogin(_ enabled: Bool) {
        Task { [weak self] in
            guard let self else { return }
            do {
                try await self.services.settingsStore.setLaunchAtLogin(enabled)
                self.isLaunchAtLoginEnabled = enabled
            } catch {
                self.showNotice("更新开机自启失败")
            }
        }
    }

    public func triggerPreviewReminder() {
        let sample = todoBoard.items.first(where: { !$0.isDone })
            ?? TodoItem(priority: .p0, text: "示例待办：验收刘海下方提醒卡片不遮挡点击", deadline: Date())
        let cat = todoBoard.categoryName(for: sample.priority)
        isHoverPopoverVisible = false
        activeReminder = TodoReminderEvent(item: sample, categoryName: cat)
    }
}
