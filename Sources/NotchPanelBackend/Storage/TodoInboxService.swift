import CryptoKit
import Darwin
import Foundation
import NotchPanelCore

public actor LiveTodoInboxService: TodoInboxServiceProtocol {
    public nonisolated let inboxDirectoryURL: URL
    public nonisolated let importStream: AsyncStream<TodoInboxImportEvent>
    private let continuation: AsyncStream<TodoInboxImportEvent>.Continuation
    private let todoStore: any TodoStoreProtocol
    private let pollInterval: Duration
    private var polling: Task<Void, Never>?
    private var scanning = false
    private var stopWaiters: [CheckedContinuation<Void, Never>] = []
    private static let processingPrefix = ".notch-processing-"
    private let manager = FileManager.default

    public init(baseDir: URL, todoStore: any TodoStoreProtocol, pollInterval: Duration = .seconds(2)) {
        inboxDirectoryURL = baseDir.appendingPathComponent("todo-inbox", isDirectory: true)
        (importStream, continuation) = AsyncStream.makeStream()
        self.todoStore = todoStore
        self.pollInterval = pollInterval > .zero ? pollInterval : .seconds(2)
    }

    deinit {
        polling?.cancel()
        continuation.finish()
    }

    public func start() async {
        guard polling == nil else { return }
        try? manager.createDirectory(at: inboxDirectoryURL, withIntermediateDirectories: true)
        polling = Task { [weak self, pollInterval] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: pollInterval) } catch { return }
                await self?.scanNow()
            }
        }
        await scanNow()
    }

    public func stop() async {
        polling?.cancel()
        polling = nil
        // 切换目录前须等正在写入的这一批完成归档。
        if scanning { await withCheckedContinuation { stopWaiters.append($0) } }
    }

    @discardableResult
    public func scanNow() async -> [TodoInboxImportEvent] {
        guard !scanning, !Task.isCancelled,
              (try? storageKind(inboxDirectoryURL)) == .typeDirectory,
              let names = try? manager.contentsOfDirectory(atPath: inboxDirectoryURL.path) else { return [] }
        scanning = true
        defer {
            scanning = false
            for waiter in stopWaiters { waiter.resume() }
            stopWaiters.removeAll()
        }
        let archive = inboxDirectoryURL.appendingPathComponent("processed", isDirectory: true)
        var events: [TodoInboxImportEvent] = []
        for name in names.sorted() {
            if Task.isCancelled || !stopWaiters.isEmpty { break }
            do {
                guard let file = try claim(name) else { continue }
                let holder = file.deletingLastPathComponent()
                // 仅删除空目录。若保存或归档失败，下次扫描会从该目录恢复并按稳定 ID 去重。
                defer { _ = rmdir(holder.path) }
                if try storageKind(archive) == nil {
                    try manager.createDirectory(at: archive, withIntermediateDirectories: false)
                }
                guard try storageKind(archive) == .typeDirectory else { continue }
                let report = try await process(file)
                let event = TodoInboxImportEvent(importedCount: report.imported, skippedCount: report.skipped,
                                                 sourceFileName: file.lastPathComponent)
                events.append(event)
                if report.imported > 0 { continuation.yield(event) }
                try archiveFile(file, in: archive, report: report)
            } catch {
                continue
            }
        }
        return events
    }

    // 先在同一目录原子认领，再读取该文件。外部程序同时投递的同名文件仍会留在收件箱。
    private func claim(_ name: String) throws -> URL? {
        let entry = inboxDirectoryURL.appendingPathComponent(name)
        if name.hasPrefix(Self.processingPrefix) {
            guard UUID(uuidString: String(name.dropFirst(Self.processingPrefix.count))) != nil,
                  try storageKind(entry) == .typeDirectory else { return nil }
            let files = try manager.contentsOfDirectory(atPath: entry.path)
            if files.isEmpty { _ = rmdir(entry.path) }
            guard files.count == 1, let first = files.first,
                  !first.hasPrefix("."), first.hasSuffix(".json") else { return nil }
            let pending = entry.appendingPathComponent(first)
            return try storageKind(pending) == .typeRegular ? pending : nil
        }
        guard !name.hasPrefix("."), name.hasSuffix(".json"), try storageKind(entry) == .typeRegular else { return nil }
        let holder = inboxDirectoryURL.appendingPathComponent(Self.processingPrefix + UUID().uuidString, isDirectory: true)
        try manager.createDirectory(at: holder, withIntermediateDirectories: false)
        let pending = holder.appendingPathComponent(name)
        do {
            try manager.moveItem(at: entry, to: pending)
            guard try storageKind(pending) == .typeRegular else { throw StorageError.unsafePath }
            return pending
        } catch {
            _ = rmdir(holder.path)
            throw error
        }
    }

    private struct Report: Encodable {
        var status = "none"
        var imported = 0
        var skipped = 0
        var warnings: [String] = []

        static func reject(_ message: String) -> Self {
            Self(status: "rejected", warnings: [message])
        }
    }

    private func archiveFile(_ file: URL, in directory: URL, report: Report) throws {
        guard try storageKind(directory) == .typeDirectory else { throw StorageError.unsafePath }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss-SSS"
        var date = Date()
        let suffix = file.lastPathComponent.utf8.count <= 220 ? file.lastPathComponent : UUID().uuidString + ".json"
        while true {
            let name = formatter.string(from: date) + "-" + suffix
            let target = directory.appendingPathComponent(name)
            let receipt = target.appendingPathExtension("report.json")
            if try storageKind(target) == nil && storageKind(receipt) == nil {
                try JSONEncoder().encode(report).write(to: receipt, options: .withoutOverwriting)
                do { try manager.moveItem(at: file, to: target) }
                catch {
                    try? manager.removeItem(at: receipt)
                    throw error
                }
                return
            }
            date.addTimeInterval(0.001)
        }
    }

    private func process(_ file: URL) async throws -> Report {
        let limit = 1_048_576
        let fd = open(file.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw StorageError.unsafePath }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG) else { throw StorageError.unsafePath }
        guard info.st_size <= limit else { return .reject("文件超过 1 MB") }
        let data = try handle.read(upToCount: limit + 1) ?? Data()
        guard data.count <= limit else { return .reject("文件超过 1 MB") }
        guard let json = try? JSONSerialization.jsonObject(with: data),
              let rows = json as? [Any] ?? (json as? [String: Any])?["todos"] as? [Any] else {
            return .reject("JSON 无效或缺少待办数组")
        }
        let base = try await todoStore.loadAll()
        var board = base
        var ids = Set(board.items.map(\.id))
        let digest = Data(SHA256.hash(data: data)).base64EncodedString()
        var report = Report()
        if rows.count > 200 { report.warnings.append("仅处理前 200 条") }
        for (index, value) in rows.prefix(200).enumerated() {
            guard let row = value as? [String: Any],
                  let raw = row["text"] as? String,
                  let category = row["category"] as? String,
                  let priority = Self.priority(category, board: board),
                  let id = Self.identifier(row["id"], fallback: "\(digest):\(index)"),
                  let deadline = Self.deadline(row["deadline"]) else {
                report.warnings.append("第 \(index + 1) 条字段无效")
                continue
            }
            let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else {
                report.warnings.append("第 \(index + 1) 条内容为空")
                continue
            }
            guard ids.insert(id).inserted else { continue }
            if text.count > 120 { report.warnings.append("第 \(index + 1) 条已截取至 120 字符") }
            board.items.append(TodoItem(id: id, priority: priority, text: String(text.prefix(120)), deadline: deadline))
            report.imported += 1
        }
        report.skipped = rows.count - report.imported
        if report.imported > 0 {
            try await todoStore.merge(board, replacing: base)
            report.status = report.skipped > 0 ? "partial" : "imported"
        }
        return report
    }

    private static func priority(_ raw: String, board: TodoBoardSnapshot) -> TodoPriority? {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return TodoPriority(rawValue: name.uppercased()) ?? TodoPriority.allCases.first {
            board.categoryName(for: $0).caseInsensitiveCompare(name) == .orderedSame
        }
    }

    private static func identifier(_ value: Any?, fallback: String) -> UUID? {
        let key: String
        if let value, !(value is NSNull) {
            guard let id = value as? String, (1...128).contains(id.utf8.count),
                  id.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0)
                      || (97...122).contains($0) || "._:-".utf8.contains($0) }) else { return nil }
            if let uuid = UUID(uuidString: id) { return uuid }
            key = "id:" + id
        } else {
            key = "file:" + fallback
        }
        // UUIDv5，使用 URL 命名空间和应用专属名称。
        var namespace = UUID(uuidString: "6ba7b811-9dad-11d1-80b4-00c04fd430c8")!.uuid
        var data = withUnsafeBytes(of: &namespace) { Data($0) }
        data.append(contentsOf: ("notchpanel:todo:" + key).utf8)
        var bytes = Array(Insecure.SHA1.hash(data: data).prefix(16))
        bytes[6] = (bytes[6] & 0x0f) | 0x50
        bytes[8] = (bytes[8] & 0x3f) | 0x80
        return bytes.withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)) }
    }

    private static func deadline(_ value: Any?) -> Date? {
        guard let value, !(value is NSNull) else { return TodoItem.defaultDeadline() }
        if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() {
            let time = number.doubleValue
            return Date(timeIntervalSince1970: abs(time) >= 100_000_000_000 ? time / 1000 : time)
        }
        guard let string = value as? String else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        if string.count == 10 {
            formatter.dateFormat = "yyyy-MM-dd"
            guard let date = formatter.date(from: string), formatter.string(from: date) == string else { return nil }
            return TodoItem.defaultDeadline(from: date)
        }
        for format in ["yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd'T'HH:mm:ss.SSS", "yyyy-MM-dd'T'HH:mm"] {
            for suffix in ["XXXXX", "XX", ""] {
                formatter.dateFormat = format + suffix
                if let date = formatter.date(from: string) { return date }
            }
        }
        return nil
    }
}
