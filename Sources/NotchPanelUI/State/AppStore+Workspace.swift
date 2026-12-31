import AppKit
import Foundation
import NotchPanelCore

extension AppStore {
    // MARK: - Todo

    public func addTodo(priority: TodoPriority, text: String, deadline: Date? = nil) {
        guard canEditTodos else { return }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let item = TodoItem(priority: priority, text: trimmed, deadline: deadline)
        todoBoard.items.insert(item, at: 0)
        persistTodoBoard()
        rescheduleNextDeadlineTimer()
    }

    public func toggleTodoDone(id: UUID) {
        guard canEditTodos else { return }
        guard let idx = todoBoard.items.firstIndex(where: { $0.id == id }) else { return }
        todoBoard.items[idx].isDone.toggle()
        persistTodoBoard()
        if activeReminder?.item.id == id && todoBoard.items[idx].isDone {
            advanceReminder()
        } else {
            rescheduleNextDeadlineTimer()
        }
    }

    func beginTodoEdit(_ item: TodoItem) -> TodoInlineDraft {
        if let editingTodo, editingTodo.id == item.id { return editingTodo }
        finishPendingTodoEdit()
        let draft = TodoInlineDraft(item)
        editingTodo = draft
        return draft
    }

    func finishPendingTodoEdit() {
        if let editingTodo { finishTodoEdit(editingTodo) }
    }

    func finishTodoEdit(_ draft: TodoInlineDraft, save: Bool = true) {
        guard editingTodo === draft else { return }
        editingTodo = nil
        guard save, draft.original != draft.text,
              let item = todoBoard.items.first(where: { $0.id == draft.id }) else { return }
        let text = draft.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text != item.text else { return }
        updateTodo(id: draft.id, text: text, deadline: item.deadline)
    }

    // 日期浮窗可能在文字提交之前打开，只改用户实际编辑的字段。
    func updateTodoDeadline(id: UUID, deadline: Date?) {
        guard let item = todoBoard.items.first(where: { $0.id == id }) else { return }
        updateTodo(id: id, text: item.text, deadline: deadline)
    }

    public func updateTodo(id: UUID, text: String, deadline: Date?) {
        guard canEditTodos else { return }
        guard let idx = todoBoard.items.firstIndex(where: { $0.id == id }) else { return }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let deadlineChanged = todoBoard.items[idx].deadline != deadline
        todoBoard.items[idx].text = trimmed
        todoBoard.items[idx].deadline = deadline
        if deadlineChanged {
            todoBoard.items[idx].remindedAt = nil
        } else if activeReminder?.id == id {
            let item = todoBoard.items[idx]
            activeReminder = TodoReminderEvent(item: item, categoryName: todoBoard.categoryName(for: item.priority))
        }
        persistTodoBoard()
        if deadlineChanged && activeReminder?.id == id { advanceReminder() }
        else { rescheduleNextDeadlineTimer() }
    }

    public func moveTodo(id: UUID, to priority: TodoPriority) {
        guard canEditTodos else { return }
        guard let idx = todoBoard.items.firstIndex(where: { $0.id == id }) else { return }
        todoBoard.items[idx].priority = priority
        persistTodoBoard()
    }

    public func deleteTodo(id: UUID) {
        guard canEditTodos else { return }
        todoBoard.items.removeAll { $0.id == id }
        persistTodoBoard()
        if activeReminder?.id == id { advanceReminder() }
        else { rescheduleNextDeadlineTimer() }
    }

    public func clearDoneTodos(in priority: TodoPriority) {
        guard canEditTodos else { return }
        todoBoard.items.removeAll { $0.priority == priority && $0.isDone }
        persistTodoBoard()
    }

