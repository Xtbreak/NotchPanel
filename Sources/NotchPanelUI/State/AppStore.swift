import AppKit
import Foundation
import NotchPanelCore
import Observation

@MainActor
@Observable
public final class AppStore {
    public let services: ServiceContainer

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
    /// 仅记录当前工作台需要承载的提醒，切屏和退场后清空。
    var inlineReminderID: UUID?
    public var transientNotice: String?
    public var pendingDeletion: PendingDeletion?

    // 四大业务模块数据
    public var todoBoard: TodoBoardSnapshot = TodoBoardSnapshot()
    let todoDrafts = Dictionary(uniqueKeysWithValues: TodoPriority.allCases.map { ($0, TodoComposerDraft()) })
    public var notes: [NoteItem] = []
    public var selectedNoteID: UUID?
    public var recordings: [RecordingItem] = []
    public var selectedRecordingID: UUID?
    public var clipboardItems: [ClipboardItem] = []

    // 设置与系统状态
    public var settings: AppSettings = AppSettings()
    public var inputDevices: [AudioInputDevice] = []
    public var hasASRKey: Bool = false
    public var hasNamingKey: Bool = false
    public var hotkeyStatus: HotkeyListenerStatus = .disabled
    public var isLaunchAtLoginEnabled: Bool = false

    // 实时录音与转写状态
    public var isRecording: Bool = false
    public var isGeneratingSummary = false
    public internal(set) var isSavingAPIConfiguration = false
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
    public var isAPIConfigSheetPresented: Bool = false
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
    var stoppedSessionIDs: Set<UUID> = []
    var noteSaveTasks: [UUID: Task<Void, Never>] = [:]
    var noteSaveVersions: [UUID: Int] = [:]
    var noteNamingTasks: [UUID: Task<Void, Never>] = [:]

    public init(services: ServiceContainer) {
        self.services = services
    }

    public func bootstrap() async {
        settings = await services.settingsStore.load()
        initialIgnoreConcealedPasswords = settings.clipboard.ignoreConcealedPasswords
        selectedTab = settings.defaultTab
        recordingSourceMode = settings.audio.defaultSourceMode
        isLaunchAtLoginEnabled = services.settingsStore.isLaunchAtLoginEnabled()
        hasASRKey = await services.settingsStore.hasSecret(for: .asrAPIKey)
        hasNamingKey = await services.settingsStore.hasSecret(for: .namingAPIKey)
        inputDevices = await services.audioService.availableInputDevices()

        await reloadAllData()
        subscribeStreams()

        await services.hotkeyService.apply(
            summon: settings.summonShortcut,
            recording: settings.recordingShortcut
        )
        await services.clipboardMonitor.start(maxItems: settings.clipboard.maxItems)
        await services.agentMonitor.updateSettings(settings.agentMonitor)
        if settings.agentMonitor.enabled {
            await services.agentMonitor.start()
        }
        if let inbox = services.todoInboxService {
            await inbox.start()
        }
        rescheduleNextDeadlineTimer()
    }

