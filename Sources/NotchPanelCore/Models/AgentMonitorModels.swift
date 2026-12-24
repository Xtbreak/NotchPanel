import Foundation

public enum AgentSource: String, CaseIterable, Identifiable, Codable, Sendable, Hashable {
    case codex
    case claude
    case antigravity

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .codex: return "Codex"
        case .claude: return "Claude Code"
        case .antigravity: return "Antigravity"
        }
    }

    public var shortTag: String {
        switch self {
        case .codex: return "CDX"
        case .claude: return "CLD"
        case .antigravity: return "AGY"
        }
    }

    public static let quotaSupportedSources: [AgentSource] = [.codex, .claude, .antigravity]

    public var supportsLocalQuota: Bool {
        true
    }
}

public enum AgentConnectionState: String, Codable, Sendable, Equatable {
    case disabled
    case connected
    case waitingQuota
    case waitingSession
    case missingData

    public var displayLabel: String {
        switch self {
        case .disabled: return "未启用"
        case .connected: return "已连接"
        case .waitingQuota: return "待同步额度"
        case .waitingSession: return "已就绪"
        case .missingData: return "未检测到"
        }
    }
}

public struct AgentSourceConnectionStatus: Identifiable, Codable, Sendable, Equatable {
    public var id: String { source.rawValue }
    public let source: AgentSource
    public let state: AgentConnectionState
    public let summary: String
    public let activeSessionCount: Int
    public let latestQuotaPercent: Double?
    public let latestQuotaLabel: String?
    public let lastUpdatedAt: Date?
    public let statuslineListening: Bool
    public let statuslineConfigured: Bool
    public let fiveHourQuota: QuotaWindow?
    public let weeklyQuota: QuotaWindow?
    public let quotaPools: [NamedQuotaWindow]

    public init(
        source: AgentSource,
        state: AgentConnectionState,
        summary: String,
        activeSessionCount: Int = 0,
        latestQuotaPercent: Double? = nil,
        latestQuotaLabel: String? = nil,
        lastUpdatedAt: Date? = nil,
        statuslineListening: Bool = false,
        statuslineConfigured: Bool = false,
        fiveHourQuota: QuotaWindow? = nil,
        weeklyQuota: QuotaWindow? = nil,
        quotaPools: [NamedQuotaWindow] = []
    ) {
        self.source = source
        self.state = state
        self.summary = summary
        self.activeSessionCount = activeSessionCount
        self.latestQuotaPercent = latestQuotaPercent.map { min(max($0, 0), 100) }
        self.latestQuotaLabel = latestQuotaLabel
        self.lastUpdatedAt = lastUpdatedAt
        self.statuslineListening = statuslineListening
        self.statuslineConfigured = statuslineConfigured
        self.fiveHourQuota = fiveHourQuota
        self.weeklyQuota = weeklyQuota
        self.quotaPools = quotaPools
    }
}

public enum AgentQuotaTier: String, Codable, Sendable, Equatable {
    case full
    case sufficient
    case moderate
    case low

    public var displayLabel: String {
        switch self {
        case .full: return "充裕"
        case .sufficient: return "充足"
        case .moderate: return "一般"
        case .low: return "不足"
        }
    }

    public static func from(remainingPercent: Double) -> AgentQuotaTier {
        let clamped = min(max(remainingPercent, 0), 100)
        if clamped < 20 { return .low }
        if clamped < 50 { return .moderate }
        if clamped < 75 { return .sufficient }
        return .full
    }

    public static func from(usedPercent: Double) -> AgentQuotaTier {
        from(remainingPercent: 100 - usedPercent)
    }
}

public enum AgentBarSlotPosition: String, Codable, Sendable, Equatable {
    case single
    case left
    case right

    public var shortLabel: String {
        switch self {
        case .single: return "单环"
        case .left: return "外环"
        case .right: return "内环"
        }
    }

    public var compactTag: String {
        switch self {
        case .single: return "环"
        case .left: return "外"
        case .right: return "内"
        }
    }
}

public struct AgentQuotaBarSlot: Identifiable, Sendable, Equatable {
    public var id: String { "\(position.rawValue)-\(source.rawValue)" }
    public let position: AgentBarSlotPosition
    public let source: AgentSource
    public let usedPercent: Double?
    public let quotaLabel: String?
    public let connectionState: AgentConnectionState

