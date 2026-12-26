import AppKit
import Foundation
import NotchPanelCore

extension AppStore {
    // MARK: - Recording & Decoupled Async Finalization

    public func toggleRecording() async {
        guard !isStartingRecording else { return }
        if isRecording {
            await stopRecording()
        } else {
            await startRecording()
        }
    }

    public func startRecording() async {
        guard !isRecording, !isStartingRecording else { return }
        isStartingRecording = true
        defer { isStartingRecording = false }
        let mode = recordingSourceMode
        if !services.isMockMode && (mode == .microphone || mode == .dual) {
            let micState = SystemPermissionHelper.microphoneState
            if micState == .notDetermined {
                let granted = await SystemPermissionHelper.requestOrOpenMicrophonePermission()
                guard granted else {
                    showNotice("请先授予麦克风权限后再开始录音")
                    return
                }
            } else if micState == .denied {
                showNotice("缺少麦克风权限，已为你打开系统设置")
                SystemPermissionHelper.openMicrophoneSettings()
                collapseWorkspace()
                return
            }
        }
        let enableASR = settings.asr.enabled && hasASRKey
        do {
            let sessionID = try await services.audioService.startRecording(
                mode: mode,
                inputDeviceUID: settings.audio.preferredInputDeviceUID,
                enablePCMStream: enableASR
            )
            activeRecordingSessionID = sessionID
            isRecording = true
            isRecordingPaused = false
            isSavingRecording = false
            accumulatedRecordingSeconds = 0
            recordingSegmentStartedAt = Date()
            recordingElapsed = 0
            liveTranscriptFinal = ""
            liveTranscriptInterim = ""
            hadAudioGap = false
            asrConnectionState = enableASR ? .connecting : .idle
            activeTranscripts[sessionID] = ""

            startRecordingClock()

            if enableASR {
                let pcm = services.audioService.pcmStream(for: sessionID)
                let asrConfig = settings.asr
                let asrTask = Task { [weak self] in
                    guard let self else { return }
                    for await event in self.services.cloudAIService.startRealtimeASR(
                        sessionID: sessionID,
                        pcmStream: pcm,
                        config: asrConfig
                    ) {
                        self.handleASREvent(event, for: sessionID)
                    }
                }
                activeASRTasks[sessionID] = asrTask
            }
        } catch {
            isRecording = false
            showNotice("无法启动录音：\(error.localizedDescription)")
        }
    }

    public func toggleRecordingPause() async {
        guard isRecording else { return }
        do {
            if isRecordingPaused {
                try await services.audioService.resumeRecording()
                isRecordingPaused = false
                recordingSegmentStartedAt = Date()
                startRecordingClock()
            } else {
                try await services.audioService.pauseRecording()
                accumulatedRecordingSeconds += Date().timeIntervalSince(recordingSegmentStartedAt)
                recordingElapsed = accumulatedRecordingSeconds
                isRecordingPaused = true
                recordingTimerTask?.cancel()
                recordingTimerTask = nil
                micLevel = 0
                systemLevel = 0
                mixedLevel = 0
            }
        } catch {
            showNotice("切换暂停状态失败：\(error.localizedDescription)")
        }
    }

    private func startRecordingClock() {
        recordingTimerTask?.cancel()
        let accumulated = accumulatedRecordingSeconds
        let started = recordingSegmentStartedAt
        recordingTimerTask = Task { [weak self] in
            // 时钟只显示整秒，按下个秒边界唤醒。暂停续录保留小数，延迟后按时间重新计算。
            while !Task.isCancelled {
                let elapsed = max(0, accumulated + Date().timeIntervalSince(started))
                let next = elapsed.rounded(.down) + 1
                do { try await Task.sleep(for: .seconds(next - elapsed)) }
                catch { return }
                guard let self, self.isRecording, !self.isRecordingPaused else { return }
                self.recordingElapsed = max(0, accumulated + Date().timeIntervalSince(started))
            }
        }
    }

