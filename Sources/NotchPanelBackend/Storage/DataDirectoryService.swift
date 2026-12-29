import Darwin
import Foundation
import NotchPanelCore
import os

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

// 失败时只回滚本次新建且仍属原文件的项目。目录只在为空时删除。
private struct CreatedEntry {
    let file: URL
    let identity: stat

    init(_ file: URL) throws {
        var info = stat()
        guard lstat(file.path, &info) == 0 else { throw StorageError.unsafePath }
        self.file = file
        identity = info
    }

    func rollback() {
        var current = stat()
        guard lstat(file.path, &current) == 0,
              current.st_dev == identity.st_dev, current.st_ino == identity.st_ino,
              current.st_birthtimespec.tv_sec == identity.st_birthtimespec.tv_sec,
              current.st_birthtimespec.tv_nsec == identity.st_birthtimespec.tv_nsec else { return }
        if current.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR) {
            _ = rmdir(file.path)
        } else {
            _ = unlink(file.path)
        }
    }
}

public actor LiveDataDirectoryService: DataDirectoryServiceProtocol {
    private static let systemAliases = ["/var", "/tmp", "/etc"]
    private static let key = "notchpanel.customDataDirectoryPath"
    private static let fallback = URL(fileURLWithPath: AppSettings.defaultDataDirectoryPath, isDirectory: true)
    private let defaults: UserDefaults
    // 切换只更新重启后的选择。本进程仍在向实际打开的库写入。
    private let initialDirectoryURL: URL
    private nonisolated let selected: OSAllocatedUnfairLock<URL>
    private nonisolated let defaultDirectory: URL
    public nonisolated var currentDirectoryURL: URL { selected.withLock { $0 } }
    public nonisolated var isCustomDirectory: Bool {
        currentDirectoryURL.resolvingSymlinksInPath().path != defaultDirectory.resolvingSymlinksInPath().path
    }

    public init(currentDirectoryURL: URL, defaults: UserDefaults = .standard) {
        self.defaults = defaults
        initialDirectoryURL = currentDirectoryURL
        selected = OSAllocatedUnfairLock(initialState: currentDirectoryURL)
        defaultDirectory = Self.fallback
    }

    init(currentDirectoryURL: URL, defaults: UserDefaults, defaultDirectory: URL) {
        self.defaults = defaults
        initialDirectoryURL = currentDirectoryURL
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
        let source = try Self.checkedDirectory(initialDirectoryURL)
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
            try prepare(target: target, source: migrate && relationship != .same ? source : nil)
        } else {
            try prepare(target: target, source: nil)
        }
        if reset { defaults.removeObject(forKey: Self.key) }
        else { defaults.set(target.path, forKey: Self.key) }
        selected.withLock { $0 = target }
        return target
    }

    private func database(in root: URL) throws -> URL? {
        let main = root.appendingPathComponent("notchpanel.db")
        let exists = try storageKind(main) != nil
        for suffix in ["", "-wal", "-shm", "-journal"] {
            let url = root.appendingPathComponent("notchpanel.db" + suffix)
            if let kind = try storageKind(url), kind != .typeRegular || !exists {
                throw StorageError.invalidLibrary
            }
        }
        return exists ? main : nil
    }

    private func settings(in root: URL) throws -> [String: Any]? {
        let url = root.appendingPathComponent("settings.json")
        guard let kind = try storageKind(url) else { return nil }
        guard kind == .typeRegular else { throw StorageError.unsafePath }
        let data = try Data(contentsOf: url)
        guard (try? JSONDecoder().decode(AppSettings.self, from: data)) != nil,
              var object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw StorageError.invalidLibrary
        }
        object.removeValue(forKey: "dataDirectoryPath")
        return object
    }

    private func prepare(target: URL, source: URL?) throws {
        let incoming = try source.flatMap { try database(in: $0) }
        let existing = try database(in: target)
        let previous = try settings(in: target)
        let original = try source.flatMap { try settings(in: $0) }
        if source != nil, let previous, original == nil || !(previous as NSDictionary).isEqual(to: original ?? [:]) {
            throw StorageError.directoryConflict
        }

        var created: [CreatedEntry] = []
        do {
            func prepareFiles(_ media: Set<String>) throws {
                if let source {
                    for name in ["recordings", "clipboard-images", "todo-inbox", "NoteFiles"] {
                        try merge(source.appendingPathComponent(name), target.appendingPathComponent(name), &created)
                    }
                }
                for path in media {
                    try verifyMedia(path, source: source, target: target, created: &created)
                }
                if var original, previous == nil {
                    original["dataDirectoryPath"] = target.path
                    let file = target.appendingPathComponent("settings.json")
                    try JSONSerialization.data(withJSONObject: original).write(to: file, options: .withoutOverwriting)
                    created.append(try CreatedEntry(file))
                }
            }
            if incoming != nil || existing != nil {
                let file = target.appendingPathComponent("notchpanel.db")
                if existing == nil {
                    let fd = open(file.path, O_RDWR | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
                    guard fd >= 0 else { throw StorageError.unsafePath }
                    close(fd)
                    created.append(try CreatedEntry(file))
                }
                let connection = try SQLiteConnection(url: file, existingOnly: true)
                try connection.transfer(from: incoming, initializing: existing == nil,
                                        migrateExisting: source != nil, prepareFiles: prepareFiles)
            } else {
                try prepareFiles([])
            }
        } catch {
            for entry in created.reversed() { entry.rollback() }
            throw error
        }
    }

    private func verifyMedia(_ path: String, source: URL?, target: URL, created: inout [CreatedEntry]) throws {
        guard let destination = SQLiteDatabase.mediaURL(path, in: target) else { throw StorageError.unsafePath }
        if let source {
            guard let file = SQLiteDatabase.mediaURL(path, in: source), try storageKind(file) == .typeRegular else {
                throw StorageError.invalidLibrary
            }
            // 常规媒体目录已整目录迁移。旧记录允许在资料库其他相对路径存放文件。
            if !path.hasPrefix("recordings/") && !path.hasPrefix("clipboard-images/") {
                var parent = target
                for part in path.components(separatedBy: "/").dropLast() {
                    parent.appendPathComponent(part, isDirectory: true)
                    if try storageKind(parent) == nil {
                        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: false)
                        created.append(try CreatedEntry(parent))
                    }
                }
                try merge(file, destination, &created)
            }
        }
        guard try storageKind(destination) == .typeRegular else { throw StorageError.invalidLibrary }
    }

    private func merge(_ file: URL, _ copy: URL, _ created: inout [CreatedEntry]) throws {
        let manager = FileManager.default
        let destination = try storageKind(copy)
        guard let kind = try storageKind(file) else { return }
        guard destination == nil || destination == kind else { throw StorageError.unsafePath }
        if kind == .typeDirectory {
            if destination == nil {
                try manager.createDirectory(at: copy, withIntermediateDirectories: false)
                created.append(try CreatedEntry(copy))
            }
            for name in try manager.contentsOfDirectory(atPath: file.path) {
                try merge(file.appendingPathComponent(name), copy.appendingPathComponent(name), &created)
            }
        } else if destination == nil {
            try manager.copyItem(at: file, to: copy)
            created.append(try CreatedEntry(copy))
        } else if !manager.contentsEqual(atPath: file.path, andPath: copy.path) {
            throw StorageError.directoryConflict
        }
    }
}