    public var remainingPercent: Double? {
        usedPercent.map { min(max(100 - $0, 0), 100) }
    }

    public init(
        position: AgentBarSlotPosition,
        source: AgentSource,
        usedPercent: Double?,
        quotaLabel: String?,
        connectionState: AgentConnectionState
    ) {
        self.position = position
        self.source = source
        self.usedPercent = usedPercent.map { min(max($0, 0), 100) }
        self.quotaLabel = quotaLabel
        self.connectionState = connectionState
    }
}

public enum AgentSessionState: String, Codable, Sendable, Equatable {
    case idle
    case running
    case completed
    case error

    public var displayLabel: String {
        switch self {
        case .idle: return "空闲"
        case .running: return "运行中"
        case .completed: return "已完成"
        case .error: return "异常"
        }
    }
}

public enum QuotaWindowKind: String, Codable, Sendable, Equatable {
    case fiveHour
    case weekly

    public var displayLabel: String {
        switch self {
        case .fiveHour: return "5小时额度"
        case .weekly: return "周额度"
        }
    }
}

public struct QuotaWindow: Codable, Sendable, Equatable {
    public let kind: QuotaWindowKind
    public let usedPercent: Double
    public let resetsAt: Date?

    public init(kind: QuotaWindowKind, usedPercent: Double, resetsAt: Date? = nil) {
        self.kind = kind
        self.usedPercent = min(max(usedPercent, 0), 100)
        self.resetsAt = resetsAt
    }

    public var remainingPercent: Double {
        min(max(100 - usedPercent, 0), 100)
    }
}

public struct NamedQuotaWindow: Identifiable, Codable, Sendable, Equatable {
    public let id: String
    public let label: String
    public let kind: QuotaWindowKind
    public let usedPercent: Double
    public let resetsAt: Date?

    public init(
        id: String,
        label: String,
        kind: QuotaWindowKind,
        usedPercent: Double,
        resetsAt: Date? = nil
    ) {
        self.id = id
        self.label = label
        self.kind = kind
        self.usedPercent = min(max(usedPercent, 0), 100)
        self.resetsAt = resetsAt
    }

    public var remainingPercent: Double {
        min(max(100 - usedPercent, 0), 100)
    }
}

public struct AgentSessionSnapshot: Identifiable, Codable, Sendable, Equatable {
    public let id: String
    public let source: AgentSource
    public let projectName: String
    public let modelName: String
    public let state: AgentSessionState
    public let contextUsedPercent: Double?
    public let contextUsedTokens: Int?
    public let contextWindowTokens: Int?
    public let fiveHourQuota: QuotaWindow?
    public let weeklyQuota: QuotaWindow?
    public let updatedAt: Date

    public init(
        id: String,
        source: AgentSource,
        projectName: String,
        modelName: String,
        state: AgentSessionState,
        contextUsedPercent: Double? = nil,
        contextUsedTokens: Int? = nil,
        contextWindowTokens: Int? = nil,
        fiveHourQuota: QuotaWindow? = nil,
        weeklyQuota: QuotaWindow? = nil,
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.source = source
        self.projectName = projectName
        self.modelName = modelName
        self.state = state
        self.contextUsedPercent = contextUsedPercent.map { min(max($0, 0), 100) }
        self.contextUsedTokens = contextUsedTokens
        self.contextWindowTokens = contextWindowTokens
        self.fiveHourQuota = fiveHourQuota
        self.weeklyQuota = weeklyQuota
        self.updatedAt = updatedAt
    }

    public var primaryQuota: QuotaWindow? {
        if let weekly = weeklyQuota, let five = fiveHourQuota {
            return weekly.usedPercent >= five.usedPercent ? weekly : five
        }
        return fiveHourQuota ?? weeklyQuota
    }
}

public struct AgentMonitorSnapshot: Codable, Sendable, Equatable {
    public let sessions: [AgentSessionSnapshot]
    public let sourceStatuses: [AgentSourceConnectionStatus]
    public let primarySessionID: String?
    public let displayedQuotaPercent: Double?
    public let displayedQuotaLabel: String?
    public let displayedContextPercent: Double?
    public let updatedAt: Date

