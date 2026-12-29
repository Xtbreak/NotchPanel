import Foundation
import NotchPanelCore

extension AppStore {
    var asrSettingsBusy: Bool {
        isStartingRecording || isRecording || !recordingJobs.finishing.isEmpty || !activeASRTasks.isEmpty
    }

    var canUseNaming: Bool {
        settings.naming.enabled && hasNamingKey && apiSaveKind != .configuration &&
            !blockedAIConfiguration && !isPreparingToExit && !isChangingDataDirectory
    }

    func invalidateAITasks(asr: Bool) {
        aiConfigRevision &+= 1
        cancelRecordingAI()
        noteNamingTasks.values.forEach { $0.cancel() }
        noteNamingTasks.removeAll()
        if asr {
            activeASRTasks.values.forEach { $0.cancel() }
            asrConnectionState = .idle
        }
    }

    @discardableResult
    public func saveAPIConfiguration(
        asr: ASRConfig,
        asrKeyInput: String,
        naming: NamingAPIConfig,
        namingKeyInput: String
    ) async -> Bool {
        guard !isSavingAPIConfiguration, !isPreparingToExit, !isChangingDataDirectory else { return false }
        let asrKey = asrKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
        let namingKey = namingKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
        let updateASR = !asrKey.isEmpty || asr != settings.asr
        if updateASR && asrSettingsBusy {
            showNotice("请在录音和转写结束后更改转写配置")
            return false
        }
        if asr.enabled && (asr.keyAccount != settings.asr.keyAccount || !settings.asr.enabled) &&
            asrKey.isEmpty && !configuredASRAccounts.contains(asr.keyAccount) {
            showNotice("请先输入\(asr.displayName)的转写密钥")
            return false
        }
        // 单独切换分离开关只影响下一次录音，保存期间也允许已有纪要和命名正常完成。
        var speakerChange = settings.asr
        speakerChange.doubaoSpeakerDiarization.toggle()
        let onlySpeaker = asr == speakerChange && asrKey.isEmpty && namingKey.isEmpty && naming == settings.naming
        apiSaveKind = onlySpeaker ? .speakerPreference : .configuration
        defer { apiSaveKind = nil }
        if !onlySpeaker && (updateASR || !namingKey.isEmpty || naming != settings.naming) {
            invalidateAITasks(asr: updateASR)
        }

        return await writes.enqueue { [self] in
            var next = settings
            next.asr = asr
            next.naming = naming
            var partial = false
            do {
                if let secure = services.settingsStore as? any APIConfigurationStore {
                    try await secure.commitAPISettings(next, asrKey: asrKey.isEmpty ? nil : asrKey,
                                                       namingKey: namingKey.isEmpty ? nil : namingKey)
                } else {
                    // 内存模拟和旧协议适配。生产容器始终走上面的联合提交。
                    guard services.isMockMode else { throw APIConfigurationFailure.saving }
                    if !asrKey.isEmpty {
                        try await services.settingsStore.saveSecret(asrKey, for: asr.keyAccount)
                        configuredASRAccounts.insert(asr.keyAccount)
                        partial = true
                    }
                    if !namingKey.isEmpty {
                        try await services.settingsStore.saveSecret(namingKey, for: .namingAPIKey)
                        hasNamingKey = true
                        partial = true
                    }
                    try await services.settingsStore.save(next)
                }
                settings.asr = asr
                settings.naming = naming
                if !asrKey.isEmpty { configuredASRAccounts.insert(asr.keyAccount) }
                if !namingKey.isEmpty { hasNamingKey = true }
                blockedAIConfiguration = false
                writes.settingsFailed = false
                showNotice("API 配置已保存")
                return true
            } catch APIConfigurationFailure.invalidEndpoint {
                showNotice("请填写公开的 WSS 转写地址，地址中不能包含密钥或查询参数")
            } catch APIConfigurationFailure.replacementRequired {
                showNotice("更换服务地址时请重新输入对应的 API 密钥")
            } catch {
                if partial { blockedAIConfiguration = true }
                showNotice(partial ? "已写入部分密钥，配置未完整保存，请重试" : "配置未保存，请检查访问权限后重试")
            }
            return false
        }.value
    }
}
