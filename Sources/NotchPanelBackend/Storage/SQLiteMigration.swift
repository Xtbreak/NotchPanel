import Foundation
import NotchPanelCore

/// 只接受本应用可打开的库。复制表内容而非拼接多个连接正在使用的 WAL/SHM。
extension SQLiteConnection {
    private static let tables = [
        ("todo_categories", ["priority TEXT PRIMARY KEY", "name TEXT NOT NULL"]),
        ("todo_items", ["id TEXT PRIMARY KEY", "position INTEGER NOT NULL", "payload TEXT NOT NULL"]),
        ("notes", ["id TEXT PRIMARY KEY", "updatedAt REAL NOT NULL", "payload TEXT NOT NULL"]),
        ("recordings", ["id TEXT PRIMARY KEY", "createdAt REAL NOT NULL", "path TEXT NOT NULL", "payload TEXT NOT NULL"]),
        ("clipboard_items", ["id TEXT PRIMARY KEY", "createdAt REAL NOT NULL", "pinned INTEGER NOT NULL",
                             "path TEXT", "payload TEXT NOT NULL"])
    ]

    func transfer(from source: URL?, initializing: Bool, migrateExisting: Bool,
                  prepareFiles: (Set<String>) throws -> Void) throws {
        try execute("PRAGMA busy_timeout=5000")
        try execute("PRAGMA trusted_schema=OFF")
        if let source {
            try execute("ATTACH DATABASE ? AS incoming", [.text(Self.physicalPath(source))])
        }
        try transaction {
            if initializing { try migrate() }
            var files = try verifyLibrary(schema: "main")
            if source != nil {
                files = try verifyLibrary(schema: "incoming")
                if try isEmptyLibrary() {
                    try execute("DELETE FROM main.todo_categories")
                    for (table, _) in Self.tables {
                        try execute("INSERT INTO main.\(table) SELECT * FROM incoming.\(table) ORDER BY rowid")
                    }
                }
                // 任一方向多一行或有同 ID 不同内容，都不擅自合并、切库。
                for (table, _) in Self.tables {
                    let first = "SELECT * FROM main.\(table)"
                    let second = "SELECT * FROM incoming.\(table)"
                    for sql in ["\(first) EXCEPT \(second)", "\(second) EXCEPT \(first)"] {
                        guard try strings("SELECT 1 FROM (\(sql)) LIMIT 1").isEmpty else {
                            throw StorageError.directoryConflict
                        }
                    }
                }
            } else if migrateExisting, try !isEmptyLibrary() {
                throw StorageError.directoryConflict
            }
            try prepareFiles(files)
        }
    }

    private func isEmptyLibrary() throws -> Bool {
        for (table, _) in Self.tables.dropFirst() {
            if try !strings("SELECT 1 FROM main.\(table) LIMIT 1").isEmpty { return false }
        }
        // 空待办板也可能有用户自定义的分类名。
        let names = try strings("SELECT name FROM main.todo_categories ORDER BY priority")
        return names.isEmpty || names == TodoPriority.allCases.map(\.defaultCategoryName)
    }

    private func verifyLibrary(schema: String) throws -> Set<String> {
        guard try strings("PRAGMA \(schema).integrity_check") == ["ok"],
              try strings("SELECT MAX(version) FROM \(schema).schema_migrations") == ["1"],
              try strings("SELECT name FROM \(schema).sqlite_master WHERE type IN ('trigger','view')").isEmpty else {
            throw StorageError.invalidLibrary
        }
        // 仅有同名列并不能保证 ON CONFLICT(id) 等写入可用。
        for (table, columns) in Self.tables + [("schema_migrations", ["version INTEGER PRIMARY KEY"])] {
            let args: [SQLValue] = [.text(table), .text(schema)]
            let actual = try strings("""
                SELECT name || ' ' || UPPER(type)
                    || CASE WHEN pk=1 THEN ' PRIMARY KEY' WHEN pk>1 THEN ' COMPOSITE' ELSE '' END
                    || CASE WHEN "notnull"=1 THEN ' NOT NULL' ELSE '' END
                    || CASE WHEN hidden<>0 THEN ' HIDDEN' ELSE '' END
                FROM pragma_table_xinfo(?,?) ORDER BY cid
                """, args)
            guard actual == columns,
                  try strings("SELECT 1 FROM pragma_index_list(?,?) WHERE origin<>'pk' AND [unique]=1", args).isEmpty,
                  try strings("SELECT 1 FROM pragma_foreign_key_list(?,?)", args).isEmpty else {
                throw StorageError.invalidLibrary
            }
        }
        // SQLite 自身的完整性检查无法识别错误的模型编码、文件引用及索引。
        let keys = try strings("SELECT priority FROM \(schema).todo_categories")
        guard keys.allSatisfy({ TodoPriority(rawValue: $0) != nil }) else { throw StorageError.invalidLibrary }
        _ = try keyedModels(TodoItem.self, from: "\(schema).todo_items")
        _ = try keyedModels(NoteItem.self, from: "\(schema).notes")
        let audio = try keyedModels(RecordingItem.self, from: "\(schema).recordings").map(\.relativeAudioPath)
        let images = try keyedModels(ClipboardItem.self, from: "\(schema).clipboard_items")
        let paths = images.map { $0.imageRelativePath ?? "" }
        guard try strings("SELECT path FROM \(schema).recordings ORDER BY rowid") == audio,
              try strings("SELECT COALESCE(path,'') FROM \(schema).clipboard_items ORDER BY rowid") == paths,
              try strings("SELECT pinned FROM \(schema).clipboard_items ORDER BY rowid") == images.map({ $0.isProtected ? "1" : "0" }) else {
            throw StorageError.invalidLibrary
        }
        return Set(audio).union(images.compactMap(\.imageRelativePath))
    }
}
