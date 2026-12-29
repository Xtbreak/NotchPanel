import Foundation
import NotchPanelCore

/// 同一工作台内的本地写入按发起顺序完成。退出或迁移必须等到队尾稳定。
@MainActor
final class LocalWrites {
    private var tail: Task<Bool, Never>?
    private var sequence: UInt64 = 0
    var lastBoard = TodoBoardSnapshot()
    var boardUnreadable = false
    var boardFailed = false
    var settingsFailed = false
    var mutationFailedDuringFlush = false
    var failedNotes = Set<UUID>()
    var pendingBoardWrite = false
    var finishedExit = false
    var pendingRelaunch = false
    var monitorUpdate: Task<Void, Never>?
    var shortcutUpdate: Task<Void, Never>?

    @discardableResult
    func enqueue(_ work: @escaping @MainActor () async -> Bool) -> Task<Bool, Never> {
        let previous = tail
        sequence &+= 1
        let ticket = sequence
        let task = Task { @MainActor in
            _ = await previous?.value
            let result = await work()
            if ticket == self.sequence { self.tail = nil }
            return result
        }
        tail = task
        return task
    }

    func drain() async {
        while let tail { _ = await tail.value }
    }
}

extension AppStore {
    var acceptsEdits: Bool { !isPreparingToExit && !isChangingDataDirectory }

    var canEditTodos: Bool {
        guard acceptsEdits else { return false }
        if !writes.boardUnreadable { return true }
        showNotice("待办读取失败，已暂停写入并保留原数据")
        return false
    }

    func reloadTodos() async {
        _ = await writes.enqueue { [self] in
            do {
                let fresh = try await services.todoStore.loadAll()
                let merged = try fresh.merging(todoBoard, replacing: writes.lastBoard)
                writes.lastBoard = fresh
                writes.boardUnreadable = false
                todoBoard = merged
                if let reminder = activeReminder,
                   !merged.items.contains(where: { $0.id == reminder.id && !$0.isDone }) {
                    activeReminder = nil
                }
                rescheduleNextDeadlineTimer()
                return true
            } catch {
                deadlineTimerTask?.cancel()
                writes.boardUnreadable = true
                showNotice("待办读取失败，已暂停写入并保留原数据")
                return false
            }
        }.value
    }

    func persistTodoBoard() {
        guard !writes.pendingBoardWrite else { return }
        writes.pendingBoardWrite = true
        writes.enqueue { [self] in
            writes.pendingBoardWrite = false
            guard !writes.boardUnreadable else {
                writes.boardFailed = true
                showNotice("待办未能读取，本次修改未写入")
                return false
            }
            let snapshot = todoBoard
            do {
                let saved = try await services.todoStore.merge(snapshot, replacing: writes.lastBoard)
                writes.lastBoard = saved
                let merged = try saved.merging(todoBoard, replacing: snapshot)
                if todoBoard != merged {
                    todoBoard = merged
                    rescheduleNextDeadlineTimer()
                }
                writes.boardFailed = false
                return true
            } catch {
                writes.boardFailed = true
                showNotice("待办保存失败，保留本次修改以便重试")
                return false
            }
        }
    }

    @discardableResult
    func persistNote(_ item: NoteItem) -> Task<Bool, Never> {
        writes.enqueue { [self] in
            do {
                try await services.noteStore.upsert(item)
                writes.failedNotes.remove(item.id)
                await syncNoteFile(item)
                return true
            } catch {
                writes.failedNotes.insert(item.id)
                showNotice("笔记保存失败，已保留修改")
                return false
            }
        }
    }

    func deleteSavedNote(_ note: NoteItem) {
        writes.enqueue { [self] in
            do {
                try await services.noteStore.delete(id: note.id)
                writes.failedNotes.remove(note.id)
                noteSaveVersions[note.id] = nil
                await finishNoteFileDeletion(note.id)
                return true
            } catch {
                if !notes.contains(where: { $0.id == note.id }) { notes.insert(note, at: 0) }
                writes.failedNotes.insert(note.id)
                if !acceptsEdits { writes.mutationFailedDuringFlush = true }
                showNotice("删除失败，已恢复笔记")
                return false
            }
        }
    }

