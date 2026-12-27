import Foundation
import NotchPanelCore

extension AppStore {
    var canUseNaming: Bool {
        settings.naming.enabled && hasNamingKey && !isSavingAPIConfiguration &&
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
        isSavingAPIConfiguration = true
        defer { isSavingAPIConfiguration = false }
        let asrKey = asrKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
        let namingKey = namingKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
        let updateASR = !asrKey.isEmpty || asr != settings.asr
        if updateASR || !namingKey.isEmpty || naming != settings.naming {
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
                        try await services.settingsStore.saveSecret(asrKey, for: .asrAPIKey)
                        hasASRKey = true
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
                if !asrKey.isEmpty { hasASRKey = true }
                if !namingKey.isEmpty { hasNamingKey = true }
                blockedAIConfiguration = false
                writes.settingsFailed = false
                showNotice("API 配置已保存")
                return true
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