    /// 停止后立即释放前台录音态以支持无缝连续录音，落盘、转写收尾与智能命名在后台独立完成
    public func stopRecording() async {
        guard isRecording else { return }
        let finishingSessionID = activeRecordingSessionID
        if let finishingSessionID {
            stoppedSessionIDs.insert(finishingSessionID)
        }
        isRecording = false
        isRecordingPaused = false
        recordingSourceMode = settings.audio.defaultSourceMode
        isSavingRecording = true
        activeRecordingSessionID = nil
        recordingTimerTask?.cancel()
        recordingTimerTask = nil

        let capturedTranscript = finishingSessionID.flatMap { activeTranscripts[$0] }
            ?? liveTranscriptFinal
        let fallbackInterim = liveTranscriptInterim
        let initialTranscript = [capturedTranscript, fallbackInterim]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")

        do {
            let completed = try await services.audioService.stopRecording()
            let placeholderTitle = defaultRecordingTitle(at: completed.createdAt)
            let newItem = RecordingItem(
                id: completed.sessionID,
                title: placeholderTitle,
                groupName: "录音",
                relativeAudioPath: completed.relativeAudioPath,
                durationSeconds: completed.durationSeconds,
                sourceMode: completed.sourceMode,
                transcript: initialTranscript,
                createdAt: completed.createdAt,
                processingStatus: settings.naming.enabled && hasNamingKey ? .naming : .ready
            )
            recordings.insert(newItem, at: 0)
            selectedRecordingID = newItem.id
            isSavingRecording = false
            try? await services.recordingStore.upsert(newItem)

            let asrTask = finishingSessionID.flatMap { activeASRTasks[$0] }
            let namingConfig = settings.naming
            let shouldName = namingConfig.enabled && hasNamingKey

            Task { [weak self] in
                guard let self else { return }
                await asrTask?.value
                let finalTranscript = self.activeTranscripts.removeValue(forKey: completed.sessionID)
                    ?? initialTranscript
                self.activeASRTasks.removeValue(forKey: completed.sessionID)

                var updated = newItem
                if !finalTranscript.isEmpty {
                    updated.transcript = finalTranscript
                }

                if shouldName && !updated.transcript.isEmpty {
                    updated.processingStatus = .naming
                    self.updateRecordingInMemory(updated)
                    let candidates = self.recordingCategories
                    if let meta = try? await self.services.cloudAIService.generateSmartMetadata(
                        text: updated.transcript,
                        kind: .recording,
                        existingCategories: candidates,
                        config: namingConfig
                    ) {
                        updated.title = meta.title
                        if let grp = meta.groupName, !grp.isEmpty {
                            updated.groupName = grp
                            self.ensureCategoryPersisted(grp, scope: .recording)
                        }
                    }
                }
                updated.processingStatus = .ready
                self.updateRecordingInMemory(updated)
                try? await self.services.recordingStore.upsert(updated)
            }
        } catch {
            isSavingRecording = false
            showNotice("录音保存失败：\(error.localizedDescription)")
        }
    }

    private func handleASREvent(_ event: ASREvent, for sessionID: UUID) {
        let isCurrent = activeRecordingSessionID == sessionID
        switch event {
        case .status(let state):
            if isCurrent { asrConnectionState = state }
        case .transcript(let finalText, let interimText):
            activeTranscripts[sessionID] = finalText
            if isCurrent {
                liveTranscriptFinal = finalText
                liveTranscriptInterim = interimText
            }
        case .audioGap:
            if isCurrent { hadAudioGap = true }
        case .finished(let finalText):
            if !finalText.isEmpty { activeTranscripts[sessionID] = finalText }
            if isCurrent {
                liveTranscriptFinal = finalText
                liveTranscriptInterim = ""
                asrConnectionState = .idle
            }
        case .failed(let msg):
            if isCurrent { asrConnectionState = .failed(msg) }
        }
    }

