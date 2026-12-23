import Foundation
import NotchPanelCore

private final class SourceTracking {
    let releases = DispatchGroup()
    var watchers: [URL: DirectoryAndFileWatcher] = [:]
    var cache: [URL: ParsedLog] = [:]
    var history: [String: Set<String>] = [:]
    var initialized = false
    var receiver: StatuslineReceiver?
    var report: StatuslineReport?
}

struct MonitorResources: Sendable {
    let watcherCounts: [AgentSource: Int]
    let timerActive: Bool
    let listening: Bool
    let snapshot: AgentMonitorSnapshot
    var watcherCount: Int { watcherCounts.values.reduce(0, +) }
}

public final class LiveAgentMonitorService: AgentMonitorServiceProtocol, @unchecked Sendable {
    public let snapshotStream: AsyncStream<AgentMonitorSnapshot>
    public let completionFlashStream: AsyncStream<AgentCompletionEvent>
    private let snapshots: AsyncStream<AgentMonitorSnapshot>.Continuation
    private let flashes: AsyncStream<AgentCompletionEvent>.Continuation
    private let roots: [AgentSource: URL]
    private let claudeSettingsURL: URL?
    private let port: UInt16?
    private let debounce: DispatchTimeInterval
    private let interval: TimeInterval
    private let now: @Sendable () -> Date

    // All mutable state is confined to this queue, including descriptor callbacks.
    private let queue = DispatchQueue(label: "NotchPanel.AgentMonitor", qos: .utility)
    private var settings = AgentMonitorSettings()
    private var started = false
    private var tracking: [AgentSource: SourceTracking] = [:]
    private var discovery: DispatchSourceTimer?
    private var pending: DispatchSourceTimer?
    private var latest = AgentMonitorSnapshot.empty
    private var hasPublished = false

