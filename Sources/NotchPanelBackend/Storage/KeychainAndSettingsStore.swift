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
        values.removeValue(forKey: account.rawValue + ".endpoint")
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
    private var committing = false
    private var inconsistent = false
    private var commitRevision: UInt64 = 0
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
        guard !committing else { throw APIConfigurationFailure.saving }
        let previous = try configurationOnDisk() ?? AppSettings()
        guard Request.naming(settings.naming).matches(previous, probe: true),
              settings.asr.provider == previous.asr.provider, settings.asr.region == previous.asr.region,
              settings.asr.profiles == previous.asr.profiles, settings.asr.profileID == previous.asr.profileID else {
            throw APIConfigurationFailure.replacementRequired
        }
        if previous.naming != settings.naming || previous.asr != settings.asr { commitRevision &+= 1 }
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
        guard !committing else { throw APIConfigurationFailure.saving }
        committing = true
        commitRevision &+= 1
        defer { committing = false }
        do { try await secrets.save(value, for: account) }
        catch { throw StorageError.keychain }
    }

    public func deleteSecret(for account: SecretAccount) async throws {
        guard !committing else { throw APIConfigurationFailure.saving }
        committing = true
        commitRevision &+= 1
        defer { committing = false }
        do { try await secrets.delete(account) }
        catch { throw StorageError.keychain }
    }

    public nonisolated func isLaunchAtLoginEnabled() -> Bool { login.isEnabled }

    public func setLaunchAtLogin(_ enabled: Bool) throws {
        do { try login.setEnabled(enabled) }
        catch { throw StorageError.login }
    }
}

extension KeychainAndSettingsStore: APIConfigurationStore {
    /// 对配置使用版本检查，避免在跨 actor 等待时读取到另一服务的凭据。
    enum Request: Sendable {
        case naming(NamingAPIConfig)
        case asr(ASRConfig)

        var account: SecretAccount {
            switch self {
            case .naming: .namingAPIKey
            case .asr(let config): config.keyAccount
            }
        }

        var destination: String {
            switch self {
            case .naming(let config):
                var url = config.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
                while url.hasSuffix("/") { url.removeLast() }
                return url
            case .asr(let config): return config.destination
            }
        }

        func matches(_ saved: AppSettings, probe: Bool) -> Bool {
            switch self {
            case .naming(let config):
                return probe ? destination == Request.naming(saved.naming).destination : saved.naming == config
            case .asr(let config):
                // 测试未保存的选择时只读该服务的凭据。正式录音必须与已保存选择完全一致。
                return probe ? config.matchesSavedDestination(in: saved.asr) : saved.asr == config
            }
        }
    }

    func credential(for request: Request, probe: Bool) async throws -> String? {
        guard !committing, !inconsistent, !Task.isCancelled else { throw CloudFailure(.disabled) }
        let revision = commitRevision
        guard let saved = try configurationOnDisk(), request.matches(saved, probe: probe) else {
            throw CloudFailure(.auth)
        }
        let value: String?
        if let secure = secrets as? SystemKeychain {
            value = await secure.boundSecret(request)
        } else {
            value = await secrets.read(request.account)
        }
        guard !committing, revision == commitRevision, !Task.isCancelled else {
            throw CloudFailure(.disabled)
        }
        return value
    }

    private func configurationOnDisk() throws -> AppSettings? {
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        return try JSONDecoder().decode(AppSettings.self, from: Data(contentsOf: file))
    }

