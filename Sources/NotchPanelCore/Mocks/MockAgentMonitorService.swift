import Foundation

public actor MockAgentMonitorService: AgentMonitorServiceProtocol {
    private let snapCont: AsyncStream<AgentMonitorSnapshot>.Continuation
    private let flashCont: AsyncStream<AgentCompletionEvent>.Continuation
    public nonisolated let snapshotStream: AsyncStream<AgentMonitorSnapshot>
    public nonisolated let completionFlashStream: AsyncStream<AgentCompletionEvent>

    private var settings = AgentMonitorSettings()
    private var codexQuotaPercent: Double = 42
    private var claudeQuotaPercent: Double = 35

    public init() {
        var sc: AsyncStream<AgentMonitorSnapshot>.Continuation!
        self.snapshotStream = AsyncStream { sc = $0 }
        self.snapCont = sc

        var fc: AsyncStream<AgentCompletionEvent>.Continuation!
        self.completionFlashStream = AsyncStream { fc = $0 }
        self.flashCont = fc
    }

    public func start() async {
        publishSnapshot()
    }

    public func stop() async {
        snapCont.yield(.empty)
    }

    public func refreshNow() async {
        publishSnapshot()
    }

    public func updateSettings(_ settings: AgentMonitorSettings) async {
        self.settings = settings
        publishSnapshot()
    }

    public func updateSimulatedMetrics(quota: Double, context: Double) {
        self.codexQuotaPercent = min(max(quota, 0), 100)
        self.claudeQuotaPercent = min(max(context, 0), 100)
        publishSnapshot()
    }

    public func triggerCompletion(source: AgentSource) {
        guard settings.isSourceEnabled(source) else { return }
        flashCont.yield(
            AgentCompletionEvent(
                source: source,
                sessionID: "mock-\(source.rawValue)",
                projectName: "NotchPanel"
            )
        )
    }

    private func publishSnapshot() {
        guard settings.enabled else {
            let disabledStatuses = AgentSource.quotaSupportedSources.map {
                AgentSourceConnectionStatus(source: $0, state: .disabled, summary: "未启用")
            }
            snapCont.yield(AgentMonitorSnapshot(sessions: [], sourceStatuses: disabledStatuses, updatedAt: Date()))
            return
        }
        let now = Date()
        var sessions: [AgentSessionSnapshot] = []
        var statuses: [AgentSourceConnectionStatus] = []

        if settings.codexEnabled {
            let fiveHour = QuotaWindow(kind: .fiveHour, usedPercent: codexQuotaPercent, resetsAt: now.addingTimeInterval(7200))
            let weekly = QuotaWindow(kind: .weekly, usedPercent: min(100, codexQuotaPercent * 0.72), resetsAt: now.addingTimeInterval(259_200))
            let session = AgentSessionSnapshot(
                id: "mock-codex",
                source: .codex,
                projectName: "NotchPanel",
                modelName: "gpt-6.3-astra",
                state: .running,
                contextUsedPercent: 48,
                contextUsedTokens: 122_880,
                contextWindowTokens: 256_000,
                fiveHourQuota: fiveHour,
                weeklyQuota: weekly,
                updatedAt: now
            )
            sessions.append(session)
            let primary = session.primaryQuota
            statuses.append(
                AgentSourceConnectionStatus(
                    source: .codex,
                    state: .connected,
                    summary: "已连接 · \(Int((primary?.usedPercent ?? 0).rounded()))%",
                    activeSessionCount: 1,
                    latestQuotaPercent: primary?.usedPercent,
                    latestQuotaLabel: primary?.kind.displayLabel,
                    lastUpdatedAt: now
                )
            )
        } else {
            statuses.append(AgentSourceConnectionStatus(source: .codex, state: .disabled, summary: "未启用"))
        }

        if settings.claudeEnabled {
            let fiveHour = QuotaWindow(kind: .fiveHour, usedPercent: min(100, claudeQuotaPercent * 0.8), resetsAt: now.addingTimeInterval(5400))
            let weekly = QuotaWindow(kind: .weekly, usedPercent: claudeQuotaPercent, resetsAt: now.addingTimeInterval(345_600))
            let session = AgentSessionSnapshot(
                id: "mock-claude",
                source: .claude,
                projectName: "TO-DO-Panel",
                modelName: "claude-sonnet-4",
                state: .idle,
                contextUsedPercent: 32,
                contextUsedTokens: 64_000,
                contextWindowTokens: 200_000,
                fiveHourQuota: fiveHour,
                weeklyQuota: weekly,
                updatedAt: now.addingTimeInterval(-180)
            )
            sessions.append(session)
            let primary = session.primaryQuota
            statuses.append(
                AgentSourceConnectionStatus(
                    source: .claude,
                    state: .connected,
                    summary: "已连接 · \(Int((primary?.usedPercent ?? 0).rounded()))%",
                    activeSessionCount: 1,
                    latestQuotaPercent: primary?.usedPercent,
                    latestQuotaLabel: primary?.kind.displayLabel,
                    lastUpdatedAt: now.addingTimeInterval(-180),
                    statuslineListening: true,
                    statuslineConfigured: true
                )
            )
        } else {
            statuses.append(AgentSourceConnectionStatus(source: .claude, state: .disabled, summary: "未启用"))
        }

        let preferred: AgentSessionSnapshot? = {
            switch settings.barDisplayPreference {
            case .autoLatest: return sessions.max(by: { $0.updatedAt < $1.updatedAt })
            case .codex: return sessions.first(where: { $0.source == .codex }) ?? sessions.first
            case .claude: return sessions.first(where: { $0.source == .claude }) ?? sessions.first
            case .antigravity: return sessions.first(where: { $0.source == .antigravity }) ?? sessions.first
            }
        }()

        let quotaOwner = preferred?.primaryQuota != nil
            ? preferred
            : sessions.first(where: { $0.primaryQuota != nil })

        snapCont.yield(
            AgentMonitorSnapshot(
                sessions: sessions,
                sourceStatuses: statuses,
                primarySessionID: preferred?.id,
                displayedQuotaPercent: quotaOwner?.primaryQuota?.usedPercent,
                displayedQuotaLabel: quotaOwner?.primaryQuota?.kind.displayLabel,
                displayedContextPercent: preferred?.contextUsedPercent,
                updatedAt: now
            )
        )
    }
}
