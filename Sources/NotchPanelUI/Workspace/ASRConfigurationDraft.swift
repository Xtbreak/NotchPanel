import Foundation
import NotchPanelCore

enum ASRServiceChoice: Hashable {
    case builtin(ASRProvider)
    case custom(UUID)
    case add
}

/// 输入仅存在于当前选项的编辑周期，切换选项、区域或目标后绝不复用密钥。
struct ASRConfigurationDraft: Equatable {
    private let saved: ASRConfig
    var config: ASRConfig
    var keyInput = ""

    init(_ saved: ASRConfig) {
        self.saved = saved
        self.config = saved
    }

    var options: [NotchDropdownOption<ASRServiceChoice>] {
        var result = ASRProvider.allCases.map {
            NotchDropdownOption<ASRServiceChoice>(value: .builtin($0), title: $0.displayName,
                subtitle: $0 == .doubao ? "火山引擎 · Seed-ASR 2.0" : "通义百炼 · \(config.model)")
        }
        result += config.profiles.map {
            .init(value: .custom($0.id), title: $0.name.isEmpty ? "新转写 API" : $0.name,
                  subtitle: $0.socketURL?.host())
        }
        result.append(.init(value: .add, title: "＋ 新增转写 API"))
        return result
    }

    var choice: ASRServiceChoice {
        get { config.profileID.map(ASRServiceChoice.custom) ?? .builtin(config.provider) }
        set {
            guard choice != newValue else { return }
            let enabled = config.enabled
            config = saved
            config.enabled = enabled
            keyInput = ""
            switch newValue {
            case .builtin(let provider):
                config.profileID = nil
                config.provider = provider
            case .custom(let id):
                guard saved.profiles.contains(where: { $0.id == id }) else { return }
                config.profileID = id
            case .add:
                let profile = ASRProfile()
                config.profiles.append(profile)
                config.profileID = profile.id
            }
        }
    }

    var region: ASRRegion {
        get { config.region }
        set {
            guard newValue != config.region else { return }
            keyInput = ""
            config.region = newValue
            config.workspaceID = newValue == saved.region ? saved.workspaceID : ""
        }
    }

    var profile: ASRProfile {
        get { config.profile ?? ASRProfile() }
        set {
            guard let index = config.profiles.firstIndex(where: { $0.id == newValue.id }) else { return }
            let old = config.profiles[index]
            if newValue.endpoint != old.endpoint || newValue.dialect != old.dialect { keyInput = "" }
            config.profiles[index] = newValue
        }
    }

    var smoothing: Bool {
        get { config.profile?.smoothing ?? config.doubaoSmoothing }
        set {
            if config.profileID == nil { config.doubaoSmoothing = newValue }
            else { profile.smoothing = newValue }
        }
    }

    var hasChanges: Bool { config != saved || !keyInput.isEmpty }

    func hasSavedKey(_ accounts: Set<SecretAccount>) -> Bool {
        accounts.contains(config.keyAccount) && config.matchesSavedDestination(in: saved)
    }

    var normalized: ASRConfig {
        var copy = self
        if config.profileID != nil {
            copy.profile.name = profile.name.trimmingCharacters(in: .whitespacesAndNewlines)
            copy.profile.endpoint = profile.endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
            copy.profile.model = profile.model.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return copy.config
    }

    func validationError(accounts: Set<SecretAccount>) -> String? {
        let candidate = normalized
        if candidate.profileID != nil {
            guard let profile = candidate.profile, !profile.name.isEmpty else { return "请填写转写服务名称" }
            let otherNames = saved.profiles.filter { $0.id != profile.id }.map(\.name) + ASRProvider.allCases.map(\.displayName)
            if otherNames.contains(where: { $0.localizedCaseInsensitiveCompare(profile.name) == .orderedSame }) {
                return "名称已使用，请换一个名称"
            }
            guard profile.socketURL != nil else { return "请填写完整的 WSS 地址，地址中不要包含密钥或查询参数" }
            if !profile.isValid { return "请填写有效的模型名称" }
        }
        if candidate.enabled, keyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           !(accounts.contains(candidate.keyAccount) && candidate.matchesSavedDestination(in: saved)) {
            return "请先输入\(candidate.displayName)的 API 密钥"
        }
        return nil
    }
}
