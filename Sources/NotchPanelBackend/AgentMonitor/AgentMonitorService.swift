import Foundation
import NotchPanelCore

private final class SourceTracking {
    let releases = DispatchGroup()
    var watchers: [URL: DirectoryAndFileWatcher] = [:]
    var cache: [URL: ParsedLog] = [:]
    var history: [String: Set<String>] = [:]
    var initialized = false
    let generation = UUID()
    var refreshing = false
    var isRunning = false
    var readings = AgentQuotaReadings()
}

struct MonitorResources: Sendable {
    let watcherCounts: [AgentSource: Int]
    let timerActive: Bool
    let quotaTimerActive: Bool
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
    private let cacheDirectory: URL?
    private let claudeGlobalConfigURL: URL
    private let codexHome: URL?
    private let cliRunner: CLIRunner
    private let receiverFactory: StatuslineFactory?
    private let receiverReleases = DispatchGroup()
    private var receiver: (any StatuslineListening)?
    private let debounce: DispatchTimeInterval
    private let interval: TimeInterval
    private let now: @Sendable () -> Date

    // All mutable state is confined to this queue, including descriptor callbacks.
    private let queue = DispatchQueue(label: "NotchPanel.AgentMonitor", qos: .utility)
    private let scheduler: AgentQuotaScheduler
    private var settings = AgentMonitorSettings()
    private var started = false
    private var tracking: [AgentSource: SourceTracking] = [:]
    private var discovery: DispatchSourceTimer?
    private var pending: DispatchSourceTimer?
    private var latest = AgentMonitorSnapshot.empty
    private var hasPublished = false

    public convenience init(cacheDirectory: URL? = nil) {
        let home = FileManager.default.homeDirectoryForCurrentUser
        self.init(codexRoot: home.appendingPathComponent(".codex/sessions"),
                  claudeRoot: home.appendingPathComponent(".claude/projects"),
                  antigravityRoot: home.appendingPathComponent(".gemini/antigravity/brain"),
                  claudeSettingsURL: home.appendingPathComponent(".claude/settings.json"),
                  cacheDirectory: cacheDirectory)
    }

    public convenience init(codexRoot: URL, claudeRoot: URL, antigravityRoot: URL,
                            claudeStatuslinePort: UInt16? = 43821, claudeSettingsURL: URL? = nil,
                            debounceNanoseconds: UInt64 = 150_000_000, discoveryIntervalSeconds: TimeInterval = 15,
                            now: @escaping @Sendable () -> Date = { Date() }, cacheDirectory: URL? = nil,
                            claudeGlobalConfigURL: URL? = nil, cliRunner: CLIRunner = .live, codexHome: URL? = nil,
                            drawSpread: @escaping @Sendable (TimeInterval) -> TimeInterval = {
                                $0 > 0 ? Double.random(in: 0...$0) : 0
                            }, completionFollowUpDelay: TimeInterval = 3) {
        let factory: StatuslineFactory? = claudeStatuslinePort.map { port in
            { queue, releases, deliver in
                StatuslineReceiver(port: port, queue: queue, releases: releases, deliver: deliver)
            }
        }
        self.init(roots: [.codex: codexRoot, .claude: claudeRoot, .antigravity: antigravityRoot],
                  claudeSettingsURL: claudeSettingsURL, debounceNanoseconds: debounceNanoseconds,
                  discoveryIntervalSeconds: discoveryIntervalSeconds, now: now, cacheDirectory: cacheDirectory,
                  claudeGlobalConfigURL: claudeGlobalConfigURL ?? ClaudeQuotaClient.globalConfigURL,
                  cliRunner: cliRunner, codexHome: codexHome, receiverFactory: factory,
                  drawSpread: drawSpread, completionFollowUpDelay: completionFollowUpDelay)
    }

