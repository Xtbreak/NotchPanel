import Foundation

public enum ASRProvider: String, CaseIterable, Codable, Sendable, Hashable {
    case qwen
    case doubao

    public var displayName: String {
        switch self {
        case .qwen: "千问"
        case .doubao: "豆包"
        }
    }

    public var keyAccount: SecretAccount {
        switch self {
        case .qwen: .asrAPIKey
        case .doubao: .doubaoASRAPIKey
        }
    }
}

public struct ASRConfig: Codable, Sendable, Equatable {
    public var enabled: Bool
    public var provider: ASRProvider
    // 保持原有百炼字段及其含义。切换服务时保留区域、工作空间和自选模型。
    public var region: ASRRegion
    public var workspaceID: String
    public var model: String
    public var doubaoSmoothing: Bool
    public var doubaoSpeakerDiarization: Bool

    public var profiles: [ASRProfile] = []
    public var profileID: UUID?

    public var profile: ASRProfile? {
        guard let profileID else { return nil }
        return profiles.first { $0.id == profileID }
    }

    public var dialect: ASRProvider { profile?.dialect ?? provider }
    public var keyAccount: SecretAccount { profileID.map(SecretAccount.customASR) ?? provider.keyAccount }
    public var activeModel: String { profile?.model ?? (provider == .doubao ? "seed-asr-realtime-2.0" : model) }
    public var displayName: String { profile?.name ?? provider.displayName }
    public var host: String { provider == .doubao ? "openspeech.bytedance.com" : region.host }
    public var destination: String { profile?.binding ?? host }

    public func matchesSavedDestination(in saved: Self) -> Bool {
        if let profileID {
            guard let profile, let previous = saved.profiles.first(where: { $0.id == profileID }) else { return false }
            return profile.binding == previous.binding
        }
        return provider == .doubao || region == saved.region
    }

    public init(
        enabled: Bool = true,
        provider: ASRProvider = .qwen,
        region: ASRRegion = .chinaMainland,
        workspaceID: String = "",
        model: String = "qwen3-asr-flash-realtime",
        doubaoSmoothing: Bool = true,
        doubaoSpeakerDiarization: Bool = false
    ) {
        self.enabled = enabled
        self.provider = provider
        self.region = region
        self.workspaceID = workspaceID
        self.model = model
        self.doubaoSmoothing = doubaoSmoothing
        self.doubaoSpeakerDiarization = doubaoSpeakerDiarization
    }

    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        self.init()
        profiles = try fields.decodeIfPresent([ASRProfile].self, forKey: .profiles) ?? []
        profileID = try fields.decodeIfPresent(UUID.self, forKey: .profileID)
        enabled = try fields.decodeIfPresent(Bool.self, forKey: .enabled) ?? enabled
        provider = try fields.decodeIfPresent(ASRProvider.self, forKey: .provider) ?? provider
        region = try fields.decodeIfPresent(ASRRegion.self, forKey: .region) ?? region
        workspaceID = try fields.decodeIfPresent(String.self, forKey: .workspaceID) ?? workspaceID
        model = try fields.decodeIfPresent(String.self, forKey: .model) ?? model
        doubaoSmoothing = try fields.decodeIfPresent(Bool.self, forKey: .doubaoSmoothing) ?? doubaoSmoothing
        doubaoSpeakerDiarization = try fields.decodeIfPresent(Bool.self, forKey: .doubaoSpeakerDiarization) ?? doubaoSpeakerDiarization
    }
}

/// 自定义服务复用已支持的实时协议，每个 ID 独立绑定凭据。此模型不包含密钥。
public struct ASRProfile: Identifiable, Codable, Sendable, Equatable {
    public let id: UUID
    public var name: String
    public var endpoint: String
    public var model: String
    public var dialect: ASRProvider
    public var smoothing: Bool

    public init(id: UUID = UUID(), name: String = "", endpoint: String = "",
                model: String = "", dialect: ASRProvider = .qwen, smoothing: Bool = true) {
        self.id = id
        self.name = name
        self.endpoint = endpoint
        self.model = model
        self.dialect = dialect
        self.smoothing = smoothing
    }

    public var socketURL: URL? {
        guard var parts = URLComponents(string: endpoint, encodingInvalidCharacters: false),
              ["wss", "https"].contains(parts.scheme?.lowercased() ?? ""),
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              let host = parts.host, !host.isEmpty, (1...65535).contains(parts.port ?? 443)
        else { return nil }
        parts.scheme = "wss"
        return parts.url
    }

    public var binding: String { dialect.rawValue + "|" + (socketURL?.absoluteString ?? "") }

    public var isValid: Bool {
        !name.isEmpty && !model.isEmpty && socketURL != nil &&
            model.rangeOfCharacter(from: .whitespacesAndNewlines) == nil &&
            model.rangeOfCharacter(from: .controlCharacters) == nil
    }
}
