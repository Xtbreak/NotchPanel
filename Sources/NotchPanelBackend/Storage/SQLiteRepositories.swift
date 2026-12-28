import Darwin
import Foundation
import NotchPanelCore

public actor SQLiteTodoStore: TodoStoreProtocol {
    private let database: SQLiteDatabase

    public init(database: SQLiteDatabase) { self.database = database }

    public func loadAll() async throws -> TodoBoardSnapshot {
        try await database.access { db in
            try db.transaction(write: false) { try db.readTodos().trackingChanges() }
        }
    }

    public func save(_ snapshot: TodoBoardSnapshot) async throws {
        _ = try await write(snapshot, replacing: snapshot.readSnapshot)
    }

    @discardableResult
    public func merge(_ snapshot: TodoBoardSnapshot, replacing base: TodoBoardSnapshot) async throws -> TodoBoardSnapshot {
        try await write(snapshot, replacing: base)
    }

    private func write(_ snapshot: TodoBoardSnapshot, replacing base: TodoBoardSnapshot?) async throws -> TodoBoardSnapshot {
        try await database.access { db in
            try db.transaction {
                // 读库失败时绝不写回。读、合并、落盘均在 BEGIN IMMEDIATE 之后，防止收件箱与手动编辑互相覆盖。
                let current = try db.readTodos()
                let result = try base.map { try current.merging(snapshot, replacing: $0) } ?? snapshot
                try db.writeChanges(from: current, to: result)
                return result.trackingChanges()
            }
        }
    }
}

private extension SQLiteConnection {
    func readTodos() throws -> TodoBoardSnapshot {
        var names: [TodoPriority: String] = [:]
        for priority in TodoPriority.allCases {
            names[priority] = try strings("SELECT name FROM todo_categories WHERE priority=?",
                                          [.text(priority.rawValue)]).first
        }
        let items = try keyedModels(TodoItem.self, from: "todo_items", order: "position,rowid")
        return TodoBoardSnapshot(categoryNames: names, items: items)
    }

    func writeChanges(from before: TodoBoardSnapshot, to after: TodoBoardSnapshot) throws {
        let identifiers = Set(after.items.map(\.id))
        guard identifiers.count == after.items.count else { throw StorageError.invalidData }
        for key in TodoPriority.allCases where before.categoryNames[key] != after.categoryNames[key] {
            if let name = after.categoryNames[key] {
                try execute("INSERT OR REPLACE INTO todo_categories(priority,name) VALUES(?,?)",
                            [.text(key.rawValue), .text(name)])
            } else {
                try execute("DELETE FROM todo_categories WHERE priority=?", [.text(key.rawValue)])
            }
        }
        for item in before.items where !identifiers.contains(item.id) {
            try execute("DELETE FROM todo_items WHERE id=?", [.text(item.id.uuidString)])
        }
        for (position, item) in after.items.enumerated() {
            if position < before.items.count, before.items[position] == item { continue }
            try execute("""
                INSERT INTO todo_items(id,position,payload) VALUES(?,?,?)
                ON CONFLICT(id) DO UPDATE SET position=excluded.position,payload=excluded.payload
                """, [.text(item.id.uuidString), .integer(position), try .json(item)])
        }
    }
}

public actor SQLiteNoteStore: NoteStoreProtocol {
    private let database: SQLiteDatabase

    public init(database: SQLiteDatabase) { self.database = database }

    public func loadAll() async throws -> [NoteItem] {
        try await database.access { db in
            try db.models(NoteItem.self, "SELECT payload FROM notes ORDER BY updatedAt DESC,rowid DESC")
        }
    }

    public func upsert(_ note: NoteItem) async throws {
        try await database.access { db in
            try db.execute("""
                INSERT INTO notes(id,updatedAt,payload) VALUES(?,?,?)
                ON CONFLICT(id) DO UPDATE SET updatedAt=excluded.updatedAt,payload=excluded.payload
                """, [.text(note.id.uuidString), .real(note.updatedAt.timeIntervalSinceReferenceDate), try .json(note)])
        }
    }

    public func delete(id: UUID) async throws {
        try await database.access { try $0.execute("DELETE FROM notes WHERE id=?", [.text(id.uuidString)]) }
    }
}

