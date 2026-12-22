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
    public let primarySessionID: String?
    public let displayedQuotaPercent: Double?
    public let displayedQuotaLabel: String?
    public let displayedContextPercent: Double?
    public let updatedAt: Date

    public init(
        sessions: [AgentSessionSnapshot] = [],
        primarySessionID: String? = nil,
        displayedQuotaPercent: Double? = nil,
        displayedQuotaLabel: String? = nil,
        displayedContextPercent: Double? = nil,
        updatedAt: Date = Date()
    ) {
        self.sessions = sessions
        self.primarySessionID = primarySessionID
        self.displayedQuotaPercent = displayedQuotaPercent.map { min(max($0, 0), 100) }
        self.displayedQuotaLabel = displayedQuotaLabel
        self.displayedContextPercent = displayedContextPercent.map { min(max($0, 0), 100) }
        self.updatedAt = updatedAt
    }

    public static let empty = AgentMonitorSnapshot()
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
