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
        let note = NoteItem(title: "新建笔记", groupName: "默认", content: "")
        notes.insert(note, at: 0)
        selectedNoteID = note.id
        Task { try? await services.noteStore.upsert(note) }
    }

    public func updateNote(_ note: NoteItem) {
        var modified = note
        modified.updatedAt = Date()
        if let idx = notes.firstIndex(where: { $0.id == modified.id }) {
            notes[idx] = modified
        } else {
            notes.insert(modified, at: 0)
        }
        let toSave = modified
        Task { try? await services.noteStore.upsert(toSave) }
    }

    public func deleteNote(id: UUID) {
        guard let idx = notes.firstIndex(where: { $0.id == id }) else { return }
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
        guard let note = notes.first(where: { $0.id == id }) else { return }
        let text = note.content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            showNotice("笔记正文为空")
            return
        }
        let namingConfig = settings.naming
        Task { [weak self] in
            guard let self else { return }
            if let meta = try? await self.services.cloudAIService.generateSmartMetadata(
                text: text,
                kind: .note,
                config: namingConfig
            ) {
                var updated = note
                updated.title = meta.title
                if let grp = meta.groupName, !grp.isEmpty { updated.groupName = grp }
                self.updateNote(updated)
                self.showNotice("已生成智能标题与分组")
            } else {
                self.showNotice("智能命名请求失败")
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
        var normalized = updated
        normalized.agentMonitor.antigravityEnabled = false
        let oldAgent = settings.agentMonitor
        let oldHotkeys = (settings.summonShortcut, settings.recordingShortcut)
        let oldClip = settings.clipboard
        settings = normalized
        recordingSourceMode = normalized.audio.defaultSourceMode
        if !normalized.agentMonitor.hoverPopoverEnabled {
            hoverDelayTask?.cancel()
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

    public func refreshAgentConnectionStatus() async {
        guard !isRefreshingAgentStatus else { return }
        isRefreshingAgentStatus = true
        await services.agentMonitor.refreshNow()
        try? await Task.sleep(for: .milliseconds(180))
        isRefreshingAgentStatus = false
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