    public func renameTodoCategory(_ priority: TodoPriority, name: String) {
        guard canEditTodos else { return }
        let trimmed = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(20))
        todoBoard.categoryNames[priority] = trimmed.isEmpty ? priority.defaultCategoryName : trimmed
        persistTodoBoard()
    }

    var nextPendingReminder: (index: Int, deadline: Date)? {
        todoBoard.items.enumerated().compactMap { index, item -> (Int, Date)? in
            guard !item.isDone, item.remindedAt == nil, let deadline = item.deadline else { return nil }
            return (index, deadline)
        }.min { $0.1 < $1.1 }
    }

    /// 同一轮内直接替换到期内容，避免窗口先收起，等异步计时器再弹出。
    private func advanceReminder() {
        if acceptsEdits, !writes.boardUnreadable, let next = nextPendingReminder, next.deadline <= Date() {
            presentReminder(at: next.index)
        } else {
            activeReminder = nil
            inlineReminderID = nil
            rescheduleNextDeadlineTimer()
        }
    }

    public func completeActiveReminder() {
        guard canEditTodos else { return }
        guard let reminder = activeReminder else { return }
        if let idx = todoBoard.items.firstIndex(where: { $0.id == reminder.item.id }) {
            todoBoard.items[idx].isDone = true
            persistTodoBoard()
        }
        advanceReminder()
    }

    public func snoozeActiveReminder(minutes: Int = 10) {
        guard canEditTodos else { return }
        guard let reminder = activeReminder else { return }
        if let idx = todoBoard.items.firstIndex(where: { $0.id == reminder.item.id }) {
            todoBoard.items[idx].deadline = Date().addingTimeInterval(TimeInterval(minutes * 60))
            todoBoard.items[idx].remindedAt = nil
            persistTodoBoard()
        }
        advanceReminder()
        showNotice("已延后 \(minutes) 分钟提醒")
    }

    public func dismissActiveReminder() {
        guard activeReminder != nil else { return }
        advanceReminder()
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
        guard acceptsEdits else { return }
        guard let idx = clipboardItems.firstIndex(where: { $0.id == id }) else { return }
        clipboardItems[idx].isPinned.toggle()
        let pinned = clipboardItems[idx].isPinned
        persistClipboard { try await $0.setPinned(pinned, id: id) }
    }

    public func setClipboardFavorite(id: UUID, note: String?) {
        guard acceptsEdits, let index = clipboardItems.firstIndex(where: { $0.id == id }) else { return }
        let value = note?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clipboardItems[index].favoriteNote != value else { return }
        clipboardItems[index].favoriteNote = value
        persistClipboard { try await $0.setFavoriteNote(value, id: id) }
    }

    public func deleteClipboardItem(id: UUID) {
        guard acceptsEdits else { return }
        clipboardItems.removeAll { $0.id == id }
        persistClipboard { try await $0.delete(id: id) }
    }

    public func clearUnpinnedClipboard() {
        guard acceptsEdits else { return }
        let cutoff = Date()
        clipboardItems.removeAll { !$0.isProtected && $0.createdAt <= cutoff }
        persistClipboard(success: "已清空普通历史，已保留置顶和收藏") {
            try await $0.clearUnpinned(through: cutoff)
        }
    }

    // MARK: - Settings & Preview

    public func saveSettings(_ updated: AppSettings) {
        guard !isPreparingToExit, !isChangingDataDirectory else { return }
        let normalized = updated
        if normalized.summonShortcut?.conflicts(with: normalized.recordingShortcut) == true {
            showNotice("快捷键已被占用，保留原设置")
            return
        }
        if normalized.naming != settings.naming || normalized.asr != settings.asr {
            guard normalized.naming.baseURL == settings.naming.baseURL,
                  normalized.asr.provider == settings.asr.provider, normalized.asr.region == settings.asr.region,
                  normalized.asr.profileID == settings.asr.profileID, normalized.asr.profiles == settings.asr.profiles else {
                showNotice("请在 API 配置中更新服务地址和密钥")
                return
            }
            invalidateAITasks(asr: normalized.asr != settings.asr)
        }
        let oldAgent = settings.agentMonitor
        let oldHotkeys = (settings.summonShortcut, settings.recordingShortcut)
        let oldClip = settings.clipboard
        settings = normalized
        if !isRecording && !isStartingRecording {
            recordingSourceMode = normalized.audio.defaultSourceMode
        }
        if !normalized.agentMonitor.hoverPopoverEnabled {
            hoverDelayTask?.cancel()
            isRingHovered = false
            isPopoverHovered = false
            isHoverPopoverVisible = false
        }

        // 停用监控和快捷键必须立即生效，不能排在媒体或设置的磁盘写入之后。
        if oldAgent != normalized.agentMonitor {
            let monitor = services.agentMonitor
            let next = normalized.agentMonitor
            writes.monitorUpdate = Task { [previous = writes.monitorUpdate] in
                await previous?.value
                await monitor.updateSettings(next)
                if next.enabled { await monitor.start() } else { await monitor.stop() }
            }
        }
        if oldHotkeys.0 != normalized.summonShortcut || oldHotkeys.1 != normalized.recordingShortcut {
            let hotkeys = services.hotkeyService
            writes.shortcutUpdate = Task { [previous = writes.shortcutUpdate] in
                await previous?.value
                await hotkeys.apply(summon: normalized.summonShortcut, recording: normalized.recordingShortcut)
            }
        }
        writes.enqueue { [self] in
            do {
                try await services.settingsStore.save(settings)
                writes.settingsFailed = false
            } catch {
                writes.settingsFailed = true
                showNotice("设置未写入磁盘，重启后可能恢复原值")
            }
            if oldClip != normalized.clipboard && acceptsEdits {
                await self.services.clipboardMonitor.start(maxItems: normalized.clipboard.maxItems)
                await self.reloadClipboard()
            }
            return !self.writes.settingsFailed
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
        guard settings.agentMonitor.isSourceEnabled(source) else { return }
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