    public init(
        sessions: [AgentSessionSnapshot] = [],
        sourceStatuses: [AgentSourceConnectionStatus] = [],
        primarySessionID: String? = nil,
        displayedQuotaPercent: Double? = nil,
        displayedQuotaLabel: String? = nil,
        displayedContextPercent: Double? = nil,
        updatedAt: Date = Date()
    ) {
        self.sessions = sessions
        self.sourceStatuses = sourceStatuses
        self.primarySessionID = primarySessionID
        self.displayedQuotaPercent = displayedQuotaPercent.map { min(max($0, 0), 100) }
        self.displayedQuotaLabel = displayedQuotaLabel
        self.displayedContextPercent = displayedContextPercent.map { min(max($0, 0), 100) }
        self.updatedAt = updatedAt
    }

    public static let empty = AgentMonitorSnapshot()

    public func status(for source: AgentSource) -> AgentSourceConnectionStatus? {
        sourceStatuses.first(where: { $0.source == source })
    }

    public func latestQuota(for source: AgentSource) -> (percent: Double, label: String?)? {
        if let status = status(for: source), let percent = status.latestQuotaPercent {
            return (percent, status.latestQuotaLabel)
        }
        let matching = sessions
            .filter { $0.source == source }
            .sorted { $0.updatedAt > $1.updatedAt }
        if let quota = matching.compactMap(\.primaryQuota).first {
            return (quota.usedPercent, quota.kind.displayLabel)
        }
        return nil
    }

    public func resolvedQuotaBarSlots(using settings: AgentMonitorSettings) -> [AgentQuotaBarSlot] {
        guard settings.enabled else { return [] }
        let enabled = settings.enabledQuotaSources
        guard !enabled.isEmpty else { return [] }

        func makeSlot(_ position: AgentBarSlotPosition, _ source: AgentSource) -> AgentQuotaBarSlot {
            let quota = latestQuota(for: source)
            let conn = status(for: source)?.state ?? (quota != nil ? .connected : .waitingSession)
            return AgentQuotaBarSlot(
                position: position,
                source: source,
                usedPercent: quota?.percent,
                quotaLabel: quota?.label,
                connectionState: conn
            )
        }

        if enabled.count == 1 {
            return [makeSlot(.single, enabled[0])]
        }

        if settings.showDualBars {
            let left = enabled.contains(settings.leftBarSource) ? settings.leftBarSource : enabled[0]
            let right = (enabled.contains(settings.rightBarSource) && settings.rightBarSource != left)
                ? settings.rightBarSource
                : (enabled.first(where: { $0 != left }) ?? enabled[1])
            return [makeSlot(.left, left), makeSlot(.right, right)]
        }

        let chosen: AgentSource = {
            switch settings.barDisplayPreference {
            case .codex where enabled.contains(.codex):
                return .codex
            case .claude where enabled.contains(.claude):
                return .claude
            case .antigravity where enabled.contains(.antigravity):
                return .antigravity
            default:
                let latestWithQuota = sessions
                    .filter { enabled.contains($0.source) && $0.primaryQuota != nil }
                    .max(by: { $0.updatedAt < $1.updatedAt })?.source
                if let latestWithQuota { return latestWithQuota }
                let latestStatusQuota = sourceStatuses
                    .filter { enabled.contains($0.source) && $0.latestQuotaPercent != nil }
                    .max(by: { ($0.lastUpdatedAt ?? .distantPast) < ($1.lastUpdatedAt ?? .distantPast) })?.source
                if let latestStatusQuota { return latestStatusQuota }
                let latestAny = sessions
                    .filter { enabled.contains($0.source) }
                    .max(by: { $0.updatedAt < $1.updatedAt })?.source
                return latestAny ?? enabled[0]
            }
        }()
        return [makeSlot(.single, chosen)]
    }
}

public struct AgentCompletionEvent: Identifiable, Codable, Sendable, Equatable {
    public let id: UUID
    public let source: AgentSource
    public let sessionID: String
    public let projectName: String
    public let completedAt: Date

    public init(
        id: UUID = UUID(),
        source: AgentSource,
        sessionID: String,
        projectName: String,
        completedAt: Date = Date()
    ) {
        self.id = id
        self.source = source
        self.sessionID = sessionID
        self.projectName = projectName
        self.completedAt = completedAt
    }
}
