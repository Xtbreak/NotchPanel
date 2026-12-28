import Foundation

public enum SecretAccount: Hashable, RawRepresentable, Codable, Sendable {
    case asrAPIKey
    case doubaoASRAPIKey
    case namingAPIKey
    case customASR(UUID)

    private static let customPrefix = "notchpanel.asr.custom."

    public var rawValue: String {
        switch self {
        case .asrAPIKey: "notchpanel.asr.apiKey"
        case .doubaoASRAPIKey: "notchpanel.doubao.asr.apiKey"
        case .namingAPIKey: "notchpanel.naming.apiKey"
        case .customASR(let id): Self.customPrefix + id.uuidString
        }
    }

    public init?(rawValue: String) {
        switch rawValue {
        case Self.asrAPIKey.rawValue: self = .asrAPIKey
        case Self.doubaoASRAPIKey.rawValue: self = .doubaoASRAPIKey
        case Self.namingAPIKey.rawValue: self = .namingAPIKey
        default:
            guard rawValue.hasPrefix(Self.customPrefix),
                  let id = UUID(uuidString: String(rawValue.dropFirst(Self.customPrefix.count))) else { return nil }
            self = .customASR(id)
        }
    }
}