    func persistClipboard(success: String? = nil,
                          _ work: @escaping @Sendable (any ClipboardStoreProtocol) async throws -> Void) {
        writes.enqueue { [self] in
            do {
                try await work(services.clipboardStore)
                if let success { showNotice(success) }
                return true
            } catch {
                if !acceptsEdits { writes.mutationFailedDuringFlush = true }
                await reloadClipboard()
                showNotice("剪贴板历史未能更新")
                return false
            }
        }
    }

    func reloadClipboard() async {
        do {
            clipboardItems = try await services.clipboardStore.loadRecent(limit: settings.clipboard.maxItems)
        } catch {
            showNotice("剪贴板历史读取失败")
        }
    }

    private func flushLocalWrites() async -> Bool {
        flushPendingNoteSaves()
        commitPendingDeletion()
        await writes.drain()
        if writes.boardFailed { persistTodoBoard() }
        for item in notes where writes.failedNotes.contains(item.id) { persistNote(item) }
        if writes.settingsFailed {
            do {
                try await services.settingsStore.save(settings)
                writes.settingsFailed = false
            } catch {
                showNotice("设置保存失败，请检查磁盘空间")
            }
        }
        await writes.drain()
        defer { writes.mutationFailedDuringFlush = false }
        return writes.failedNotes.isEmpty && !writes.boardFailed && !writes.settingsFailed
            && !writes.mutationFailedDuringFlush
    }

    /// NSApplication 在 applicationShouldTerminate 期间等待，不能将异步封包留到 willTerminate。
    public func prepareForTermination() async -> Bool {
        if writes.finishedExit { return true }
        guard !isPreparingToExit, !isChangingDataDirectory else { return false }
        finishPendingTodoEdit()
        isPreparingToExit = true
        stopNoteFiles()
        deadlineTimerTask?.cancel()
        invalidateAITasks(asr: false)
        let recordingsOK = await finishRecordingsForExit()
        await services.todoInboxService?.stop()
        await services.clipboardMonitor.stop()
        let saved = await flushLocalWrites()
        let filesReady = await finishRecordingsForExit()
        if recordingsOK && filesReady && saved {
            await writes.monitorUpdate?.value
            await writes.shortcutUpdate?.value
            await services.agentMonitor.stop()
            writes.finishedExit = true
            return true
        }
        isPreparingToExit = false
        await resumeDataServices()
        showNotice("仍有数据未能保存，已取消退出，请重试")
        return false
    }

    func resumeDataServices() async {
        startNoteFiles()
        await services.clipboardMonitor.start(maxItems: settings.clipboard.maxItems)
        await activeTodoInbox?.start()
        await reloadClipboard()
        rescheduleNextDeadlineTimer()
    }

    func prepareDirectoryChange() async -> Bool {
        guard !writes.pendingRelaunch else {
            showNotice("请先重启以使用已迁移的目录")
            return false
        }
        guard !isPreparingToExit, !isChangingDataDirectory, !isRecording,
              !isStartingRecording, !isSavingRecording, !isSavingAPIConfiguration else {
            showNotice("请先结束录音并等待保存完成")
            return false
        }
        finishPendingTodoEdit()
        isChangingDataDirectory = true
        stopNoteFiles()
        deadlineTimerTask?.cancel()
        invalidateAITasks(asr: false)
        await services.todoInboxService?.stop()
        await services.clipboardMonitor.stop()
        let saved = await flushLocalWrites()
        if saved, await finishRecordingsForExit() { return true }
        await finishDirectoryChange()
        showNotice("仍有数据未能保存，已取消迁移")
        return false
    }

    func finishDirectoryChange(relaunching: Bool = false) async {
        isChangingDataDirectory = false
        if !relaunching { await resumeDataServices() }
    }
}
