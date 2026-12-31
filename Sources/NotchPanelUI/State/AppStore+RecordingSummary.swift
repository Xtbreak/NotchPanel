import Foundation
import NotchPanelCore

extension AppStore {
    struct SummaryJob {
        let recordingID: UUID
        let token: UUID
        let task: Task<String?, Never>
        var isSaving = false
    }

    enum SummaryOutcome {
        case note(UUID)
        case failure(String)
    }

    func summaryFailure(for id: UUID) -> String? {
        guard case .failure(let message) = summaryResults[id] else { return nil }
        return message
    }

    func summaryNoteID(for id: UUID) -> UUID? {
        guard case .note(let noteID) = summaryResults[id],
              notes.contains(where: { $0.id == noteID }) else { return nil }
        return noteID
    }

    func summaryNeedsSave(for id: UUID) -> Bool {
        guard let noteID = summaryNoteID(for: id) else { return false }
        return writes.failedNotes.contains(noteID)
    }

    func cancelRecordingSummary() {
        summaryJob?.task.cancel()
        summaryJob = nil
    }

    /// 在当前主线程回合完成校验和占位，弹层退场或工作台收起都不拥有任务。
    func startBackgroundSummary(recordingID: UUID, preset: SummaryPromptPreset) -> String? {
        guard !isGeneratingSummary else { return "已有录音正在后台生成笔记" }
        guard summarizingRecordingID == recordingID else { return "请重新选择录音" }
        if let error = submitSummary(recordingID: recordingID, preset: preset) { return error }
        closeRecordingSummarySheet()
        return nil
    }

    /// 保留显式等待生成并打开笔记的调用方式。后台入口不会执行页面跳转。
    public func summarizeRecordingToNote(recordingID: UUID, preset: SummaryPromptPreset) async -> String? {
        if let error = submitSummary(recordingID: recordingID, preset: preset) { return error }
        guard let job = summaryJob else { return "总结已取消" }
        let error = await withTaskCancellationHandler {
            await job.task.value
        } onCancel: { job.task.cancel() }
        if error == nil, !Task.isCancelled, !job.task.isCancelled,
           summarizingRecordingID == recordingID, let noteID = summaryNoteID(for: recordingID) {
            closeRecordingSummarySheet()
            selectNote(id: noteID)
            selectedTab = .notes
        }
        return error
    }

    private func submitSummary(recordingID id: UUID, preset: SummaryPromptPreset) -> String? {
        guard acceptsEdits else { return "录音数据正在保存" }
        guard !isGeneratingSummary else { return "已有录音正在后台生成笔记" }
        guard !summaryNeedsSave(for: id) else { return "上次的笔记尚未保存，请先重试保存" }
        guard canUseNaming else { return "请先在「设置 → 录音与音频」中开启智能命名并配置密钥" }
        guard let item = recordings.first(where: { $0.id == id }) else { return "未找到该录音记录" }
        guard item.processingStatus != .transcribing else { return "正在完成转写，请稍后再试" }
        let plain = item.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !plain.isEmpty else { return "当前录音暂无转写正文" }
        let annotated = item.transcriptForSummary
        let transcript = annotated ?? plain
        var prompt = preset
        if annotated != nil {
            if prompt.systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                prompt.systemPrompt = "请将录音转写整理为结构清晰的中文 Markdown 笔记。"
            }
            prompt.systemPrompt += "\n转写中【】标记发言人。保留重要观点的发言归属，使用给定的姓名或编号。未确定的身份不要猜测，发言人不一定是行动项负责人。"
        }
        let title = item.title
        let revision = aiConfigRevision
        let config = settings.naming
        let token = UUID()
        let service = services.cloudAIService
        let task = Task<String?, Never> { [weak self] in
            defer {
                if self?.summaryJob?.token == token { self?.summaryJob = nil }
            }
            @MainActor func current() -> Bool {
                guard let self, !Task.isCancelled, self.summaryJob?.token == token,
                      self.aiConfigRevision == revision, self.settings.naming == config,
                      self.canUseNaming else { return false }
                return self.recordings.contains { $0.id == id }
            }
            guard current() else { return "总结已取消" }
            do {
                let result = try await service.summarizeRecordingToNote(
                    transcript: transcript, recordingTitle: title, prompt: prompt, config: config
                )
                guard let self, current() else { return "总结已取消" }
                let body = RecordingSummaryBody(result.markdownBody, title: result.title)
                let note = NoteItem(title: result.title, groupName: result.groupName, content: String(body.content))
                self.summaryJob?.isSaving = true
                self.notes.insert(note, at: 0)
                self.summaryResults[id] = .note(note.id)
                self.ensureCategoryPersisted(note.groupName, scope: .note)
                let saved = await self.persistNote(note).value
                guard !Task.isCancelled, self.summaryJob?.token == token,
                      self.notes.contains(where: { $0.id == note.id }) else { return "总结已取消" }
                guard saved else { return "笔记尚未写入磁盘，内容已在笔记中保留" }
                if current(), self.isWorkspaceExpanded { self.showNotice("已总结并写入笔记「\(note.title)」") }
                return nil
            } catch {
                guard let self, current() else { return "总结已取消" }
                let message: String
                if let network = error as? URLError {
                    message = (network.code == .timedOut ? APIConnectionErrorCode.timeout : .network).localizedMessage
                } else {
                    message = (error as? LocalizedError)?.errorDescription ?? "生成笔记失败，请稍后重试"
                }
                self.summaryResults[id] = .failure(message)
                if self.isWorkspaceExpanded { self.showNotice("总结失败，\(message)") }
                return message
            }
        }
        summaryJob = SummaryJob(recordingID: id, token: token, task: task)
        return nil
    }

    /// 本地落盘失败只重写同一份笔记，不再发起模型请求。
    func retrySummarySave(for id: UUID) {
        guard acceptsEdits, !isGeneratingSummary, summaryNeedsSave(for: id),
              let noteID = summaryNoteID(for: id), let note = notes.first(where: { $0.id == noteID }) else { return }
        let token = UUID()
        noteSaveTasks.removeValue(forKey: noteID)?.cancel()
        let write = persistNote(note)
        let task = Task<String?, Never> { [weak self] in
            let saved = await write.value
            guard let self, self.summaryJob?.token == token else { return "保存已取消" }
            self.summaryJob = nil
            guard saved else { return "笔记保存失败" }
            if self.isWorkspaceExpanded && self.summaryNoteID(for: id) == noteID {
                self.showNotice("已保存笔记「\(note.title)」")
            }
            return nil
        }
        summaryJob = SummaryJob(recordingID: id, token: token, task: task, isSaving: true)
    }
}

/// 只拆出服务已经提取为标题的首行，不改动小节、代码缩进或正文中同名的行。
struct RecordingSummaryBody {
    let content: Substring
    let titlePrefix: Substring

    init(_ markdown: String, title: String) {
        var rest = markdown[...]
        if markdown.hasPrefix("# ") {
            let first = markdown.prefix { !$0.isNewline }
            let heading = first.dropFirst(2).trimmingCharacters(in: .whitespaces)
            if !heading.isEmpty, heading == title.trimmingCharacters(in: .whitespaces) {
                rest = markdown[first.endIndex...]
                while let newline = rest.firstIndex(where: \.isNewline),
                      rest[..<newline].allSatisfy(\.isWhitespace) {
                    rest = rest[rest.index(after: newline)...]
                }
            }
        }
        content = rest
        titlePrefix = markdown[..<rest.startIndex]
    }
}