    public func shutdown() {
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
        if let board = try? await services.todoStore.loadAll() {
            todoBoard = board
        }
        if let loadedNotes = try? await services.noteStore.loadAll() {
            notes = loadedNotes
            if selectedNoteID == nil { selectedNoteID = loadedNotes.first?.id }
        }
        if let loadedRecs = try? await services.recordingStore.loadAll() {
            recordings = loadedRecs
            if selectedRecordingID == nil { selectedRecordingID = loadedRecs.first?.id }
        }
        if let loadedClips = try? await services.clipboardStore.loadRecent(limit: settings.clipboard.maxItems) {
            clipboardItems = loadedClips
        }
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
            showNotice("已恢复笔记")
        case .recording(let item, let index):
            if let existing = recordings.firstIndex(where: { $0.id == item.id }) {
                recordings[existing] = item
            } else {
                let targetIndex = min(max(0, index), recordings.count)
                recordings.insert(item, at: targetIndex)
            }
            selectedRecordingID = item.id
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
            Task { try? await services.noteStore.delete(id: item.id) }
        case .recording(let item, _):
            Task { try? await services.recordingStore.delete(id: item.id) }
        }
    }

    /// 事件驱动单次定时器：仅在存在未来截止待办时挂载一次等待，平时零轮询
    public func rescheduleNextDeadlineTimer() {
        deadlineTimerTask?.cancel()
        deadlineTimerTask = nil

        let now = Date()
        let pending = todoBoard.items
            .filter { !$0.isDone && $0.remindedAt == nil }
            .compactMap { item -> (TodoItem, Date)? in
                guard let deadline = item.deadline else { return nil }
                return (item, deadline)
            }
            .sorted { $0.1 < $1.1 }

        guard let next = pending.first else { return }
        let delay = max(0, next.1.timeIntervalSince(now))

        deadlineTimerTask = Task { [weak self] in
            if delay > 0 {
                try? await Task.sleep(for: .seconds(delay))
            }
            guard !Task.isCancelled, let self else { return }
            self.triggerReminder(for: next.0.id)
        }
    }

    public func triggerReminder(for todoID: UUID) {
        guard let idx = todoBoard.items.firstIndex(where: { $0.id == todoID }) else { return }
        guard !todoBoard.items[idx].isDone else {
            rescheduleNextDeadlineTimer()
            return
        }
        todoBoard.items[idx].remindedAt = Date()
        let item = todoBoard.items[idx]
        let category = todoBoard.categoryName(for: item.priority)
        isHoverPopoverVisible = false
        activeReminder = TodoReminderEvent(item: item, categoryName: category)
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
                guard !HotkeyRecorderControl.isCapturing else { continue }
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
                switch event {
                case .started(let sessionID, let mode):
                    guard !self.stoppedSessionIDs.contains(sessionID) else { continue }
                    self.activeRecordingSessionID = sessionID
                    self.recordingSourceMode = mode
                    self.isRecording = true
                    self.isRecordingPaused = false
                case .paused(let sessionID):
                    guard self.activeRecordingSessionID == sessionID else { continue }
                    self.isRecordingPaused = true
                    self.micLevel = 0
                    self.systemLevel = 0
                    self.mixedLevel = 0
                case .resumed(let sessionID):
                    guard self.activeRecordingSessionID == sessionID else { continue }
                    self.isRecordingPaused = false
                case .level(let mic, let sys, let mixed):
                    guard self.isRecording && !self.isRecordingPaused else { continue }
                    self.micLevel = mic
                    self.systemLevel = sys
                    self.mixedLevel = mixed
                case .stopped(let completed):
                    self.stoppedSessionIDs.insert(completed.sessionID)
                    self.isRecordingPaused = false
                    self.micLevel = 0
                    self.systemLevel = 0
                    self.mixedLevel = 0
                case .failed(let msg):
                    self.isRecording = false
                    self.isStartingRecording = false
                    self.isRecordingPaused = false
                    self.isSavingRecording = false
                    self.activeRecordingSessionID = nil
                    self.recordingTimerTask?.cancel()
                    self.showNotice("录音异常：\(msg)")
                }
            }
        })

        streamTasks.append(Task { [weak self] in
            guard let self else { return }
            for await item in self.services.clipboardMonitor.newItemStream {
                self.clipboardItems.removeAll { $0.id == item.id }
                self.clipboardItems.insert(item, at: 0)
                if self.clipboardItems.count > self.settings.clipboard.maxItems {
                    let pinned = self.clipboardItems.filter(\.isPinned)
                    let unpinned = self.clipboardItems.filter { !$0.isPinned }
                        .prefix(max(0, self.settings.clipboard.maxItems - pinned.count))
                    self.clipboardItems = pinned + unpinned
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
                    if let board = try? await self.services.todoStore.loadAll() {
                        self.todoBoard = board
                        self.rescheduleNextDeadlineTimer()
                    }
                    if event.importedCount > 0 {
                        self.showNotice("已从收件箱导入 \(event.importedCount) 条待办")
                    }
                }
            })
        }
    }
}
