import Foundation
import NotchPanelCore

extension AppStore {
    @discardableResult
    public func saveAPIConfiguration(
        asr: ASRConfig,
        asrKeyInput: String,
        naming: NamingAPIConfig,
        namingKeyInput: String
    ) async -> Bool {
        guard !isSavingAPIConfiguration else { return false }
        isSavingAPIConfiguration = true
        defer { isSavingAPIConfiguration = false }
        let asrKey = asrKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
        let namingKey = namingKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
        var wroteSecret = false
        do {
            if !asrKey.isEmpty {
                try await services.settingsStore.saveSecret(asrKey, for: .asrAPIKey)
                hasASRKey = true
                wroteSecret = true
            }
            if !namingKey.isEmpty {
                try await services.settingsStore.saveSecret(namingKey, for: .namingAPIKey)
                hasNamingKey = true
                wroteSecret = true
            }
            var next = settings
            next.asr = asr
            next.naming = naming
            try await services.settingsStore.save(next)
            settings.asr = asr
            settings.naming = naming
            showNotice("API 配置已保存")
            return true
        } catch {
            showNotice(wroteSecret ? "已写入部分密钥，配置未完整保存，请重试" : "配置未保存，请检查访问权限后重试")
            return false
        }
    }
}
