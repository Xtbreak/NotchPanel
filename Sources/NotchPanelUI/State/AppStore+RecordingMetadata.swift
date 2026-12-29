import AppKit
import Foundation
import NotchPanelCore

extension AppStore {
    /// 转写结果只更新正文。命名结果必须再次核对当前记录与配置，避免覆盖用户编辑。
    func finishTranscript(for original: RecordingItem, revision: UInt64, naming: NamingAPIConfig?) {
        let id = original.id
        let asr = activeASRTasks[id]
        recordingJobs.finalizers[id] = Task { [weak self] in
            await asr?.value
            guard let self, !Task.isCancelled else { return }
            self.recordingJobs.finalizers[id] = nil
            self.activeASRTasks[id] = nil
            guard let index = self.mergeDeliveredTranscript(id: id, persist: true) else { return }
            guard let naming, self.canName(revision, config: naming),
                  self.recordings[index].title == original.title,
                  self.recordingJobs.naming[id] == nil,
                  !self.recordings[index].transcript.isEmpty else { return }
            self.beginNaming(self.recordings[index], revision: revision, config: naming,
                             originalGroup: original.groupName, manual: false)
        }
    }

    public func deleteRecording(id: UUID) {
        guard acceptsEdits else { return }
        guard let idx = recordings.firstIndex(where: { $0.id == id }) else { return }
        cancelNaming(id)
        cancelRecordingFinalizer(id: id)
        if summaryJob?.recordingID == id { cancelRecordingSummary() }
        if summarizingRecordingID == id { closeRecordingSummarySheet() }
        summaryResults[id] = nil
        let removed = recordings.remove(at: idx)
        if selectedRecordingID == id {
            selectedRecordingID = recordings.isEmpty ? nil : recordings[min(idx, recordings.count - 1)].id
        }
        stageDeletion(.recording(item: removed, index: idx))
    }

    private func canName(_ revision: UInt64, config: NamingAPIConfig) -> Bool {
        !isChangingDataDirectory && !isPreparingToExit && canUseNaming &&
        aiConfigRevision == revision && settings.naming == config
    }

    private func cancelNaming(_ id: UUID) {
        guard let job = recordingJobs.naming.removeValue(forKey: id) else { return }
        job.task.cancel()
        if let index = recordings.firstIndex(where: { $0.id == id }),
           recordings[index].processingStatus == .naming {
            recordings[index].processingStatus = .ready
        }
    }

    func cancelRecordingAI() {
        recordingJobs.captureNaming = nil
        for id in Array(recordingJobs.naming.keys) { cancelNaming(id) }
        // 已进入本地保存阶段的笔记交给写入队列收尾，改模型不会提前释放任务。
        if summaryJob?.isSaving != true { cancelRecordingSummary() }
    }

    public func renameRecordingSmartly(id: UUID) {
        guard acceptsEdits else { return }
        guard canUseNaming else {
            showNotice("请先在「设置 → 录音与音频」中开启智能命名并配置密钥")
            return
        }
        guard let source = recordings.first(where: { $0.id == id }) else { return }
        guard !source.transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            showNotice("暂无转写文本可供智能命名")
            return
        }
        beginNaming(source, revision: aiConfigRevision, config: settings.naming,
                    originalGroup: source.groupName, manual: true)
    }

    private func beginNaming(_ source: RecordingItem, revision: UInt64, config: NamingAPIConfig,
                             originalGroup: String, manual: Bool) {
        let id = source.id
        let token = UUID()
        guard let index = recordings.firstIndex(where: { $0.id == id }),
              canName(revision, config: config) else { return }
        cancelNaming(id)
        if recordings[index].processingStatus == .ready { recordings[index].processingStatus = .naming }
        let task = Task { [weak self] in
            guard let self else { return }
            defer {
                if self.recordingJobs.naming[id]?.token == token {
                    self.recordingJobs.naming[id] = nil
                    if let idx = self.recordings.firstIndex(where: { $0.id == id }),
                       self.recordings[idx].processingStatus == .naming {
                        self.recordings[idx].processingStatus = .ready
                    }
                }
            }
            guard !Task.isCancelled, self.canName(revision, config: config) else { return }
            let meta = try? await self.services.cloudAIService.generateSmartMetadata(
                text: source.transcript, kind: .recording, existingCategories: self.recordingCategories, config: config
            )
            guard !Task.isCancelled, self.canName(revision, config: config),
                  self.recordingJobs.naming[id]?.token == token,
                  let idx = self.recordings.firstIndex(where: { $0.id == id }),
                  self.recordings[idx].title == source.title else { return }
            guard let meta else {
                if manual { self.showNotice("智能命名请求失败") }
                return
            }
            self.recordings[idx].title = meta.title
            if let grp = meta.groupName, !grp.isEmpty, self.recordings[idx].groupName == originalGroup {
                self.recordings[idx].groupName = grp
                self.ensureCategoryPersisted(grp, scope: .recording)
            }
            let saved = await self.persistRecording(self.recordings[idx]).value
            if manual, saved, !Task.isCancelled { self.showNotice("已更新智能标题与类别") }
        }
        recordingJobs.naming[id] = .init(token: token, task: task)
    }

    public func renameRecording(id: UUID, title: String) {
        guard acceptsEdits else { return }
        guard let idx = recordings.firstIndex(where: { $0.id == id }) else { return }
        let trimmed = String(title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
        guard !trimmed.isEmpty, trimmed != recordings[idx].title else { return }
        cancelNaming(id)
        recordings[idx].title = trimmed
        persistRecording(recordings[idx])
        showNotice("已更新录音标题")
    }

    public func revealRecordingInFinder(id: UUID) {
        guard let item = recordings.first(where: { $0.id == id }) else { return }
        let url = services.recordingStore.audioFileURL(for: item.relativeAudioPath)
        guard FileManager.default.fileExists(atPath: url.path) else {
            showNotice("未找到本地音频文件")
            return
        }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    public func openRecordingSummarySheet(for id: UUID) {
        guard !isGeneratingSummary else {
            showNotice("已有录音正在后台生成笔记")
            return
        }
        guard let item = recordings.first(where: { $0.id == id }) else { return }
        guard !item.transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            showNotice("当前录音暂无转写正文，无法总结到笔记")
            return
        }
        summarizingRecordingID = id
    }

    public func closeRecordingSummarySheet() {
        summarizingRecordingID = nil
    }

    public func saveSummaryPresets(_ presets: [SummaryPromptPreset], selectedID: String) {
        guard acceptsEdits else { return }
        var next = settings
        next.summaryPresets = presets.isEmpty ? SummaryPromptPreset.builtInDefaults : presets
        next.selectedSummaryPresetID = selectedID
        saveSettings(next)
    }
}
