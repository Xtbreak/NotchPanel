import NotchPanelCore
import NotchPanelUI
import Testing

@Suite("AppStoreTests")
@MainActor
struct AppStoreTests {
    @Test("初始化与待办增删改清理闭环")
    func bootstrapAndTodoLifecycle() async {
        let store = AppStore(services: MockServiceContainer.makeDefault())
        await store.bootstrap()

        #expect(store.selectedTab == .todo)
        #expect(!store.todoBoard.items.isEmpty)

        let beforeCount = store.todoBoard.items.count
        store.addTodo(priority: .p1, text: "验收纯原生界面")
        #expect(store.todoBoard.items.count == beforeCount + 1)

        let addedID = store.todoBoard.items[0].id
        store.toggleTodoDone(id: addedID)
        #expect(store.todoBoard.items[0].isDone)

        store.clearDoneTodos(in: .p1)
        #expect(!store.todoBoard.items.contains(where: { $0.id == addedID }))

        store.renameTodoCategory(.p0, name: "今日必做")
        #expect(store.todoBoard.categoryName(for: .p0) == "今日必做")

        store.createNote()
        #expect(store.notes.first?.id == store.selectedNoteID)
        #expect(store.notes.first?.title == "新建笔记")

        store.shutdown()
    }

    @Test("连续录音停止后立即可开启下一条，且支持暂停与恢复")
    func consecutiveRecordingDoesNotBlockStop() async {
        let store = AppStore(services: MockServiceContainer.makeDefault())
        await store.bootstrap()

        let initialCount = store.recordings.count
        await store.startRecording()
        #expect(store.isRecording)
        #expect(!store.isRecordingPaused)

        await store.toggleRecordingPause()
        #expect(store.isRecording)
        #expect(store.isRecordingPaused)

        await store.toggleRecordingPause()
        #expect(store.isRecording)
        #expect(!store.isRecordingPaused)

        await store.stopRecording()
        #expect(!store.isRecording)
        #expect(!store.isRecordingPaused)
        #expect(store.recordings.count == initialCount + 1)

        await store.startRecording()
        #expect(store.isRecording)
        await store.stopRecording()
        #expect(store.recordings.count == initialCount + 2)

        store.shutdown()
    }

