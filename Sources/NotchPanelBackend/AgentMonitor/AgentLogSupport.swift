import Foundation
import NotchPanelCore

typealias LogObject = [String: Any]

struct LogFile: Equatable {
    let url: URL
    let modified: Date
    let size: Int
    let inode: UInt64

    // 与 attributesOfItem 相同，不跟随末级符号链接。只读取筛选需要的元数据。
    init?(_ url: URL, path: String? = nil) {
        var info = stat()
        guard lstat(path ?? url.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              let bytes = Int(exactly: info.st_size), bytes >= 0 else { return nil }
        self.url = url
        modified = Date(timeIntervalSince1970: Double(info.st_mtimespec.tv_sec)
            + Double(info.st_mtimespec.tv_nsec) / 1_000_000_000)
        size = bytes
        inode = UInt64(info.st_ino)
    }

    struct Cursor {
        let nextLine: Int
        let windowHash: Int
        let skippingOversizedLine: Bool
    }

    // 只缓存解析状态和校验位置，不持有日志正文。短读和轮换由下一次监听或定时发现重试。
    func read(source: AgentSource, project: String, previous: ParsedLog?,
              consume: (inout ParsedLog, LogObject) -> Void) -> ParsedLog {
        let initial = ParsedLog(file: self, source: source, project: project)
        guard let handle = try? FileHandle(forReadingFrom: url) else { return initial }
        defer { try? handle.close() }
        do {
            // 一次有界读取，复核上次解析窗口。文件截断后原地改写时，
            // 即使尾部重复且文件变长，也不能沿用已被替换的会话状态。
            let limit = 512 * 1024
            let first = max(0, size - limit)
            let candidate = previous.flatMap { old -> ParsedLog? in
                guard let cursor = old.cursor, old.source == source, old.file.url == url,
                      old.file.inode == inode, old.file.size < size, cursor.nextLine >= first else { return nil }
                return old
            }
            let origin = candidate.map { max(0, $0.file.size - limit) } ?? first
            try handle.seek(toOffset: UInt64(origin))
            let bytes = try handle.read(upToCount: size - origin) ?? Data()
            guard bytes.count == size - origin else { return initial }

            func fingerprint(_ range: Range<Int>) -> Int {
                var hash = Hasher()
                bytes.withUnsafeBytes { raw in
                    hash.combine(bytes: UnsafeRawBufferPointer(rebasing: raw[range]))
                }
                return hash.finalize()
            }
            var result = initial
            var offset = first - origin
            var skipFragment = first > 0
            if let old = candidate, let cursor = old.cursor,
               fingerprint(0..<(old.file.size - origin)) == cursor.windowHash {
                offset = cursor.nextLine - origin
                skipFragment = cursor.skippingOversizedLine
                result = old
                result.file = self
                result.completedIDs.removeAll()
            }
            while offset < bytes.endIndex {
                let newline = bytes[offset...].firstIndex(of: 10)
                let end = newline ?? bytes.endIndex
                if !skipFragment, end > offset {
                    if let row = quotaObject(bytes[offset..<end]) {
                        consume(&result, row)
                    } else if newline == nil {
                        // 末行可能跨多次写入，下一次从这一行开头重新读取。
                        break
                    }
                }
                if newline != nil { skipFragment = false }
                offset = newline.map { $0 + 1 } ?? bytes.endIndex
            }
            result.cursor = Cursor(nextLine: origin + offset, windowHash: fingerprint((first - origin)..<bytes.endIndex),
                                   skippingOversizedLine: skipFragment)
            return result
        } catch { return initial }
    }
}

func children(_ directory: URL, directories: Bool = false) -> [URL] {
    let urls = (try? FileManager.default.contentsOfDirectory(
        at: directory, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
        options: [.skipsHiddenFiles])) ?? []
    return urls.filter {
        guard directories else { return $0.pathExtension == "jsonl" }
        let values = try? $0.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        return values?.isDirectory == true && values?.isSymbolicLink != true
    }
}

struct LogDiscovery {
    let directories: [URL]
    private let candidates: [(url: URL, path: String)]
    private let folders: [(path: String, stamp: Stamp?)]

    // 目录增删、交换或先前缺失的日期目录首次出现时重新列举。Claude 的空项目也要检查。
    private struct Stamp: Equatable {
        let inode: ino_t
        let seconds: time_t
        let nanos: Int
        init?(_ path: String) {
            var info = stat()
            guard stat(path, &info) == 0 else { return nil }
            inode = info.st_ino
            seconds = info.st_mtimespec.tv_sec
            nanos = info.st_mtimespec.tv_nsec
        }
    }

    init(directories: [URL], candidates: [URL], projects: [URL] = []) {
        self.directories = directories
        self.candidates = candidates.map { ($0, $0.path) }
        folders = (directories + projects).map { ($0.path, Stamp($0.path)) }
    }

