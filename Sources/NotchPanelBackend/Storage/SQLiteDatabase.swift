import Foundation
import NotchPanelCore
import SQLite3

enum StorageError: LocalizedError {
    case sqlite(Int32), invalidData, unsupportedVersion, unsafePath, keychain, login
    case directoryConflict, invalidLibrary, missingClipboardItem

    var errorDescription: String? {
        switch self {
        case .sqlite(let code): "本地数据库操作失败（\(code)）"
        case .invalidData: "本地数据格式异常"
        case .unsupportedVersion: "数据库版本过高，请升级应用"
        case .unsafePath: "文件路径无效"
        case .keychain: "钥匙串操作失败"
        case .login: "无法更改登录时启动设置"
        case .missingClipboardItem: "这条剪贴板记录或对应图片已不存在"
        case .directoryConflict: "目标已有其他数据或配置，请选择空目录。原目录未变更"
        case .invalidLibrary: "数据库损坏或目录内容不完整，已保留原目录"
        }
    }
}

public actor SQLiteDatabase {
    private let connection: SQLiteConnection
    public nonisolated let baseDir: URL

    public init(baseDir: URL) throws {
        guard baseDir.isFileURL else { throw StorageError.unsafePath }
        try FileManager.default.createDirectory(at: baseDir, withIntermediateDirectories: true)
        self.baseDir = baseDir.standardizedFileURL.resolvingSymlinksInPath()
        let db = try SQLiteConnection(url: self.baseDir.appendingPathComponent("notchpanel.db"))
        try db.execute("PRAGMA busy_timeout=5000")
        guard try db.strings("PRAGMA journal_mode=WAL") == ["wal"] else {
            throw StorageError.sqlite(SQLITE_ERROR)
        }
        try db.execute("PRAGMA foreign_keys=ON")
        try db.transaction { try db.migrate() }
        connection = db
    }

    // 同步闭包不允许在事务中挂起，连接只由当前 actor 持有。
    func access<T: Sendable>(_ body: @Sendable (SQLiteConnection) throws -> T) rethrows -> T {
        try body(connection)
    }
}

enum SQLValue {
    case text(String), integer(Int), real(Double), null

    static func json(_ value: some Encodable) throws -> Self {
        .text(String(decoding: try JSONEncoder().encode(value), as: UTF8.self))
    }
}

final class SQLiteConnection {
    private let handle: OpaquePointer

