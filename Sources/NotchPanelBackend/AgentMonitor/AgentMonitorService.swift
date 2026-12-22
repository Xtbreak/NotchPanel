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

    public convenience init() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        self.init(codexRoot: home.appendingPathComponent(".codex/sessions"),
                  claudeRoot: home.appendingPathComponent(".claude/projects"),
                  antigravityRoot: home.appendingPathComponent(".gemini/antigravity/brain"))
    }

    public init(codexRoot: URL, claudeRoot: URL, antigravityRoot: URL,
                claudeStatuslinePort: UInt16? = 43821, debounceNanoseconds: UInt64 = 150_000_000,
                discoveryIntervalSeconds: TimeInterval = 15, now: @escaping @Sendable () -> Date = { Date() }) {
        roots = [.codex: codexRoot, .claude: claudeRoot, .antigravity: antigravityRoot]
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
                    if !started || !self.settings.enabled || !latest.sessions.isEmpty {
                        latest = .empty
                        snapshots.yield(.empty)
                    }
                } else {
                    startTimer()
                    refresh()
                }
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
        let date = now()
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
                if source == .claude { log.quotas = normalizeStatuslineQuota(state.report, now: date) }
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
        publish(sessions, date)
    }

    private func publish(_ input: [AgentSessionSnapshot], _ date: Date) {
        let sessions = input.sorted {
            if ($0.state == .running) != ($1.state == .running) { return $0.state == .running }
            return $0.updatedAt == $1.updatedAt ? $0.id < $1.id : $0.updatedAt > $1.updatedAt
        }
        let preferred = settings.barDisplayPreference.rawValue
        let primary = sessions.first { $0.source.rawValue == preferred } ?? sessions.first
        let quota = primary?.primaryQuota ?? sessions.lazy.compactMap(\.primaryQuota).first
        guard latest.sessions != sessions || latest.primarySessionID != primary?.id ||
              latest.displayedQuotaPercent != quota?.usedPercent ||
              latest.displayedQuotaLabel != quota?.kind.displayLabel ||
              latest.displayedContextPercent != primary?.contextUsedPercent else { return }
        latest = AgentMonitorSnapshot(sessions: sessions, primarySessionID: primary?.id,
                                      displayedQuotaPercent: quota?.usedPercent,
                                      displayedQuotaLabel: quota?.kind.displayLabel,
                                      displayedContextPercent: primary?.contextUsedPercent, updatedAt: date)
        snapshots.yield(latest)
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
