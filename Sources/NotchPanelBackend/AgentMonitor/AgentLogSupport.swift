import Foundation
import NotchPanelCore

typealias LogObject = [String: Any]

struct LogFile: Equatable {
    let url: URL
    let modified: Date
    let size: Int
    let inode: UInt64

    init?(_ url: URL) {
        guard let a = try? FileManager.default.attributesOfItem(atPath: url.path),
              a[.type] as? FileAttributeType == .typeRegular,
              let date = a[.modificationDate] as? Date,
              let bytes = a[.size] as? Int, let id = a[.systemFileNumber] as? UInt64 else { return nil }
        self.url = url
        modified = date
        size = bytes
        inode = id
    }

    func read(_ consume: (LogObject) -> Void) {
        let limit = 512 * 1024
        guard let file = try? FileHandle(forReadingFrom: url) else { return }
        defer { try? file.close() }
        do {
            try file.seek(toOffset: UInt64(max(0, size - limit)))
            guard let data = try file.read(upToCount: limit) else { return }
            let lines = data.split(separator: 10, omittingEmptySubsequences: false)
            for line in lines.dropFirst(size > limit ? 1 : 0) where !line.isEmpty {
                if let object = try? JSONSerialization.jsonObject(with: line) as? LogObject {
                    consume(object)
                }
            }
        } catch { return }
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
    var directories: [URL]
    var candidates: [URL]

    func recent(_ now: Date) -> [LogFile] {
        Array(candidates.compactMap(LogFile.init).filter {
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
    let value = object["used_percent"] ?? object["used_percentage"] ?? object["usedPercent"]
    guard let percent = value as? Double, percent.isFinite else { return nil }
    let reset = object["resets_at"] ?? object["resetsAt"]
    var date: Date?
    if let seconds = reset as? Double {
        date = Date(timeIntervalSince1970: seconds >= 1e12 ? seconds / 1000 : seconds)
    } else if let string = reset as? String {
        let formatter = ISO8601DateFormatter()
        date = formatter.date(from: string)
        if date == nil {
            formatter.formatOptions.insert(.withFractionalSeconds)
            date = formatter.date(from: string)
        }
    }
    return QuotaWindow(kind: kind, usedPercent: percent, resetsAt: date)
}

struct LogQuotas: Sendable {
    var five: QuotaWindow?
    var week: QuotaWindow?

    func normalized(_ now: Date) -> Self {
        func current(_ window: QuotaWindow?) -> QuotaWindow? {
            guard let window, let reset = window.resetsAt, reset <= now else { return window }
            return QuotaWindow(kind: window.kind, usedPercent: 0, resetsAt: reset)
        }
        return Self(five: current(five), week: current(week))
    }
}

struct ParsedLog {
    let file: LogFile
    let source: AgentSource
    var project: String
    var model = ""
    var state = AgentSessionState.idle
    var used: Int?
    var window: Int?
    var quotas = LogQuotas()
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
