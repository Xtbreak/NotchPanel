import Foundation
import NotchPanelCore

// All state, including descriptor callbacks, belongs to the monitor queue.
final class SourceTracking {
    let releases = DispatchGroup()
    var watchers: [URL: DirectoryAndFileWatcher] = [:]
    var cache: [URL: ParsedLog] = [:]
    var history: [String: Set<String>] = [:]
    var initialized = false
    let generation = UUID()
    private var dirty = Set<URL>()
    private var index: LogDiscovery?
    private var lastDiscovery: Date?
    private(set) var discoveryCount = 0
    var fetch: Task<AgentQuotaCache, Error>?
    var refreshing: Bool { fetch != nil }
    var isRunning = false
    var readings = AgentQuotaReadings()

    deinit { fetch?.cancel() }

    func refreshLogs(source: AgentSource, root: URL, now date: Date, queue: DispatchQueue,
                     changesOnly: Bool, changed: @escaping () -> Void) -> [LogFile] {
        let parse: (LogFile, ParsedLog?) -> ParsedLog = switch source {
        case .codex: CodexLogAdapter.parse
        case .claude: ClaudeLogAdapter.parse
        case .antigravity: AntigravityLogAdapter.parse
        }

        // 只复用目录清单；未被直接监听的第七个会话也可能在这次刷新时进入前六。
        let found: LogDiscovery
        if changesOnly, let index, let lastDiscovery, date >= lastDiscovery,
           source != .codex || Calendar.current.isDate(lastDiscovery, inSameDayAs: date),
           dirty.allSatisfy({ cache[$0] != nil }), index.directoriesUnchanged {
            found = index
        } else {
            found = switch source {
            case .codex: CodexLogAdapter.discover(root, now: date)
            case .claude: ClaudeLogAdapter.discover(root)
            case .antigravity: AntigravityLogAdapter.discover(root)
            }
            discoveryCount += 1
            lastDiscovery = date
            index = found.canCache ? found : nil
        }
        let files = found.recent(date)
        var paths = Set(found.directories)
        for file in files {
            if let old = cache[file.url], old.file.inode != file.inode {
                watchers[file.url] = nil
            }
            paths.insert(file.url)
            paths.insert(file.url.deletingLastPathComponent())
        }
        watchers = watchers.filter { paths.contains($0.key) && !$0.value.invalidated }
        for path in paths where watchers[path] == nil {
            watchers[path] = DirectoryAndFileWatcher(path, queue: queue, releases: releases) {
                [weak self] in
                self?.dirty.insert(path)
                changed()
            }
        }
        cache = Dictionary(uniqueKeysWithValues: files.map { file in
            let cached = cache[file.url]
            if let cached, cached.file == file, !dirty.contains(file.url), cached.cursor != nil {
                return (file.url, cached)
            }
            return (file.url, parse(file, cached))
        })
        dirty.removeAll(keepingCapacity: true)
        return files
    }
}
