import AppKit
import Foundation
import NotchPanelCore
import Observation

@MainActor
@Observable
public final class AppStore {
    public let services: ServiceContainer

    // 两处入口与自动轮询一起停用。底层服务仍支持显式 scanNow()、导入通知与安全停机。
    private static let todoInboxEnabled = false
    var activeTodoInbox: (any TodoInboxServiceProtocol)? {
        Self.todoInboxEnabled ? services.todoInboxService : nil
    }

    // 导航与面板态
    public enum PendingDeletion: Equatable {
        case note(item: NoteItem, index: Int)
        case recording(item: RecordingItem, index: Int)

        public var toastMessage: String {
            switch self {
            case .note(let item, _):
                let title = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
                let label = title.isEmpty ? "未命名笔记" : String(title.prefix(16))
                return "已删除笔记「\(label)」"
            case .recording(let item, _):
                let title = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
                let label = title.isEmpty ? "未命名录音" : String(title.prefix(16))
                return "已删除录音「\(label)」"
            }
        }
    }

    public var selectedTab: WorkspaceTab = .todo
    public var isWorkspaceExpanded: Bool = false
    public var isHoverPopoverVisible: Bool = false
    public var isPreviewDrawerOpen: Bool = false
    public var activeReminder: TodoReminderEvent?
    /// 一批连续到期的提醒共用屏幕和位置，不依赖窗口淡出或计时器回调的时序。
    private(set) var reminderBatchID = UUID()
    /// 仅记录当前工作台需要承载的提醒，切屏和退场后清空。
    var inlineReminderID: UUID?
    public var transientNotice: String?
    public var pendingDeletion: PendingDeletion?

    // 四大业务模块数据
    public var todoBoard: TodoBoardSnapshot = TodoBoardSnapshot()
    var editingTodo: TodoInlineDraft?
    let todoDrafts = Dictionary(uniqueKeysWithValues: TodoPriority.allCases.map { ($0, TodoComposerDraft()) })
    public var notes: [NoteItem] = []
    public var selectedNoteID: UUID? {
        didSet { if oldValue != selectedNoteID { selectedNoteFileChanged() } }
    }
    var noteFiles: NoteFileSession?
    public var recordings: [RecordingItem] = []
    public var selectedRecordingID: UUID?
    public var clipboardItems: [ClipboardItem] = []

    // 设置与系统状态
    public var settings: AppSettings = AppSettings()
    public var inputDevices: [AudioInputDevice] = []
    var configuredASRAccounts: Set<SecretAccount> = []
    public var hasASRKey: Bool { configuredASRAccounts.contains(settings.asr.keyAccount) }
    public var hasNamingKey: Bool = false
    public var hotkeyStatus: HotkeyListenerStatus = .disabled
    public var isLaunchAtLoginEnabled: Bool = false

    // 实时录音与转写状态
    public var isRecording: Bool = false
    var summaryJob: SummaryJob?
    var summaryResults: [UUID: SummaryOutcome] = [:]
    public var isGeneratingSummary: Bool { summaryJob != nil }
    enum APISaveKind { case configuration, speakerPreference }
    var apiSaveKind: APISaveKind?
    public var isSavingAPIConfiguration: Bool { apiSaveKind != nil }
    public private(set) var initialIgnoreConcealedPasswords: Bool?
    public var isStartingRecording: Bool = false
    public var isRecordingPaused: Bool = false
    public var isSavingRecording: Bool = false
    public var activeRecordingSessionID: UUID?
    public var recordingSourceMode: AudioSourceMode = .dual
    public var recordingElapsed: TimeInterval = 0
    var accumulatedRecordingSeconds: TimeInterval = 0
    var recordingSegmentStartedAt: Date = Date()
    public var micLevel: Float = 0
    public var systemLevel: Float = 0
    public var mixedLevel: Float = 0
    public var liveTranscriptFinal: String = ""
    public var liveTranscriptInterim: String = ""
    public var asrConnectionState: ASRConnectionState = .idle
    public var hadAudioGap: Bool = false

