import Foundation
import NotchPanelCore
import Security
import ServiceManagement

public protocol SecretBackend: Sendable {
    func read(_ account: SecretAccount) async -> String?
    func save(_ value: String, for account: SecretAccount) async throws
    func delete(_ account: SecretAccount) async throws
}

public protocol LaunchAtLoginBackend: Sendable {
    var isEnabled: Bool { get }
    func setEnabled(_ enabled: Bool) throws
}

private struct SystemLogin: LaunchAtLoginBackend {
    var isEnabled: Bool { SMAppService.mainApp.status == .enabled }

    func setEnabled(_ enabled: Bool) throws {
        let service = SMAppService.mainApp
        if enabled {
            if service.status != .enabled { try service.register() }
        } else if service.status != .notRegistered {
            try service.unregister()
        }
    }
}

private actor SystemKeychain: SecretBackend {
    private func query(_ account: SecretAccount) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.xtbreak.notchpanel",
            kSecAttrAccount as String: account.rawValue
        ]
    }

    func read(_ account: SecretAccount) -> String? {
        var request = query(account)
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    func save(_ value: String, for account: SecretAccount) throws {
        var request = query(account)
        let data = Data(value.utf8)
        let changes = [kSecValueData as String: data]
        var status = SecItemUpdate(request as CFDictionary, changes as CFDictionary)
        if status == errSecItemNotFound {
            request[kSecValueData as String] = data
            request[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            status = SecItemAdd(request as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw StorageError.keychain }
    }

    func delete(_ account: SecretAccount) throws {
        let status = SecItemDelete(query(account) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw StorageError.keychain }
    }
}

public actor KeychainAndSettingsStore: SettingsStoreProtocol {
    private let baseDir: URL
    private let secrets: any SecretBackend
    private let login: any LaunchAtLoginBackend
    private var file: URL { baseDir.appendingPathComponent("settings.json") }

    public init(baseDir: URL, secretBackend: (any SecretBackend)? = nil,
                launchAtLoginBackend: (any LaunchAtLoginBackend)? = nil) {
        self.baseDir = baseDir
        secrets = secretBackend ?? SystemKeychain()
        login = launchAtLoginBackend ?? SystemLogin()
    }

    public func load() -> AppSettings {
        guard let data = try? Data(contentsOf: file),
              let settings = try? JSONDecoder().decode(AppSettings.self, from: data) else {
            return AppSettings(dataDirectoryPath: baseDir.path)
        }
        return settings
    }

    public func save(_ settings: AppSettings) throws {
        try FileManager.default.createDirectory(at: baseDir, withIntermediateDirectories: true)
        try JSONEncoder().encode(settings).write(to: file, options: .atomic)
    }

    func readSecret(for account: SecretAccount) async -> String? {
        await secrets.read(account)
    }

    public func hasSecret(for account: SecretAccount) async -> Bool {
        await readSecret(for: account)?.isEmpty == false
    }

    public func saveSecret(_ value: String, for account: SecretAccount) async throws {
        do { try await secrets.save(value, for: account) }
        catch { throw StorageError.keychain }
    }

    public func deleteSecret(for account: SecretAccount) async throws {
        do { try await secrets.delete(account) }
        catch { throw StorageError.keychain }
    }

    public nonisolated func isLaunchAtLoginEnabled() -> Bool { login.isEnabled }

    public func setLaunchAtLogin(_ enabled: Bool) throws {
        do { try login.setEnabled(enabled) }
        catch { throw StorageError.login }
    }
}