private extension SQLiteDatabase {
    // 逐级拒绝符号链接，包括目标尚不存在的悬空链接。
    nonisolated func mediaURL(_ path: String) -> URL? {
        Self.mediaURL(path, in: baseDir)
    }
}

extension SQLiteDatabase {
    static func mediaURL(_ path: String, in baseDir: URL) -> URL? {
        let parts = path.components(separatedBy: "/")
        guard !path.utf8.contains(0), let first = parts.first,
              !first.lowercased().hasPrefix("notchpanel.sqlite3"),
              !first.lowercased().hasPrefix("notchpanel.db"),
              first.lowercased() != "settings.json" else { return nil }
        var url = baseDir
        for (index, part) in parts.enumerated() {
            guard !part.isEmpty, part != ".", part != ".." else { return nil }
            url.appendPathComponent(part, isDirectory: false)
            var info = stat()
            if lstat(url.path, &info) == 0 {
                let expected = index == parts.count - 1 ? S_IFREG : S_IFDIR
                guard info.st_mode & mode_t(S_IFMT) == mode_t(expected) else { return nil }
            } else if errno != ENOENT {
                return nil
            }
        }
        return url
    }
}

private extension SQLiteConnection {
    // 先提交再删文件。两个表均无引用时才清理，失败时保留文件。
    func cleanup(_ paths: [String], in database: SQLiteDatabase) {
        pathsLoop: for path in Set(paths) {
            guard database.mediaURL(path) != nil else { continue }
            let references = try? strings("""
                SELECT 1 FROM clipboard_items WHERE path=? COLLATE NOCASE
                UNION ALL SELECT 1 FROM recordings WHERE path=? COLLATE NOCASE LIMIT 1
                """, [.text(path), .text(path)])
            guard references?.isEmpty == true else { continue }
            // 允许基目录上方的系统链接（如 /var），其下逐级拒绝符号链接。
            let flags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
            var parent = open(database.baseDir.path, flags)
            guard parent >= 0 else { continue }
            defer { close(parent) }
            let parts = path.components(separatedBy: "/")
            for part in parts.dropLast() {
                let child = openat(parent, part, flags)
                guard child >= 0 else { continue pathsLoop }
                close(parent)
                parent = child
            }
            var info = stat()
            guard let name = parts.last,
                  fstatat(parent, name, &info, AT_SYMLINK_NOFOLLOW) == 0,
                  info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG) else { continue }
            _ = unlinkat(parent, name, 0)
        }
    }
}

public actor SQLiteRecordingStore: RecordingStoreProtocol {
    private let database: SQLiteDatabase

    public init(database: SQLiteDatabase) { self.database = database }

    public nonisolated func audioFileURL(for relativePath: String) -> URL {
        database.mediaURL(relativePath) ?? database.baseDir
    }

    public func loadAll() async throws -> [RecordingItem] {
        try await database.access {
            try $0.models(RecordingItem.self, "SELECT payload FROM recordings ORDER BY createdAt DESC,rowid DESC")
        }
    }

    public func upsert(_ item: RecordingItem) async throws {
        try await database.access { [database] db in
            guard database.mediaURL(item.relativeAudioPath) != nil else { throw StorageError.unsafePath }
            try db.execute("""
                INSERT INTO recordings(id,createdAt,path,payload) VALUES(?,?,?,?)
                ON CONFLICT(id) DO UPDATE SET createdAt=excluded.createdAt,path=excluded.path,payload=excluded.payload
                """, [.text(item.id.uuidString), .real(item.createdAt.timeIntervalSinceReferenceDate),
                      .text(item.relativeAudioPath), try .json(item)])
        }
    }

    public func delete(id: UUID) async throws {
        try await database.access { [database] db in
            let paths = try db.transaction {
                try db.strings("DELETE FROM recordings WHERE id=? RETURNING path", [.text(id.uuidString)])
            }
            db.cleanup(paths, in: database)
        }
    }
}