    // 保留路径的数量有上限。不对每个候选单独建立文件监听。
    var canCache: Bool { candidates.count + folders.count <= 2048 }

    var directoriesUnchanged: Bool {
        folders.allSatisfy { Stamp($0.path) == $0.stamp }
    }

    func recent(_ now: Date) -> [LogFile] {
        Array(candidates.compactMap { LogFile($0.url, path: $0.path) }.filter {
            now.timeIntervalSince($0.modified) <= 43_200
        }.sorted {
            $0.modified == $1.modified ? $0.url.path < $1.url.path : $0.modified > $1.modified
        }.prefix(6))
    }
}

func tokenSum(_ object: LogObject, _ fields: String...) -> Int {
    var total = 0
    for key in fields {
        guard let n = object[key] as? Int, n > 0 else { continue }
        guard n <= Int.max - total else { return 0 }
        total += n
    }
    return total
}

func quotaWindow(_ object: LogObject, kind: QuotaWindowKind) -> QuotaWindow? {
    let value = object["utilization"] ?? object["used_percent"] ?? object["used_percentage"] ?? object["usedPercent"]
    guard let percent = quotaNumber(value), (0...100).contains(percent) else { return nil }
    return QuotaWindow(kind: kind, usedPercent: percent, resetsAt: quotaDate(object["resets_at"] ?? object["resetsAt"]))
}

struct LogQuotas: Sendable {
    var five: QuotaWindow?
    var week: QuotaWindow?
    var pools: [NamedQuotaWindow] = []

    var isEmpty: Bool { five == nil && week == nil && pools.isEmpty }

    var primary: QuotaWindow? {
        [week, five].compactMap { $0 }.max { $0.usedPercent < $1.usedPercent }
            ?? pools.max { $0.usedPercent < $1.usedPercent }?.window
    }

    func normalized(_ now: Date) -> Self {
        Self(five: five?.normalized(now), week: week?.normalized(now), pools: pools.map { $0.normalized(now) })
    }

    mutating func summarizePools() {
        func maximum(_ kind: QuotaWindowKind) -> QuotaWindow? {
            pools.filter { $0.kind == kind }.max { $0.usedPercent < $1.usedPercent }?.window
        }
        five = maximum(.fiveHour)
        week = maximum(.weekly)
    }
}

struct ParsedLog {
    var file: LogFile
    var cursor: LogFile.Cursor?
    let source: AgentSource
    var project: String
    var model = ""
    var state = AgentSessionState.idle
    var used: Int?
    var window: Int?
    var quotas = LogQuotas()
    var quotaObservedAt: Date?
    var turnID: String?
    var completedTurnID: String?
    var completedIDs = Set<String>()

    mutating func complete(_ id: String?) {
        state = .completed
        completedTurnID = id
        if let id { completedIDs.insert(id) }
    }

    mutating func setProject(_ cwd: Any?) {
        if let path = cwd as? String, !path.isEmpty {
            project = String((path as NSString).lastPathComponent.prefix(48))
        }
    }

    mutating func estimateWindow() {
        let name = model.lowercased()
        let large = name.contains("[1m]") || (source == .antigravity && name.contains("gemini"))
        window = large || (used ?? 0) > 200_000 ? 1_000_000 : 200_000
    }

    func snapshot(now: Date) -> AgentSessionSnapshot {
        let stale = state == .running && now.timeIntervalSince(file.modified) > 900
        var percent: Double?
        if let used, let window, used > 0, window > 0 {
            percent = Double(used) / Double(window) * 100
        }
        let limits = quotas.normalized(now)
        return AgentSessionSnapshot(
            id: source.rawValue + ":" + file.url.path, source: source, projectName: project,
            modelName: model, state: stale ? .idle : state, contextUsedPercent: percent,
            contextUsedTokens: used, contextWindowTokens: window, fiveHourQuota: limits.five,
            weeklyQuota: limits.week, updatedAt: file.modified)
    }
}

// All mutations and callbacks run on the monitor's serial queue.
final class DirectoryAndFileWatcher {
    private let source: DispatchSourceFileSystemObject
    private(set) var invalidated = false

    init?(_ url: URL, queue: DispatchQueue, releases: DispatchGroup, changed: @escaping () -> Void) {
        let fd = open(url.path, O_EVTONLY | O_CLOEXEC | O_NOFOLLOW)
        guard fd >= 0 else { return nil }
        source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd, eventMask: [.write, .extend, .rename, .delete, .attrib], queue: queue)
        releases.enter()
        source.setCancelHandler {
            close(fd)
            releases.leave()
        }
        source.setEventHandler { [weak self] in
            guard let self else { return }
            if !self.source.data.intersection([.rename, .delete]).isEmpty {
                self.invalidated = true
                self.source.cancel()
            }
            changed()
        }
        source.activate()
    }

    deinit { source.cancel() }
}