    public func commitAPISettings(_ next: AppSettings, asrKey: String?, namingKey: String?) async throws {
        guard !committing else { throw APIConfigurationFailure.saving }
        committing = true
        commitRevision &+= 1
        defer { committing = false }
        let old = try configurationOnDisk() ?? AppSettings()
        // 保存豆包配置时不允许顺带更改百炼密钥所绑定的区域。
        if (next.asr.profileID != nil || next.asr.provider == .doubao) && next.asr.region != old.asr.region {
            throw APIConfigurationFailure.replacementRequired
        }
        do { try RealtimeASRWire(config: next.asr).validateProfile() }
        catch { throw APIConfigurationFailure.invalidEndpoint }
        // 同次只允许编辑当前选中的配置。避免另一条已保存地址被悄悄重定向。
        let selected = next.asr.profileID
        guard next.asr.profiles.filter({ $0.id != selected }) == old.asr.profiles.filter({ $0.id != selected }),
              Set(next.asr.profiles.map(\.id)).count == next.asr.profiles.count else {
            throw APIConfigurationFailure.saving
        }
        let updates: [(Request, String?)] = [(.asr(next.asr), asrKey), (.naming(next.naming), namingKey)]
        for (target, replacement) in updates where replacement == nil && !target.matches(old, probe: true) {
            if let secure = secrets as? SystemKeychain {
                // 更换地址时不能把“无法读取”误判为“从未配置”。
                if try await secure.containsSecret(target.account) { throw APIConfigurationFailure.replacementRequired }
            } else if await secrets.has(target.account) { throw APIConfigurationFailure.replacementRequired }
        }
        let changed = updates.compactMap { entry in entry.1.map { (entry.0, $0) } }
        try FileManager.default.createDirectory(at: baseDir, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(next)
        if changed.isEmpty {
            guard !inconsistent else { throw APIConfigurationFailure.saving }
            try data.write(to: file, options: .atomic)
        } else if let secure = secrets as? SystemKeychain {
            // 在同一个钥匙串 actor 上连续提交，密钥仅进入系统钥匙串。
            try await secure.commit(changed, settings: data, to: file)
        } else {
            try await commitInjected(changed, settings: data)
        }
        inconsistent = false
    }

    private func commitInjected(_ changes: [(Request, String)], settings: Data) async throws {
        var previous: [(SecretAccount, String?)] = []
        do {
            for (target, value) in changes {
                let account = target.account
                let old = await secrets.read(account)
                if old == nil, await secrets.has(account) { throw APIConfigurationFailure.saving }
                previous.append((account, old))
                try await secrets.save(value, for: account)
            }
            try settings.write(to: file, options: .atomic)
        } catch {
            for (account, saved) in previous.reversed() {
                do {
                    if let saved { try await secrets.save(saved, for: account) }
                    else { try await secrets.delete(account) }
                } catch { inconsistent = true }
            }
            throw APIConfigurationFailure.saving
        }
    }
}

extension SystemKeychain {
    func containsSecret(_ account: SecretAccount) throws -> Bool {
        if try loadBundle()[account.rawValue]?.isEmpty == false { return true }
        return try io.readData(account.rawValue) != nil
    }

    func boundSecret(_ request: KeychainAndSettingsStore.Request) -> String? {
        let account = request.account.rawValue
        let binding = account + ".endpoint"
        do {
            var values = try loadBundle()
            if let endpoint = values[binding], endpoint != request.destination { return nil }
            if values[binding] != nil, let value = values[account] { return value }
            // 旧凭据首次使用时连同地址一次写入，避免切换数据目录后沿用到另一服务。
            let existing = values[account]
            let legacy = existing == nil ? try io.readData(account) : nil
            guard let value = existing ?? legacy.flatMap({ String(data: $0, encoding: .utf8) }),
                  !value.isEmpty, !Task.isCancelled else { return nil }
            values[account] = value
            values[binding] = request.destination
            try persist(values)
            if legacy != nil { try? io.delete(account) }
            return value
        } catch { return nil }
    }

    func commit(_ changes: [(KeychainAndSettingsStore.Request, String)], settings: Data, to file: URL) throws {
        let previous = try loadBundle()
        var updated = previous
        for (target, value) in changes {
            updated[target.account.rawValue] = value
            updated[target.account.rawValue + ".endpoint"] = target.destination
        }
        try persist(updated)
        do {
            try settings.write(to: file, options: .atomic)
        } catch {
            try persist(previous)
            throw APIConfigurationFailure.saving
        }
        for (target, _) in changes { try? io.delete(target.account.rawValue) }
    }
}