    // AI 监控与对应竖条 2 秒闪烁提醒
    public var agentSnapshot: AgentMonitorSnapshot = .empty
    public var completionFlashToken: UUID?
    public var lastCompletedAgent: AgentCompletionEvent?
    public var isRefreshingAgentStatus: Bool = false
    public var refreshingQuotaSources: Set<AgentSource> = []

    public var quotaBarSlots: [AgentQuotaBarSlot] {
        agentSnapshot.resolvedQuotaBarSlots(using: settings.agentMonitor)
    }

    // 记录展开前的前台应用，供剪贴板点击直接粘贴使用
    public var previousFrontmostPID: pid_t?
    var openAudioSettings = false
    // 工作台只保存行的展示状态。草稿和密钥留在当前设置视图内。
    var transcriptionExpanded = false
    var namingExpanded = false
    public var summarizingRecordingID: UUID?
    public var suppressNextCollapseAnimation: Bool = false

    // 内部异步任务管理
    var streamTasks: [Task<Void, Never>] = []
    var recordingTimerTask: Task<Void, Never>?
    var hoverDelayTask: Task<Void, Never>?
    var isRingHovered: Bool = false
    var isPopoverHovered: Bool = false
    var noticeClearTask: Task<Void, Never>?
    var pendingDeletionCommitTask: Task<Void, Never>?
    var deadlineTimerTask: Task<Void, Never>?
    var activeASRTasks: [UUID: Task<Void, Never>] = [:]
    var activeTranscripts: [UUID: String] = [:]
    var activeTranscriptSegments: [UUID: [TranscriptSegment]] = [:]
    var liveSpeakerNames: [String: String] = [:]
    let recordingJobs = RecordingJobs()
    let writes = LocalWrites()
    var isPreparingToExit = false
    var aiConfigRevision: UInt64 = 0
    var isChangingDataDirectory = false
    var blockedAIConfiguration = false
    var noteSaveTasks: [UUID: Task<Void, Never>] = [:]
    var noteSaveVersions: [UUID: Int] = [:]
    var noteNamingTasks: [UUID: Task<Void, Never>] = [:]

    public init(services: ServiceContainer) {
        self.services = services
        if let data = services.dataDirectoryService, !(data is MockDataDirectoryService) {
            noteFiles = NoteFileSession(root: data.currentDirectoryURL)
        }
    }

    public func bootstrap() async {
        let initial = await services.settingsStore.load()
        guard acceptsEdits else { return }
        settings = initial
        if settings.summonShortcut?.conflicts(with: settings.recordingShortcut) == true {
            settings.recordingShortcut = nil
            showNotice("快捷键冲突，已暂停录音快捷键，请重新设置")
        }
        initialIgnoreConcealedPasswords = settings.clipboard.ignoreConcealedPasswords
        selectedTab = settings.defaultTab
        recordingSourceMode = settings.audio.defaultSourceMode
        isLaunchAtLoginEnabled = services.settingsStore.isLaunchAtLoginEnabled()
        configuredASRAccounts.removeAll()
        let accounts = ASRProvider.allCases.map(\.keyAccount) + settings.asr.profiles.map { SecretAccount.customASR($0.id) }
        for account in accounts where await services.settingsStore.hasSecret(for: account) {
            configuredASRAccounts.insert(account)
        }
        hasNamingKey = await services.settingsStore.hasSecret(for: .namingAPIKey)
        inputDevices = await services.audioService.availableInputDevices()

        guard acceptsEdits else { return }
        await reloadAllData()
        guard acceptsEdits else { return }
        startNoteFiles()
        subscribeStreams()

        await services.hotkeyService.apply(
            summon: settings.summonShortcut,
            recording: settings.recordingShortcut
        )
        guard acceptsEdits else { return }
        await services.clipboardMonitor.start(maxItems: settings.clipboard.maxItems)
        guard acceptsEdits else {
            await services.clipboardMonitor.stop()
            return
        }
        await services.agentMonitor.updateSettings(settings.agentMonitor)
        guard acceptsEdits else { return }
        if settings.agentMonitor.enabled {
            await services.agentMonitor.start()
            guard acceptsEdits else {
                await services.agentMonitor.stop()
                return
            }
        }
        if let inbox = activeTodoInbox {
            await inbox.start()
            guard acceptsEdits else {
                await inbox.stop()
                return
            }
        }
        rescheduleNextDeadlineTimer()
    }

