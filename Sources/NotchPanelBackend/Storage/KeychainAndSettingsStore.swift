import Foundation
import NotchPanelCore
import Security
import ServiceManagement

public protocol SecretBackend: Sendable {
    func has(_ account: SecretAccount) async -> Bool
    func read(_ account: SecretAccount) async -> String?
    func save(_ value: String, for account: SecretAccount) async throws
    func delete(_ account: SecretAccount) async throws
}

public extension SecretBackend {
    func has(_ account: SecretAccount) async -> Bool {
        await read(account)?.isEmpty == false
    }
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

protocol KeychainIO: Sendable {
    // nil 表示未找到，旧条目没有 comment 时返回空字符串。
    func readAttributes(_ name: String) -> String?
    func readData(_ name: String) throws -> Data?
    func write(_ name: String, data: Data, comment: String) throws
    func delete(_ name: String) throws
}

private struct SecurityKeychainIO: KeychainIO {
    private func query(_ name: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.xtbreak.notchpanel",
            kSecAttrAccount as String: name
        ]
    }

    func readAttributes(_ name: String) -> String? {
        var request = query(name)
        request[kSecReturnAttributes as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess,
              let attributes = result as? [String: Any] else { return nil }
        return attributes[kSecAttrComment as String] as? String ?? ""
    }

    func readData(_ name: String) throws -> Data? {
        var request = query(name)
        request[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw StorageError.keychain }
        return data
    }

    func write(_ name: String, data: Data, comment: String) throws {
        var request = query(name)
        let changes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrComment as String: comment,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        var status = SecItemUpdate(request as CFDictionary, changes as CFDictionary)
        if status == errSecItemNotFound {
            request.merge(changes) { _, new in new }
            status = SecItemAdd(request as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw StorageError.keychain }
    }

    func delete(_ name: String) throws {
        let status = SecItemDelete(query(name) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw StorageError.keychain }
    }
}

actor SystemKeychain: SecretBackend {
    static let shared = SystemKeychain(io: SecurityKeychainIO())
    private let bundle = "notchpanel.secrets.bundle"
    private let io: any KeychainIO
    private var cachedBundle: [String: String]?

    init(io: any KeychainIO) { self.io = io }

    func has(_ account: SecretAccount) async -> Bool {
        let name = account.rawValue
        if cachedBundle?[name]?.isEmpty == false { return true }
        if io.readAttributes(bundle)?.split(separator: ",").contains(Substring(name)) == true { return true }
        return io.readAttributes(name) != nil
    }

    private func loadBundle() throws -> [String: String] {
        if let cachedBundle { return cachedBundle }
        // 拒绝访问或解码失败时禁止用空字典覆盖原条目。
        let values = try io.readData(bundle).map {
            try JSONDecoder().decode([String: String].self, from: $0)
        } ?? [:]
        cachedBundle = values
        return values
    }

    private func persist(_ values: [String: String]) throws {
        if values.isEmpty {
            try io.delete(bundle)
        } else {
            let names = values.compactMap { name, value in
                value.isEmpty ? nil : SecretAccount(rawValue: name)?.rawValue
            }
            try io.write(bundle, data: JSONEncoder().encode(values), comment: names.sorted().joined(separator: ","))
        }
        cachedBundle = values
    }

    func read(_ account: SecretAccount) -> String? {
        let name = account.rawValue
        guard var values = try? loadBundle() else { return nil }
        if let value = values[name], !value.isEmpty { return value }
        guard let data = try? io.readData(name),
              let value = String(data: data, encoding: .utf8), !value.isEmpty else { return nil }
        values[name] = value
        cachedBundle = values
        do {
            try persist(values)
            try io.delete(name)
        } catch {
            // 迁移失败时保留旧条目，本次仍可使用已读出的值。
        }
        return value
    }

    func save(_ value: String, for account: SecretAccount) throws {
        if value.isEmpty { return try delete(account) }
        var values = try loadBundle()
        values[account.rawValue] = value
        try persist(values)
        try io.delete(account.rawValue)
    }

    func delete(_ account: SecretAccount) throws {
        var values = try loadBundle()
        if values.removeValue(forKey: account.rawValue) != nil {
            try persist(values)
        }
        try io.delete(account.rawValue)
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
        secrets = secretBackend ?? SystemKeychain.shared
        login = launchAtLoginBackend ?? SystemLogin()
    }

    public func load() -> AppSettings {
        guard let data = try? Data(contentsOf: file),
              var settings = try? JSONDecoder().decode(AppSettings.self, from: data) else {
            return AppSettings(dataDirectoryPath: baseDir.path)
        }
        settings.dataDirectoryPath = baseDir.path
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
        await secrets.has(account)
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