public actor SQLiteClipboardStore: ClipboardStoreProtocol {
    private let database: SQLiteDatabase

    public init(database: SQLiteDatabase) { self.database = database }

    public nonisolated func imageFileURL(for relativePath: String) -> URL {
        database.mediaURL(relativePath) ?? database.baseDir
    }

    func lookup(id: UUID) async throws -> ClipboardItem? {
        try await database.access {
            try $0.models(ClipboardItem.self, "SELECT payload FROM clipboard_items WHERE id=?",
                          [.text(id.uuidString)]).first
        }
    }

    public func loadRecent(limit: Int) async throws -> [ClipboardItem] {
        // 沿用原表的 pinned 索引表示「免清理」，避免每次采集都扫描所有大文本。
        // 实际置顶与收藏独立保存在 payload 中，展示顺序只由置顶和时间决定。
        try await database.access {
            let items = try $0.models(ClipboardItem.self, """
                SELECT payload FROM clipboard_items ORDER BY pinned DESC,createdAt DESC,rowid DESC
                LIMIT CAST(? + (SELECT COUNT(*) FROM clipboard_items WHERE pinned=1) AS INTEGER)
                """, [.integer(max(0, limit))])
            return ClipboardItem.recent(items, limit: limit)
        }
    }

    public func setPinned(_ pinned: Bool, id: UUID) async throws {
        try await updateMetadata(id: id) { $0.isPinned = pinned }
    }

    public func setFavoriteNote(_ note: String?, id: UUID) async throws {
        try await updateMetadata(id: id) { $0.favoriteNote = note }
    }

    private func updateMetadata(id: UUID, change: @escaping @Sendable (inout ClipboardItem) -> Void) async throws {
        try await database.access { [database] db in
            try db.transaction {
                let key = SQLValue.text(id.uuidString)
                guard var item = try db.models(ClipboardItem.self, "SELECT payload FROM clipboard_items WHERE id=?",
                                               [key]).first, item.id == id else {
                    throw StorageError.missingClipboardItem
                }
                if item.kind == .image {
                    guard let path = item.imageRelativePath, let file = database.mediaURL(path),
                          try storageKind(file) == .typeRegular else { throw StorageError.missingClipboardItem }
                }
                change(&item)
                try db.execute("UPDATE clipboard_items SET pinned=?,payload=? WHERE id=?",
                               [.integer(item.isProtected ? 1 : 0), try .json(item), key])
            }
        }
    }

    public func save(_ item: ClipboardItem, maxItems: Int) async throws {
        try await database.access { [database] db in
            if let path = item.imageRelativePath, database.mediaURL(path) == nil { throw StorageError.unsafePath }
            let paths = try db.transaction {
                let id = SQLValue.text(item.id.uuidString)
                let old = try db.strings("SELECT path FROM clipboard_items WHERE id=? AND path IS NOT NULL", [id])
                try db.execute("""
                    INSERT OR REPLACE INTO clipboard_items(id,createdAt,pinned,path,payload) VALUES(?,?,?,?,?)
                    """, [id, .real(item.createdAt.timeIntervalSinceReferenceDate), .integer(item.isProtected ? 1 : 0),
                          item.imageRelativePath.map(SQLValue.text) ?? .null, try .json(item)])
                let removed = try db.strings("""
                    DELETE FROM clipboard_items WHERE pinned=0 AND rowid IN (
                        SELECT rowid FROM clipboard_items WHERE pinned=0 ORDER BY createdAt DESC,rowid DESC
                        LIMIT -1 OFFSET ?
                    ) RETURNING COALESCE(path,'')
                    """, [.integer(max(0, maxItems))])
                return old + removed
            }
            db.cleanup(paths, in: database)
        }
    }

    public func delete(id: UUID) async throws {
        try await remove(id: id)
    }

    public func clearAll() async throws {
        try await remove(id: nil)
    }

    public func clearUnpinned(through cutoff: Date) async throws {
        try await remove(id: nil, through: cutoff)
    }

    private func remove(id: UUID?, through cutoff: Date? = nil) async throws {
        try await database.access { [database] db in
            let paths = try db.transaction {
                if let id {
                    return try db.strings("DELETE FROM clipboard_items WHERE id=? RETURNING COALESCE(path,'')",
                                          [.text(id.uuidString)])
                }
                if let cutoff {
                    return try db.strings("DELETE FROM clipboard_items WHERE pinned=0 AND createdAt<=? RETURNING COALESCE(path,'')",
                                          [.real(cutoff.timeIntervalSinceReferenceDate)])
                }
                return try db.strings("DELETE FROM clipboard_items WHERE pinned=0 RETURNING COALESCE(path,'')")
            }
            db.cleanup(paths, in: database)
        }
    }
}