    public func shutdown() {
        stopNoteFiles()
        cancelRecordingAI()
        if !isPreparingToExit && (isRecording || !recordingJobs.finishing.isEmpty) {
            Task { _ = await self.finishRecordingsForExit() }
        }
        flushPendingNoteSaves()
        commitPendingDeletion()
        streamTasks.forEach { $0.cancel() }
        streamTasks.removeAll()
        recordingTimerTask?.cancel()
        hoverDelayTask?.cancel()
        noticeClearTask?.cancel()
        pendingDeletionCommitTask?.cancel()
        deadlineTimerTask?.cancel()
        noteNamingTasks.values.forEach { $0.cancel() }
        noteNamingTasks.removeAll()
        activeASRTasks.values.forEach { $0.cancel() }
        activeASRTasks.removeAll()
        if let inbox = services.todoInboxService {
            Task { await inbox.stop() }
        }
    }

    public func reloadAllData() async {
        await reloadTodos()
        await reloadNotes()
        await reloadRecordings()
        await reloadClipboard()
    }

    public func toggleWorkspace(preferredTab: WorkspaceTab? = nil) {
        if isWorkspaceExpanded {
            collapseWorkspace()
        } else {
            expandWorkspace(tab: preferredTab)
        }
    }

    public func expandWorkspace(tab: WorkspaceTab? = nil) {
        if let frontApp = NSWorkspace.shared.frontmostApplication,
           frontApp.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            previousFrontmostPID = frontApp.processIdentifier
        }
        if let tab {
            selectedTab = tab
        } else if !isWorkspaceExpanded {
            selectedTab = settings.defaultTab
        }
        isHoverPopoverVisible = false
        isRingHovered = false
        isPopoverHovered = false
        hoverDelayTask?.cancel()
        isWorkspaceExpanded = true
    }

    public func collapseWorkspace() {
        finishPendingTodoEdit()
        flushPendingNoteSaves()
        isWorkspaceExpanded = false
    }

    public func showNotice(_ message: String) {
        transientNotice = message
        noticeClearTask?.cancel()
        noticeClearTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.2))
            guard !Task.isCancelled else { return }
            self?.transientNotice = nil
        }
    }

    /// 延迟提交删除：先从界面移除并弹出 6 秒可撤销条，超时或新删/退出时再真正落盘删除（避免误删后音频文件已被物理移除）
    func stageDeletion(_ deletion: PendingDeletion) {
        commitPendingDeletion()
        transientNotice = nil
        noticeClearTask?.cancel()
        pendingDeletion = deletion
        pendingDeletionCommitTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(6))
            guard !Task.isCancelled else { return }
            self?.commitPendingDeletion()
        }
    }

    public func undoPendingDeletion() {
        guard acceptsEdits else { return }
        pendingDeletionCommitTask?.cancel()
        pendingDeletionCommitTask = nil
        guard let pending = pendingDeletion else { return }
        pendingDeletion = nil

        switch pending {
        case .note(let item, let index):
            if let existing = notes.firstIndex(where: { $0.id == item.id }) {
                notes[existing] = item
            } else {
                let targetIndex = min(max(0, index), notes.count)
                notes.insert(item, at: targetIndex)
            }
            selectedNoteID = item.id
            persistNote(item)
            showNotice("已恢复笔记")
        case .recording(let item, let index):
            if let existing = recordings.firstIndex(where: { $0.id == item.id }) {
                recordings[existing] = item
            } else {
                let targetIndex = min(max(0, index), recordings.count)
                recordings.insert(item, at: targetIndex)
            }
            selectedRecordingID = item.id
            persistRecording(item)
            showNotice("已恢复录音")
        }
    }

    public func commitPendingDeletion() {
        pendingDeletionCommitTask?.cancel()
        pendingDeletionCommitTask = nil
        guard let pending = pendingDeletion else { return }
        pendingDeletion = nil

        switch pending {
        case .note(let item, _):
            deleteSavedNote(item)
        case .recording(let item, _):
            commitRecordingDeletion(id: item.id)
        }
    }

    /// 事件驱动单次定时器：仅在存在未来截止待办时挂载一次等待，平时零轮询
    public func rescheduleNextDeadlineTimer() {
        deadlineTimerTask?.cancel()
        deadlineTimerTask = nil

        guard activeReminder == nil, !writes.boardUnreadable, acceptsEdits,
              let next = nextPendingReminder else { return }
        let id = todoBoard.items[next.index].id
        let delay = next.deadline.timeIntervalSinceNow

        deadlineTimerTask = Task { [weak self] in
            if delay > 0 {
                try? await Task.sleep(for: .seconds(delay))
            }
            guard !Task.isCancelled, let self else { return }
            self.triggerReminder(for: id)
        }
    }

    public func triggerReminder(for todoID: UUID) {
        guard canEditTodos, activeReminder == nil, let idx = todoBoard.items.firstIndex(where: { $0.id == todoID }) else { return }
        guard !todoBoard.items[idx].isDone else {
            rescheduleNextDeadlineTimer()
            return
        }
        reminderBatchID = UUID()
        presentReminder(at: idx)
    }

    func presentReminder(at idx: Int) {
        let wasInline = inlineReminderID != nil && inlineReminderID == activeReminder?.id
        todoBoard.items[idx].remindedAt = Date()
        let item = todoBoard.items[idx]
        let category = todoBoard.categoryName(for: item.priority)
        isHoverPopoverVisible = false
        activeReminder = TodoReminderEvent(item: item, categoryName: category)
        if wasInline { inlineReminderID = item.id }
        persistTodoBoard()
        rescheduleNextDeadlineTimer()
    }

    private func subscribeStreams() {
        streamTasks.forEach { $0.cancel() }
        streamTasks.removeAll()

        streamTasks.append(Task { [weak self] in
            guard let self else { return }
            for await status in self.services.hotkeyService.statusStream {
                self.hotkeyStatus = status
            }
        })

        streamTasks.append(Task { [weak self] in
            guard let self else { return }
            for await action in self.services.hotkeyService.triggerStream {
                guard !self.isPreparingToExit, !self.isChangingDataDirectory, !HotkeyRecorderControl.isCapturing else { continue }
                switch action {
                case .summonPanel:
                    self.toggleWorkspace()
                case .toggleRecording:
                    await self.toggleRecording()
                }
            }
        })

        streamTasks.append(Task { [weak self] in
            guard let self else { return }
            for await event in self.services.audioService.stateStream {
                self.handleRecorderEvent(event)
            }
        })

        streamTasks.append(Task { [weak self] in
            guard let self else { return }
            for await item in self.services.clipboardMonitor.newItemStream {
                self.clipboardItems.removeAll { $0.id == item.id }
                self.clipboardItems.insert(item, at: 0)
                if self.clipboardItems.count > self.settings.clipboard.maxItems {
                    self.clipboardItems = ClipboardItem.recent(
                        self.clipboardItems, limit: max(1, self.settings.clipboard.maxItems)
                    )
                }
            }
        })

        streamTasks.append(Task { [weak self] in
            guard let self else { return }
            for await snap in self.services.agentMonitor.snapshotStream {
                self.agentSnapshot = snap
            }
        })

        streamTasks.append(Task { [weak self] in
            guard let self else { return }
            for await event in self.services.agentMonitor.completionFlashStream {
                self.lastCompletedAgent = event
                self.completionFlashToken = event.id
            }
        })

        if let inbox = services.todoInboxService {
            streamTasks.append(Task { [weak self] in
                guard let self else { return }
                for await event in inbox.importStream {
                    await self.reloadTodos()
                    if event.importedCount > 0 {
                        self.showNotice("已从收件箱导入 \(event.importedCount) 条待办")
                    }
                }
            })
        }
    }
}