    init(roots: [AgentSource: URL], claudeSettingsURL: URL?, debounceNanoseconds: UInt64,
         discoveryIntervalSeconds: TimeInterval, now: @escaping @Sendable () -> Date, cacheDirectory: URL?,
         claudeGlobalConfigURL: URL, cliRunner: CLIRunner, codexHome: URL?, receiverFactory: StatuslineFactory?,
         drawSpread: @escaping @Sendable (TimeInterval) -> TimeInterval = { $0 > 0 ? Double.random(in: 0...$0) : 0 },
         completionFollowUpDelay: TimeInterval = 3) {
        scheduler = AgentQuotaScheduler(queue: queue, drawSpread: drawSpread, completionFollowUpDelay: completionFollowUpDelay)
        self.roots = roots
        self.claudeSettingsURL = claudeSettingsURL
        self.cacheDirectory = cacheDirectory
        self.claudeGlobalConfigURL = claudeGlobalConfigURL
        self.cliRunner = cliRunner
        self.codexHome = codexHome
        self.receiverFactory = receiverFactory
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
                for state in tracking.values {
                    state.cache.removeAll()
                    state.readings.invalidateConfig()
                }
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
                        scheduler.disable(source)
                        old.watchers.removeAll()
                        old.releases.notify(queue: queue) { closing.leave() }
                    }
                }
                if tracking[.claude] != nil || tracking[.antigravity] != nil {
                    if receiver == nil {
                        receiver = receiverFactory?(queue, receiverReleases) { [weak self] source, payload in
                            self?.receive(source, payload)
                        }
                    }
                } else if receiver != nil {
                    closing.enter()
                    receiver = nil
                    receiverReleases.notify(queue: queue) { closing.leave() }
                }
                pending?.cancel()
                pending = nil
                if tracking.isEmpty {
                    scheduler.cancelAll()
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
        let date = now()
        let saved = AgentQuotaCache.restore(source, from: cacheDirectory, now: date)
        state.readings.saved = saved.reading
        scheduler.enable(source, lastAttemptAt: saved.attempt, now: date)
        tracking[source] = state
    }

    private func receive(_ source: AgentSource, _ payload: StatuslinePayload) {
        guard let state = tracking[source] else { return }
        let date = now()
        let observed = payload.observedAt ?? date
        guard observed <= date, observed >= (state.readings.report?.observedAt ?? .distantPast),
              source != .antigravity || date.timeIntervalSince(observed) <= 300 else { return }
        state.readings.report = AgentQuotaCache(source, at: observed, quotas: payload.quotas)
        refresh()
    }

    func ingestStatusline(_ request: Data) async {
        guard let (source, payload) = parseStatuslineHTTPRequest(request) else { return }
        await withCheckedContinuation { continuation in
            queue.async { [self] in
                receive(source, payload)
                continuation.resume()
            }
        }
    }

    func nextScheduledDate(for source: AgentSource) -> Date? {
        queue.sync { scheduler.nextScheduledDate(for: source) }
    }

    private func armQuotaTimer() {
        scheduler.arm(now: now(), isRefreshing: { tracking[$0]?.refreshing == true }) { [weak self] in
            Task { [weak self] in await self?.runDueScheduledRefreshes() }
        }
    }

    func runDueScheduledRefreshes() async {
        let due: [(AgentSource, UUID)] = queue.sync {
            // Pick up passive readings that arrived since the last discovery pass.
            refresh()
            let date = now()
            return tracking.compactMap { source, state in
                !state.refreshing && scheduler.isDue(source, at: date) ? (source, state.generation) : nil
            }
        }
        await withTaskGroup(of: Void.self) { group in
            for (source, generation) in due {
                group.addTask { _ = await self.refreshQuota(for: source, scheduled: generation) }
            }
        }
    }

    public func refreshQuota(for source: AgentSource) async -> String? {
        await refreshQuota(for: source, scheduled: nil)
    }

    private func refreshQuota(for source: AgentSource, scheduled: UUID?) async -> String? {
        let generation: UUID? = queue.sync {
            guard let state = tracking[source], !state.refreshing else { return nil }
            if let scheduled, scheduled != state.generation || !scheduler.isDue(source, at: now()) { return nil }
            state.refreshing = true
            armQuotaTimer()
            return state.generation
        }
        guard let generation else { return "来源未启用或正在刷新" }
        let result: Result<AgentQuotaCache, Error>
        do {
            result = .success(try await AgentQuotaCache.fetch(source, runner: cliRunner, codexHome: codexHome,
                                                               claudeConfig: claudeGlobalConfigURL, now: now))
        } catch { result = .failure(error) }
        return queue.sync {
            guard let state = tracking[source], state.generation == generation else { return "该来源已停用" }
            let date = now()
            state.refreshing = false
            scheduler.recordAttempt(for: source, at: date, pace: settings.pace(for: source), isRunning: state.isRunning)
            defer { refresh() }
            do {
                switch result {
                case .success(var reading):
                    reading.triedAt = date
                    try reading.save(to: cacheDirectory)
                    state.readings.saved = reading
                    return nil
                case .failure(let error):
                    try AgentQuotaCache.saveFailure(source, at: date, to: cacheDirectory)
                    return (error as? QuotaError)?.message ?? "额度查询失败，请检查命令和登录状态"
                }
            } catch { return "无法保存额度缓存" }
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
        var statuses: [AgentSource: AgentSourceConnectionStatus] = [:]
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
            state.cache = Dictionary(uniqueKeysWithValues: files.map { file in
                if let cached = state.cache[file.url], cached.file == file { return (file.url, cached) }
                return (file.url, parse(file))
            })
            let record = state.readings.latest(source, logs: state.cache, config: claudeGlobalConfigURL, now: date)
            var quotas = record?.quotas.normalized(date) ?? LogQuotas()
            if source == .antigravity, !quotas.pools.isEmpty { quotas.summarizePools() }
            statuses[source] = connectionStatus(source, root: root, count: files.count,
                                                quotas: quotas, observedAt: record?.observedAt)
            state.isRunning = false
            var completed = false
            for file in files {
                guard var log = state.cache[file.url] else { continue }
                log.quotas = quotas
                let session = log.snapshot(now: date)
                sessions.append(session)
                if session.state == .running { state.isRunning = true }
                if state.initialized, session.state == .completed, let turn = log.completedTurnID,
                   state.history[session.id]?.contains(turn) != true {
                    completed = true
                    flashes.yield(AgentCompletionEvent(source: source, sessionID: session.id,
                                                       projectName: session.projectName, completedAt: date))
                }
                state.history[session.id, default: []].formUnion(log.completedIDs)
            }
            state.initialized = true
            scheduler.update(source, pace: settings.pace(for: source), isRunning: state.isRunning,
                             completed: completed, observedAt: state.readings.passiveObservedAt, now: date)
        }
        armQuotaTimer()
        let sourceStatuses = AgentSource.quotaSupportedSources.map { source in
            statuses[source] ?? .init(source: source, state: .disabled, summary: "未启用")
        }
        publish(sessions, sourceStatuses, date)
    }

    private func claudeStatuslineConfigured() -> Bool {
        guard let url = claudeSettingsURL, let data = boundedData(url, limit: 256 * 1024),
              let text = String(data: data, encoding: .utf8) else { return false }
        return text.contains("43821") || text.contains("/usage/claude")
    }

    private func connectionStatus(_ source: AgentSource, root: URL, count: Int,
                                  quotas: LogQuotas, observedAt: Date?) -> AgentSourceConnectionStatus {
        var directory: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: root.path, isDirectory: &directory) && directory.boolValue
        let listening = source != .codex && receiver != nil
        let configured = source == .claude && claudeStatuslineConfigured()
        let quota = quotas.primary
        let state: AgentConnectionState
        let summary: String
        if let quota {
            state = .connected
            summary = "已连接 · \(Int(quota.usedPercent.rounded()))%"
        } else if !exists {
            state = .missingData
            let name = source == .claude ? "Claude" : source.displayName
            summary = "未检测到 \(name) 目录"
        } else if count == 0 && !listening {
            state = .waitingSession
            summary = source == .codex ? "已就绪 · 暂无近期会话" : "已就绪 · 暂无会话"
        } else {
            state = .waitingQuota
            summary = source == .claude ? (configured ? "等待额度上报" : "未配置额度上报") : "已连日志 · 待读取额度"
        }
        return .init(source: source, state: state, summary: summary, activeSessionCount: count,
                     latestQuotaPercent: quota?.usedPercent, latestQuotaLabel: quota?.kind.displayLabel,
                     lastUpdatedAt: observedAt,
                     statuslineListening: listening, statuslineConfigured: configured,
                     fiveHourQuota: quotas.five, weeklyQuota: quotas.week, quotaPools: quotas.pools)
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
        let available = sourceStatuses.filter { $0.latestQuotaPercent != nil }
        let fallback = available.first { $0.source.rawValue == preferred } ?? available.max {
            ($0.lastUpdatedAt ?? .distantPast) < ($1.lastUpdatedAt ?? .distantPast)
        }
        let percent = quota?.usedPercent ?? fallback?.latestQuotaPercent
        let label = quota?.kind.displayLabel ?? fallback?.latestQuotaLabel
        guard latest.sourceStatuses != sourceStatuses || latest.sessions != sessions ||
              latest.primarySessionID != primary?.id ||
              latest.displayedQuotaPercent != percent ||
              latest.displayedQuotaLabel != label ||
              latest.displayedContextPercent != primary?.contextUsedPercent else { return }
        emit(AgentMonitorSnapshot(sessions: sessions, sourceStatuses: sourceStatuses,
                                  primarySessionID: primary?.id,
                                  displayedQuotaPercent: percent,
                                  displayedQuotaLabel: label,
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
                             timerActive: discovery != nil || pending != nil || scheduler.isTimerActive,
                             quotaTimerActive: scheduler.isTimerActive, listening: receiver != nil, snapshot: latest)
        }
    }

    deinit {
        discovery?.cancel()
        pending?.cancel()
        snapshots.finish()
        flashes.finish()
    }
}