    public convenience init() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        self.init(codexRoot: home.appendingPathComponent(".codex/sessions"),
                  claudeRoot: home.appendingPathComponent(".claude/projects"),
                  antigravityRoot: home.appendingPathComponent(".gemini/antigravity/brain"),
                  claudeSettingsURL: home.appendingPathComponent(".claude/settings.json"))
    }

    public init(codexRoot: URL, claudeRoot: URL, antigravityRoot: URL,
                claudeStatuslinePort: UInt16? = 43821, claudeSettingsURL: URL? = nil,
                debounceNanoseconds: UInt64 = 150_000_000,
                discoveryIntervalSeconds: TimeInterval = 15, now: @escaping @Sendable () -> Date = { Date() }) {
        roots = [.codex: codexRoot, .claude: claudeRoot, .antigravity: antigravityRoot]
        self.claudeSettingsURL = claudeSettingsURL
        port = claudeStatuslinePort
        debounce = .nanoseconds(Int(clamping: debounceNanoseconds))
        interval = max(0.01, discoveryIntervalSeconds)
        self.now = now
        (snapshotStream, snapshots) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(1))
        (completionFlashStream, flashes) = AsyncStream.makeStream()
    }

    public func start() async { await configure(active: true) }
    public func stop() async { await configure(active: false) }
    public func updateSettings(_ settings: AgentMonitorSettings) async { await configure(settings: settings) }

    public func refreshNow() async {
        await withCheckedContinuation { continuation in
            queue.async { [self] in
                for state in tracking.values { state.cache.removeAll() }
                refresh()
                continuation.resume()
            }
        }
    }

    private func configure(active: Bool? = nil, settings: AgentMonitorSettings? = nil) async {
        await withCheckedContinuation { continuation in
            queue.async { [self] in
                if let active { started = active }
                if let settings { self.settings = settings }
                let closing = DispatchGroup()
                for source in AgentSource.allCases {
                    if started && self.settings.isSourceEnabled(source) {
                        if tracking[source] == nil { enable(source) }
                    } else if let old = tracking.removeValue(forKey: source) {
                        closing.enter()
                        old.receiver = nil
                        old.watchers.removeAll()
                        old.releases.notify(queue: queue) { closing.leave() }
                    }
                }
                pending?.cancel()
                pending = nil
                if tracking.isEmpty {
                    discovery?.cancel()
                    discovery = nil
                } else {
                    startTimer()
                }
                refresh()
                closing.notify(queue: queue) { continuation.resume() }
            }
        }
    }

    private func enable(_ source: AgentSource) {
        let state = SourceTracking()
        tracking[source] = state
        if source == .claude, let port {
            state.receiver = StatuslineReceiver(port: port, queue: queue, releases: state.releases) {
                [weak self] quotas in self?.receive(quotas)
            }
        }
    }

    private func receive(_ quotas: LogQuotas) {
        guard let state = tracking[.claude] else { return }
        state.report = StatuslineReport(quotas: quotas, received: now())
        refresh()
    }

    func ingestStatusline(_ request: Data) async {
        guard let quotas = parseStatuslineHTTPRequest(request) else { return }
        await withCheckedContinuation { continuation in
            queue.async { [self] in
                receive(quotas)
                continuation.resume()
            }
        }
    }

    private func startTimer() {
        guard discovery == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + interval, repeating: interval, leeway: .seconds(5))
        timer.setEventHandler { [weak self] in self?.refresh() }
        discovery = timer
        timer.activate()
    }

    private func schedule() {
        if pending == nil {
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.setEventHandler { [weak self] in self?.refresh() }
            pending = timer
            timer.activate()
        }
        pending?.schedule(deadline: .now() + debounce)
    }

    private func refresh() {
        guard started && settings.enabled else {
            if !hasPublished || latest != .empty { emit(.empty) }
            return
        }
        let date = now()
        let reported = normalizeStatuslineQuota(tracking[.claude]?.report, now: date)
        var sessions: [AgentSessionSnapshot] = []
        for (source, state) in tracking {
            guard let root = roots[source] else { continue }
            let found: LogDiscovery
            let parse: (LogFile) -> ParsedLog
            switch source {
            case .codex:
                found = CodexLogAdapter.discover(root, now: date)
                parse = CodexLogAdapter.parse
            case .claude:
                found = ClaudeLogAdapter.discover(root)
                parse = ClaudeLogAdapter.parse
            case .antigravity:
                found = AntigravityLogAdapter.discover(root)
                parse = AntigravityLogAdapter.parse
            }
            let files = found.recent(date)
            var paths = Set(found.directories)
            for file in files {
                if let old = state.cache[file.url], old.file.inode != file.inode {
                    state.watchers[file.url] = nil
                }
                paths.insert(file.url)
                paths.insert(file.url.deletingLastPathComponent())
            }
            state.watchers = state.watchers.filter { paths.contains($0.key) && !$0.value.invalidated }
            for path in paths where state.watchers[path] == nil {
                state.watchers[path] = DirectoryAndFileWatcher(path, queue: queue, releases: state.releases) {
                    [weak self, weak state] in
                    state?.cache[path] = nil
                    self?.schedule()
                }
            }
            var cache: [URL: ParsedLog] = [:]
            for file in files {
                var log: ParsedLog
                if let cached = state.cache[file.url], cached.file == file { log = cached }
                else { log = parse(file) }
                cache[file.url] = log
                if source == .claude, reported.five != nil || reported.week != nil {
                    log.quotas = reported
                }
                let session = log.snapshot(now: date)
                sessions.append(session)
                if state.initialized, session.state == .completed, let turn = log.completedTurnID,
                   state.history[session.id]?.contains(turn) != true {
                    flashes.yield(AgentCompletionEvent(source: source, sessionID: session.id,
                                                       projectName: session.projectName, completedAt: date))
                }
                state.history[session.id, default: []].formUnion(log.completedIDs)
            }
            state.cache = cache
            state.initialized = true
        }
        let sourceStatuses = AgentSource.quotaSupportedSources.map { source in
            connectionStatus(source, sessions: sessions.filter { $0.source == source }, reported: reported)
        }
        publish(sessions, sourceStatuses, date)
    }

    private func claudeStatuslineConfigured() -> Bool {
        let limit = 256 * 1024
        guard let url = claudeSettingsURL, let file = LogFile(url), file.size <= limit,
              let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: limit),
              let text = String(data: data, encoding: .utf8) else { return false }
        return text.contains("43821") || text.contains("/usage/claude")
    }

    private func connectionStatus(_ source: AgentSource, sessions: [AgentSessionSnapshot],
                                  reported: LogQuotas) -> AgentSourceConnectionStatus {
        guard let trackingState = tracking[source], let root = roots[source] else {
            return .init(source: source, state: .disabled, summary: "未启用")
        }
        var directory: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: root.path, isDirectory: &directory) && directory.boolValue
        let listening = source == .claude && trackingState.receiver != nil
        let configured = source == .claude && claudeStatuslineConfigured()
        // Discovery orders each source by modification time, before running sessions get display priority.
        let session = sessions.first { $0.primaryQuota != nil }
        let reportQuota = source == .claude ? [reported.week, reported.five].compactMap { $0 }
            .max { $0.usedPercent < $1.usedPercent } : nil
        let quota = reportQuota ?? session?.primaryQuota
        let state: AgentConnectionState
        let summary: String
        if let quota {
            state = .connected
            summary = "已连接 · \(Int(quota.usedPercent.rounded()))%"
        } else if !exists {
            state = .missingData
            summary = source == .codex ? "未检测到 Codex 目录" : "未检测到 Claude 目录"
        } else if sessions.isEmpty && !listening {
            state = .waitingSession
            summary = source == .codex ? "已就绪 · 暂无近期会话" : "已就绪 · 暂无会话"
        } else {
            state = .waitingQuota
            summary = source == .codex ? "已连日志 · 待读取额度" : (configured ? "等待额度上报" : "未配置额度上报")
        }
        return .init(source: source, state: state, summary: summary, activeSessionCount: sessions.count,
                     latestQuotaPercent: quota?.usedPercent, latestQuotaLabel: quota?.kind.displayLabel,
                     lastUpdatedAt: reportQuota == nil ? session?.updatedAt : trackingState.report?.received,
                     statuslineListening: listening, statuslineConfigured: configured)
    }

    private func publish(_ input: [AgentSessionSnapshot], _ sourceStatuses: [AgentSourceConnectionStatus],
                         _ date: Date) {
        let sessions = input.sorted {
            if ($0.state == .running) != ($1.state == .running) { return $0.state == .running }
            return $0.updatedAt == $1.updatedAt ? $0.id < $1.id : $0.updatedAt > $1.updatedAt
        }
        let preferred = settings.barDisplayPreference.rawValue
        let primary = sessions.first { $0.source.rawValue == preferred } ?? sessions.first
        let quota = primary?.primaryQuota ?? sessions.lazy.compactMap(\.primaryQuota).first
        guard latest.sourceStatuses != sourceStatuses || latest.sessions != sessions ||
              latest.primarySessionID != primary?.id ||
              latest.displayedQuotaPercent != quota?.usedPercent ||
              latest.displayedQuotaLabel != quota?.kind.displayLabel ||
              latest.displayedContextPercent != primary?.contextUsedPercent else { return }
        emit(AgentMonitorSnapshot(sessions: sessions, sourceStatuses: sourceStatuses,
                                  primarySessionID: primary?.id,
                                  displayedQuotaPercent: quota?.usedPercent,
                                  displayedQuotaLabel: quota?.kind.displayLabel,
                                  displayedContextPercent: primary?.contextUsedPercent, updatedAt: date))
    }

    private func emit(_ snapshot: AgentMonitorSnapshot) {
        latest = snapshot
        hasPublished = true
        snapshots.yield(snapshot)
    }

    func debugResourceState() -> MonitorResources {
        queue.sync {
            MonitorResources(watcherCounts: tracking.mapValues { $0.watchers.count },
                             timerActive: discovery != nil || pending != nil,
                             listening: tracking[.claude]?.receiver != nil, snapshot: latest)
        }
    }

    deinit {
        discovery?.cancel()
        pending?.cancel()
        snapshots.finish()
        flashes.finish()
    }
}
