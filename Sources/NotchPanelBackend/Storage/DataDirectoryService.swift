import Darwin
import Foundation
import NotchPanelCore
import os
import SQLite3

// lstat 同时识别悬空链接，缺失和无访问权限分别处理。
func storageKind(_ url: URL) throws -> FileAttributeType? {
    var info = stat()
    guard lstat(url.path, &info) == 0 else {
        if errno == ENOENT { return nil }
        throw StorageError.unsafePath
    }
    switch info.st_mode & mode_t(S_IFMT) {
    case mode_t(S_IFREG): return .typeRegular
    case mode_t(S_IFDIR): return .typeDirectory
    default: throw StorageError.unsafePath
    }
}

public actor LiveDataDirectoryService: DataDirectoryServiceProtocol {
    private static let systemAliases = ["/var", "/tmp", "/etc"]
    private static let key = "notchpanel.customDataDirectoryPath"
    private static let fallback = URL(fileURLWithPath: AppSettings.defaultDataDirectoryPath, isDirectory: true)
    private let defaults: UserDefaults
    private nonisolated let selected: OSAllocatedUnfairLock<URL>
    private nonisolated let defaultDirectory: URL
    public nonisolated var currentDirectoryURL: URL { selected.withLock { $0 } }
    public nonisolated var isCustomDirectory: Bool {
        currentDirectoryURL.resolvingSymlinksInPath().path != defaultDirectory.resolvingSymlinksInPath().path
    }

    public init(currentDirectoryURL: URL, defaults: UserDefaults = .standard) {
        self.defaults = defaults
        selected = OSAllocatedUnfairLock(initialState: currentDirectoryURL)
        defaultDirectory = Self.fallback
    }

    init(currentDirectoryURL: URL, defaults: UserDefaults, defaultDirectory: URL) {
        self.defaults = defaults
        selected = OSAllocatedUnfairLock(initialState: currentDirectoryURL)
        self.defaultDirectory = defaultDirectory
    }

    public static func resolveActiveDirectory(defaults: UserDefaults = .standard) -> URL {
        guard let path = defaults.string(forKey: key), path.hasPrefix("/"),
              let url = try? checkedDirectory(URL(fileURLWithPath: path, isDirectory: true)),
              FileManager.default.isWritableFile(atPath: url.path) else { return fallback }
        return url
    }

    private static func checkedDirectory(_ url: URL) throws -> URL {
        guard url.isFileURL, !url.path.utf8.contains(0) else { throw StorageError.unsafePath }
        let target = url.standardizedFileURL
        var part = URL(fileURLWithPath: "/", isDirectory: true)
        for component in target.pathComponents.dropFirst() {
            part.appendPathComponent(component, isDirectory: true)
            // macOS 系统临时目录的标准别名。
            if part.path != target.path, systemAliases.contains(part.path) { continue }
            if let kind = try storageKind(part), kind != .typeDirectory { throw StorageError.unsafePath }
        }
        return URL(fileURLWithPath: target.path, isDirectory: true)
    }

    public func switchDirectory(to targetURL: URL, migrateExisting: Bool) async throws -> URL {
        try select(targetURL, migrate: migrateExisting, reset: false)
    }

    public func resetToDefault(migrateExisting: Bool) async throws -> URL {
        try select(defaultDirectory, migrate: migrateExisting, reset: true)
    }

    private func select(_ url: URL, migrate: Bool, reset: Bool) throws -> URL {
        let target = try Self.checkedDirectory(url)
        let source = try Self.checkedDirectory(currentDirectoryURL)
        let manager = FileManager.default
        let root = source.resolvingSymlinksInPath()
        let destination = target.resolvingSymlinksInPath()
        guard !destination.path.hasPrefix(root.path + "/") else { throw StorageError.unsafePath }
        try manager.createDirectory(at: target, withIntermediateDirectories: true)
        guard try storageKind(target) == .typeDirectory, manager.isWritableFile(atPath: target.path) else {
            throw StorageError.unsafePath
        }
        // 同时覆盖大小写不敏感卷和系统路径别名。
        if try storageKind(source) != nil {
            var relationship = FileManager.URLRelationship.other
            try manager.getRelationship(&relationship, ofDirectoryAt: root, toItemAt: target)
            guard relationship != .contains else { throw StorageError.unsafePath }
            if migrate && relationship != .same {
                try migrateFiles(from: source, to: target)
            }
        }
        if reset { defaults.removeObject(forKey: Self.key) }
        else { defaults.set(target.path, forKey: Self.key) }
        selected.withLock { $0 = target }
        return target
    }

    private func migrateFiles(from source: URL, to target: URL) throws {
        let manager = FileManager.default
        let database = ["notchpanel.db", "notchpanel.db-wal", "notchpanel.db-shm"]
        let folders = ["recordings", "clipboard-images", "todo-inbox"]
        var created: [URL] = []
        do {
            for name in database + ["settings.json"] {
                for root in [source, target] {
                    if let kind = try storageKind(root.appendingPathComponent(name)), kind != .typeRegular {
                        throw StorageError.unsafePath
                    }
                }
            }
            for name in folders {
                try merge(source.appendingPathComponent(name), target.appendingPathComponent(name), &created)
            }
            let settings = target.appendingPathComponent("settings.json")
            let original = source.appendingPathComponent("settings.json")
            let existing = try storageKind(settings) != nil
            var updated: Data?
            if try existing || storageKind(original) != nil {
                let data = try Data(contentsOf: existing ? settings : original)
                guard var json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    throw StorageError.invalidData
                }
                json["dataDirectoryPath"] = target.path
                updated = try JSONSerialization.data(withJSONObject: json)
            }

            // 以数据库为整体保留目标已有版本，绝不混用两个库的 WAL。
            if try storageKind(target.appendingPathComponent(database[0])) == nil,
               try storageKind(source.appendingPathComponent(database[0])) != nil {
                try withWriterLock(source.appendingPathComponent(database[0])) {
                    // SHM 是连接共享的 WAL 索引，目标库首次打开时自行重建。
                    guard try storageKind(target.appendingPathComponent("notchpanel.db-shm")) == nil else {
                        throw StorageError.unsafePath
                    }
                    for name in database where name != "notchpanel.db-shm" {
                        let file = source.appendingPathComponent(name)
                        let copy = target.appendingPathComponent(name)
                        guard try storageKind(copy) == nil else { throw StorageError.unsafePath }
                        if try storageKind(file) == .typeRegular {
                            try manager.copyItem(at: file, to: copy)
                            created.append(copy)
                        }
                    }
                }
            }
            try updated?.write(to: settings, options: .atomic)
        } catch {
            for file in created.reversed() {
                // 只回滚本次新增的文件和空目录，保留迁移期间其他进程写入的内容。
                if (try? storageKind(file)) == .typeDirectory {
                    _ = rmdir(file.path)
                } else {
                    _ = unlink(file.path)
                }
            }
            throw error
        }
    }

    private func merge(_ file: URL, _ copy: URL, _ created: inout [URL]) throws {
        let manager = FileManager.default
        let destination = try storageKind(copy)
        guard let kind = try storageKind(file) else { return }
        guard destination == nil || destination == kind else { throw StorageError.unsafePath }
        if kind == .typeDirectory {
            if destination == nil {
                try manager.createDirectory(at: copy, withIntermediateDirectories: false)
                created.append(copy)
            }
            for name in try manager.contentsOfDirectory(atPath: file.path) {
                try merge(file.appendingPathComponent(name), copy.appendingPathComponent(name), &created)
            }
        } else if destination == nil {
            try manager.copyItem(at: file, to: copy)
            created.append(copy)
        }
    }

    private func databaseHeader(_ file: URL) throws -> Data? {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        return try handle.read(upToCount: 16)
    }

    private func withWriterLock(_ file: URL, copy: () throws -> Void) throws {
        let header = try databaseHeader(file)
        guard header == Data("SQLite format 3\0".utf8) else {
            return try copy()
        }
        var db: OpaquePointer?
        // Foundation 可能把 /private/tmp 等真实路径重新简写为系统别名。
        // 仅展开已获准的首段，其他路径分量及库文件仍由 NOFOLLOW 检查。
        let path = file.path
        let physicalPath = Self.systemAliases.contains { path.hasPrefix($0 + "/") } ? "/private" + path : path
        let code = sqlite3_open_v2(physicalPath, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_NOFOLLOW, nil)
        defer { sqlite3_close_v2(db) }
        guard code == SQLITE_OK else { throw StorageError.sqlite(code) }
        sqlite3_busy_timeout(db, 5000)
        let lock = sqlite3_exec(db, "BEGIN IMMEDIATE", nil, nil, nil)
        guard lock == SQLITE_OK else { throw StorageError.sqlite(lock) }
        defer { sqlite3_exec(db, "ROLLBACK", nil, nil, nil) }
        try copy()
    }
}
