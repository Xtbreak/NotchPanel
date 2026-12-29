import AppKit
import Foundation
import NotchPanelCore

extension AppStore {
    // MARK: - Recording & Decoupled Async Finalization

    public func toggleRecording() async {
        guard acceptsEdits, !isStartingRecording else { return }
        if isRecording {
            await stopRecording()
        } else {
            await startRecording()
        }
    }

    public func startRecording() async {
        guard acceptsEdits, !isRecording, !isStartingRecording else { return }
        isStartingRecording = true
        defer {
            isStartingRecording = false
            recordingJobs.interruptedDuringStartup = nil
            recordingJobs.didTransition()
        }
        let revision = aiConfigRevision
        let naming = canUseNaming ? settings.naming : nil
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
        guard acceptsEdits else { return }
        let asrConfig = settings.asr
        let enableASR = asrConfig.enabled && hasASRKey && !isSavingAPIConfiguration &&
            !blockedAIConfiguration && revision == aiConfigRevision
        do {
            let sessionID = try await services.audioService.startRecording(
                mode: mode,
                inputDeviceUID: settings.audio.preferredInputDeviceUID,
                enablePCMStream: enableASR
            )
            activeRecordingSessionID = sessionID
            recordingJobs.captureNaming = revision == aiConfigRevision ? naming : nil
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

            if recordingJobs.interruptedDuringStartup == sessionID {
                await stopRecording()
                return
            }
            if enableASR && revision == aiConfigRevision && !isPreparingToExit {
                let pcm = services.audioService.pcmStream(for: sessionID)
                let asrTask = Task { [weak self] in
                    guard let self, !Task.isCancelled, revision == self.aiConfigRevision,
                          self.settings.asr == asrConfig, !self.isPreparingToExit else { return }
                    for await event in self.services.cloudAIService.startRealtimeASR(
                        sessionID: sessionID,
                        pcmStream: pcm,
                        config: asrConfig
                    ) {
                        guard !Task.isCancelled else { return }
                        self.handleASREvent(event, for: sessionID)
                    }
                }
                activeASRTasks[sessionID] = asrTask
            } else {
                asrConnectionState = .idle
            }
        } catch {
            isRecording = false
            showNotice("无法启动录音：\(error.localizedDescription)")
        }
    }