    init(url: URL, existingOnly: Bool = false) throws {
        if (try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)) != nil {
            throw StorageError.unsafePath
        }
        var pointer: OpaquePointer?
        let path = existingOnly ? Self.physicalPath(url) : url.path
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX
            | (existingOnly ? SQLITE_OPEN_NOFOLLOW : SQLITE_OPEN_CREATE)
        let code = sqlite3_open_v2(path, &pointer, flags, nil)
        guard code == SQLITE_OK, let pointer else {
            sqlite3_close_v2(pointer)
            throw StorageError.sqlite(code)
        }
        handle = pointer
    }

    deinit { sqlite3_close_v2(handle) }

    // 仅用于已经逐级核对的迁移路径。展开 macOS 系统别名，以兼容 SQLite 的 NOFOLLOW。
    static func physicalPath(_ url: URL) -> String {
        let path = url.path
        return ["/tmp/", "/var/", "/etc/"].contains(where: path.hasPrefix) ? "/private" + path : path
    }

    func migrate() throws {
        try execute("CREATE TABLE IF NOT EXISTS schema_migrations(version INTEGER PRIMARY KEY)")
        let version = try strings("SELECT COALESCE(MAX(version),0) FROM schema_migrations").first
        if version == "1" { return }
        guard version == "0" else { throw StorageError.unsupportedVersion }

        // 每条记录独立编码，排序、裁剪、文件引用等查询字段另建列。
        try execute("CREATE TABLE todo_categories(priority TEXT PRIMARY KEY, name TEXT NOT NULL)")
        for priority in TodoPriority.allCases {
            try execute("INSERT INTO todo_categories VALUES(?,?)",
                        [.text(priority.rawValue), .text(priority.defaultCategoryName)])
        }
        try execute("CREATE TABLE todo_items(id TEXT PRIMARY KEY, position INTEGER NOT NULL, payload TEXT NOT NULL)")
        try execute("CREATE TABLE notes(id TEXT PRIMARY KEY, updatedAt REAL NOT NULL, payload TEXT NOT NULL)")
        try execute("CREATE INDEX notes_order ON notes(updatedAt)")
        try execute("""
            CREATE TABLE recordings(id TEXT PRIMARY KEY, createdAt REAL NOT NULL,
                path TEXT NOT NULL, payload TEXT NOT NULL)
            """)
        try execute("CREATE INDEX recordings_order ON recordings(createdAt)")
        try execute("CREATE INDEX recordings_path ON recordings(path COLLATE NOCASE)")
        try execute("""
            CREATE TABLE clipboard_items(id TEXT PRIMARY KEY, createdAt REAL NOT NULL,
                pinned INTEGER NOT NULL, path TEXT, payload TEXT NOT NULL)
            """)
        try execute("CREATE INDEX clipboard_order ON clipboard_items(pinned,createdAt)")
        try execute("CREATE INDEX clipboard_path ON clipboard_items(path COLLATE NOCASE)")
        try execute("INSERT INTO schema_migrations VALUES(1)")
    }

    func transaction<T>(write: Bool = true, _ body: () throws -> T) throws -> T {
        try execute(write ? "BEGIN IMMEDIATE" : "BEGIN")
        do {
            let result = try body()
            try execute("COMMIT")
            return result
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    func execute(_ sql: String, _ values: [SQLValue] = []) throws {
        try run(sql, values) { _ in }
    }

    func strings(_ sql: String, _ values: [SQLValue] = []) throws -> [String] {
        var rows: [String] = []
        try run(sql, values) { statement in
            guard let bytes = sqlite3_column_text(statement, 0) else { throw StorageError.invalidData }
            let size = Int(sqlite3_column_bytes(statement, 0))
            rows.append(String(decoding: UnsafeBufferPointer(start: bytes, count: size), as: UTF8.self))
        }
        return rows
    }

    func models<T: Decodable>(_ type: T.Type, _ sql: String, _ values: [SQLValue] = []) throws -> [T] {
        let decoder = JSONDecoder()
        var result: [T] = []
        try run(sql, values) { statement in
            guard let bytes = sqlite3_column_text(statement, 0) else { throw StorageError.invalidData }
            let data = Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, 0)))
            result.append(try decoder.decode(type, from: data))
        }
        return result
    }

    // 在同一个事务内校验索引与内容，避免编辑或删除时以错误的主键覆盖记录。
    func keyedModels<T: Identifiable & Decodable>(_ type: T.Type, from table: String,
                                                  order: String = "rowid") throws -> [T] where T.ID == UUID {
        let rows = try models(type, "SELECT payload FROM \(table) ORDER BY \(order)")
        let keys = try strings("SELECT id FROM \(table) ORDER BY \(order)")
        guard keys.elementsEqual(rows.lazy.map(\.id.uuidString)) else { throw StorageError.invalidData }
        return rows
    }

    private func run(_ sql: String, _ values: [SQLValue], row: (OpaquePointer) throws -> Void) throws {
        var statement: OpaquePointer?
        let code = sqlite3_prepare_v2(handle, sql, -1, &statement, nil)
        guard code == SQLITE_OK, let statement else { throw StorageError.sqlite(code) }
        defer { sqlite3_finalize(statement) }
        guard sqlite3_bind_parameter_count(statement) == values.count else {
            throw StorageError.sqlite(SQLITE_RANGE)
        }
        for (offset, value) in values.enumerated() {
            let index = Int32(offset + 1)
            let status: Int32
            switch value {
            case .text(let text):
                guard let length = Int32(exactly: text.utf8.count) else { throw StorageError.sqlite(SQLITE_TOOBIG) }
                status = sqlite3_bind_text(statement, index, text, length, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            case .integer(let number): status = sqlite3_bind_int64(statement, index, Int64(number))
            case .real(let number): status = sqlite3_bind_double(statement, index, number)
            case .null: status = sqlite3_bind_null(statement, index)
            }
            guard status == SQLITE_OK else { throw StorageError.sqlite(status) }
        }
        while true {
            let status = sqlite3_step(statement)
            switch status {
            case SQLITE_ROW: try row(statement)
            case SQLITE_DONE: return
            default: throw StorageError.sqlite(status)
            }
        }
    }
}