    private func updateRecordingInMemory(_ item: RecordingItem) {
        if let idx = recordings.firstIndex(where: { $0.id == item.id }) {
            recordings[idx] = item
        }
    }

    public func deleteRecording(id: UUID) {
        guard let idx = recordings.firstIndex(where: { $0.id == id }) else { return }
        let removed = recordings.remove(at: idx)
        if selectedRecordingID == id {
            selectedRecordingID = recordings.isEmpty ? nil : recordings[min(idx, recordings.count - 1)].id
        }
        stageDeletion(.recording(item: removed, index: idx))
    }

    public func renameRecordingSmartly(id: UUID) {
        guard settings.naming.enabled, hasNamingKey else {
            showNotice("请先在「设置 → 录音与音频」中开启智能命名并配置密钥")
            return
        }
        guard let idx = recordings.firstIndex(where: { $0.id == id }) else { return }
        let source = recordings[idx]
        guard !source.transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            showNotice("暂无转写文本可供智能命名")
            return
        }
        recordings[idx].processingStatus = .naming
        let namingConfig = settings.naming
        let candidateCategories = recordingCategories
        Task { [weak self] in
            guard let self else { return }
            var updated = source
            if let meta = try? await self.services.cloudAIService.generateSmartMetadata(
                text: source.transcript,
                kind: .recording,
                existingCategories: candidateCategories,
                config: namingConfig
            ) {
                updated.title = meta.title
                if let grp = meta.groupName, !grp.isEmpty {
                    updated.groupName = grp
                    self.ensureCategoryPersisted(grp, scope: .recording)
                }
                updated.processingStatus = .ready
                self.updateRecordingInMemory(updated)
                try? await self.services.recordingStore.upsert(updated)
                self.showNotice("已更新智能标题与类别")
            } else {
                updated.processingStatus = .ready
                self.updateRecordingInMemory(updated)
                self.showNotice("智能命名请求失败")
            }
        }
    }

    public func renameRecording(id: UUID, title: String) {
        guard let idx = recordings.firstIndex(where: { $0.id == id }) else { return }
        let trimmed = String(title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
        guard !trimmed.isEmpty, trimmed != recordings[idx].title else { return }
        recordings[idx].title = trimmed
        let updated = recordings[idx]
        Task { try? await services.recordingStore.upsert(updated) }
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
        var next = settings
        next.summaryPresets = presets.isEmpty ? SummaryPromptPreset.builtInDefaults : presets
        next.selectedSummaryPresetID = selectedID
        saveSettings(next)
    }

    /// 按选定提示词将录音转写总结为 Markdown 笔记，成功后自动持久化并跳转到笔记页；失败时返回脱敏错误信息。
    public func summarizeRecordingToNote(recordingID: UUID, preset: SummaryPromptPreset) async -> String? {
        guard settings.naming.enabled, hasNamingKey else {
            return "请先在「设置 → 录音与音频」中开启智能命名并配置密钥"
        }
        guard let recording = recordings.first(where: { $0.id == recordingID }) else {
            return "未找到该录音记录"
        }
        let transcript = recording.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !transcript.isEmpty else {
            return "当前录音暂无转写正文"
        }
        do {
            let summary = try await services.cloudAIService.summarizeRecordingToNote(
                transcript: transcript,
                recordingTitle: recording.title,
                prompt: preset,
                config: settings.naming
            )
            let note = NoteItem(
                title: summary.title,
                groupName: summary.groupName,
                content: summary.markdownBody
            )
            notes.insert(note, at: 0)
            selectedNoteID = note.id
            ensureCategoryPersisted(note.groupName, scope: .note)
            try? await services.noteStore.upsert(note)
            summarizingRecordingID = nil
            selectedTab = .notes
            showNotice("已总结并写入笔记「\(note.title)」")
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    private func defaultRecordingTitle(at date: Date) -> String {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.dateFormat = "MM-dd HH:mm"
        return "录音 \(fmt.string(from: date))"
    }
}
