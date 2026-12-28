import Foundation

/// 持久化配置和凭据时以一次提交为单位，调用方无法读取已保存的密钥。
public protocol APIConfigurationStore: SettingsStoreProtocol {
    func commitAPISettings(_ next: AppSettings, asrKey: String?, namingKey: String?) async throws
}

public enum APIConfigurationFailure: Error {
    case invalidEndpoint
    case replacementRequired
    case saving
}

public extension HotkeyBinding {
    static let modifierMask: UInt64 = 0x1e0000

    func conflicts(with other: Self?) -> Bool {
        guard let other else { return false }
        if case .combo(let code, let flags, _) = self, case .combo(let next, let modifiers, _) = other {
            return code == next && (flags ^ modifiers) & Self.modifierMask == 0
        }
        return self == other
    }
}