    @Test("AI 监控总开关关闭即清空会话，完成事件触发脉冲令牌")
    func agentMonitorToggleAndCompletionFlash() async {
        let store = AppStore(services: MockServiceContainer.makeDefault())
        await store.bootstrap()
        try? await Task.sleep(for: .milliseconds(80))

        #expect(!store.agentSnapshot.sessions.isEmpty)
        #expect(store.agentSnapshot.sourceStatuses.count == 3)
        #expect(store.settings.agentMonitor.codexPace == QuotaRefreshPace(every: .minutes3, spread: true))
        #expect(store.settings.agentMonitor.claudePace == QuotaRefreshPace(every: .minutes3, spread: true))
        #expect(store.settings.agentMonitor.antigravityPace == QuotaRefreshPace(every: .manual, spread: true))
        #expect(store.quotaBarSlots.map(\.source) == [.codex, .claude])
        #expect(store.quotaBarSlots.map(\.position) == [.left, .right])
        #expect(store.quotaBarSlots.map(\.position.shortLabel) == ["外环", "内环"])
        #expect(AgentQuotaTier.from(remainingPercent: 80) == .full)
        #expect(AgentQuotaTier.from(remainingPercent: 75) == .full)
        #expect(AgentQuotaTier.from(remainingPercent: 50) == .sufficient)
        #expect(AgentQuotaTier.from(remainingPercent: 49) == .moderate)
        #expect(AgentQuotaTier.from(remainingPercent: 19) == .low)
        #expect(AgentQuotaTier.from(usedPercent: 20) == .full)
        #expect(AgentQuotaTier.from(usedPercent: 40) == .sufficient)
        #expect(AgentQuotaTier.from(usedPercent: 60) == .moderate)
        #expect(AgentQuotaTier.from(usedPercent: 85) == .low)

        // 互换左右竖条并切换单/双竖条模式
        var swapped = store.settings
        swapped.agentMonitor.leftBarSource = .claude
        swapped.agentMonitor.rightBarSource = .codex
        store.saveSettings(swapped)
        #expect(store.quotaBarSlots.map(\.source) == [.claude, .codex])

        swapped.agentMonitor.showDualBars = false
        swapped.agentMonitor.barDisplayPreference = .codex
        store.saveSettings(swapped)
        #expect(store.quotaBarSlots.count == 1)
        #expect(store.quotaBarSlots.first?.source == .codex)
        #expect(store.quotaBarSlots.first?.position == .single)

        swapped.agentMonitor.showDualBars = true
        swapped.agentMonitor.claudeEnabled = false
        store.saveSettings(swapped)
        #expect(store.quotaBarSlots.count == 1)
        #expect(store.quotaBarSlots.first?.source == .codex)

        swapped.agentMonitor.claudeEnabled = true
        swapped.agentMonitor.antigravityEnabled = true
        swapped.agentMonitor.leftBarSource = .codex
        swapped.agentMonitor.rightBarSource = .antigravity
        store.saveSettings(swapped)
        try? await Task.sleep(for: .milliseconds(60))
        #expect(store.quotaBarSlots.map(\.source) == [.codex, .antigravity])
        #expect(!(store.agentSnapshot.status(for: .antigravity)?.quotaPools.isEmpty ?? true))

        await store.refreshQuota(for: .antigravity)
        #expect(!store.refreshingQuotaSources.contains(.antigravity))

        await store.refreshAgentConnectionStatus()
        #expect(store.agentSnapshot.status(for: .codex)?.state == .connected)

        await store.services.simulationDriver?.triggerSimulatedCompletion(source: .codex)
        try? await Task.sleep(for: .milliseconds(80))
        #expect(store.completionFlashToken != nil)
        #expect(store.lastCompletedAgent?.source == .codex)

        store.triggerTestBarBlink(for: .claude)
        #expect(store.lastCompletedAgent?.source == .claude)

        var updated = store.settings
        updated.agentMonitor.hoverPopoverEnabled = false
        store.saveSettings(updated)
        store.handleNotchHover(true)
        try? await Task.sleep(for: .milliseconds(220))
        #expect(!store.isHoverPopoverVisible)

        updated.agentMonitor.enabled = false
        store.saveSettings(updated)
        try? await Task.sleep(for: .milliseconds(80))
        #expect(store.agentSnapshot.sessions.isEmpty)

        store.shutdown()
    }

    @Test("清空剪贴板保留置顶条目")
    func clipboardClearPreservesPinnedItems() async {
        let store = AppStore(services: MockServiceContainer.makeDefault())
        await store.bootstrap()

        let hasPinned = store.clipboardItems.contains(where: { $0.isPinned })
        let hasUnpinned = store.clipboardItems.contains(where: { !$0.isPinned })
        #expect(hasPinned)
        #expect(hasUnpinned)

        store.clearUnpinnedClipboard()
        #expect(!store.clipboardItems.isEmpty)
        let allPinned = store.clipboardItems.allSatisfy { $0.isPinned }
        #expect(allPinned)

        store.shutdown()
    }

    @Test("录音按预设提示词总结并写入笔记")
    func recordingSummaryWritesNoteAndSwitchesTab() async {
        let store = AppStore(services: MockServiceContainer.makeDefault())
        await store.bootstrap()

        guard let recording = store.recordings.first else {
            Issue.record("MockStore 应包含示例录音")
            return
        }
        let initialNoteCount = store.notes.count
        store.openRecordingSummarySheet(for: recording.id)
        #expect(store.summarizingRecordingID == recording.id)

        var custom = SummaryPromptPreset.builtInDefaults[0]
        custom.name = "精炼纪要"
        store.saveSummaryPresets([custom] + Array(SummaryPromptPreset.builtInDefaults.dropFirst()), selectedID: custom.id)

        let error = await store.summarizeRecordingToNote(recordingID: recording.id, preset: custom)
        #expect(error == nil)
        #expect(store.summarizingRecordingID == nil)
        #expect(store.selectedTab == .notes)
        #expect(store.notes.count == initialNoteCount + 1)
        #expect(store.notes.first?.groupName == "精炼纪要")
        #expect(store.notes.first?.title == "\(recording.title) · 精炼纪要")
        #expect(store.notes.first?.content.hasPrefix("## 核心要点\n") == true)
        let saved = try? await store.services.noteStore.loadAll()
        #expect(saved?.first { $0.id == store.selectedNoteID } == store.notes.first)
        #expect(store.selectedNoteID == store.notes.first?.id)

        store.shutdown()
    }
}