    public func toggleRecordingPause() async {
        guard isRecording, let id = activeRecordingSessionID,
              recordingJobs.changingPause == nil, acceptsEdits else { return }
        recordingJobs.changingPause = id
        defer { if recordingJobs.changingPause == id { recordingJobs.changingPause = nil } }
        do {
            if isRecordingPaused {
                try await services.audioService.resumeRecording()
                guard activeRecordingSessionID == id else { return }
                isRecordingPaused = false
                recordingSegmentStartedAt = Date()
                startRecordingClock()
            } else {
                try await services.audioService.pauseRecording()
                guard activeRecordingSessionID == id else { return }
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
            guard activeRecordingSessionID == id else { return }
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

    func handleASREvent(_ event: ASREvent, for sessionID: UUID) {
        guard activeTranscripts[sessionID] != nil else { return }
        let isCurrent = activeRecordingSessionID == sessionID
        switch event {
        case .status(let state):
            if isCurrent { asrConnectionState = state }
        case .transcript(let finalText, let interimText):
            receiveTranscript(finalText, interim: interimText, for: sessionID)
        case .timedTranscript(let segments, let interimText):
            activeTranscriptSegments[sessionID] = segments
            receiveTranscript(segments.map(\.text).joined(), interim: interimText, for: sessionID)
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

    private func receiveTranscript(_ final: String, interim: String, for id: UUID) {
        let confirmed = activeTranscriptSegments[id] == nil ? final.trimmingCharacters(in: .whitespacesAndNewlines) : final
        let pending = interim.trimmingCharacters(in: .whitespacesAndNewlines)
        activeTranscripts[id] = [confirmed, pending].filter { !$0.isEmpty }.joined(separator: " ")
        if activeRecordingSessionID == id {
            liveTranscriptFinal = final
            liveTranscriptInterim = interim
        }
    }

    private func defaultRecordingTitle(at date: Date) -> String {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.dateFormat = "MM-dd HH:mm"
        return "录音 \(fmt.string(from: date))"
    }

    func handleRecorderEvent(_ event: AudioRecorderEvent) {
        switch event {
        case .started, .stopped, .paused, .resumed:
            // 启停由命令的返回值提交。迟到的流事件不得重建已停止的会话。
            break
        case .level(let mic, let sys, let mixed, let id):
            guard isRecording, !isRecordingPaused, let id, activeRecordingSessionID == id else { return }
            micLevel = mic
            systemLevel = sys
            mixedLevel = mixed
        case .captureInterrupted(let id):
            if activeRecordingSessionID == id {
                showNotice("录音写入中断，正在保存可用音频")
                Task { [weak self] in
                    guard let self, self.activeRecordingSessionID == id else { return }
                    await self.stopRecording()
                }
            } else if isStartingRecording {
                recordingJobs.interruptedDuringStartup = id
            }
        case .failed(let message, let id):
            // 未指定编号的旧实现也会在封包失败后发事件。错误由原 stop 调用上报。
            guard let id, activeRecordingSessionID == id else { return }
            recordingJobs.stopFailed = true
            resetCapture()
            cancelRecordingFinalizer(id: id)
            showNotice("录音异常：\(message)")
        }
    }

    private func resetCapture() {
        isRecording = false
        isRecordingPaused = false
        recordingJobs.changingPause = nil
        recordingJobs.captureNaming = nil
        recordingSourceMode = settings.audio.defaultSourceMode
        activeRecordingSessionID = nil
        liveSpeakerNames = [:]
        recordingTimerTask?.cancel()
        recordingTimerTask = nil
        micLevel = 0
        systemLevel = 0
        mixedLevel = 0
        asrConnectionState = .idle
    }

    /// 停止后立即释放前台态。音频完成落盘后才允许该会话发起命名。
    public func stopRecording() async {
        guard isRecording, let id = activeRecordingSessionID else { return }
        let revision = aiConfigRevision
        let config = canUseNaming && recordingJobs.captureNaming == settings.naming ? settings.naming : nil
        let initial = [liveTranscriptFinal, liveTranscriptInterim]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        // 封包期间可以开始另一条录音，名字和本次的音频一起交付。
        let speakerNames = liveSpeakerNames
        resetCapture()
        recordingJobs.finishing.insert(id)
        isSavingRecording = true
        defer {
            recordingJobs.finishing.remove(id)
            isSavingRecording = !isRecording && !recordingJobs.finishing.isEmpty
            recordingJobs.didTransition()
        }

        do {
            let file = try await services.audioService.stopRecording()
            guard file.sessionID == id else {
                cancelRecordingFinalizer(id: id)
                recordingJobs.stopFailed = true
                showNotice("录音编号不一致，请检查音频文件")
                return
            }
            let received = activeTranscripts[id] ?? ""
            let text = received.isEmpty ? initial : received
            let item = RecordingItem(
                id: id, title: defaultRecordingTitle(at: file.createdAt),
                groupName: "录音", relativeAudioPath: file.relativeAudioPath,
                durationSeconds: file.durationSeconds, sourceMode: file.sourceMode,
                transcript: text, transcriptSegments: deliveredSegments(id: id, text: text),
                speakerNames: speakerNames.isEmpty ? nil : speakerNames,
                createdAt: file.createdAt,
                processingStatus: file.isPartial ? .failed("仅保存部分音频") :
                    (activeASRTasks[id] == nil ? .ready : .transcribing)
            )
            let index = recordings.firstIndex(where: { $0.createdAt <= file.createdAt }) ?? recordings.endIndex
            recordings.insert(item, at: index)
            if !isRecording, index == 0 { selectedRecordingID = id }
            let saved = await persistRecording(item).value
            if file.isPartial {
                recordingJobs.stopFailed = true
                showNotice(saved ? "录音中断，已保留部分音频" : "录音中断，部分音频已保留，索引待重试")
            }
            guard activeTranscripts[id] != nil, recordings.contains(where: { $0.id == id }) else {
                cancelRecordingFinalizer(id: id)
                return
            }
            finishTranscript(for: item, revision: revision, naming: saved && !file.isPartial ? config : nil)
        } catch {
            cancelRecordingFinalizer(id: id)
            recordingJobs.stopFailed = true
            showNotice("录音保存失败：\(error.localizedDescription)")
        }
    }
}
