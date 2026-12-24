import Foundation

/// 与 Agent HUD `pace.rs` 对齐的刷新频率档位：15s–1h 或仅手动。
public enum QuotaRefreshInterval: String, CaseIterable, Identifiable, Codable, Sendable, Equatable {
    case seconds15 = "15s"
    case seconds30 = "30s"
    case minutes1 = "1m"
    case minutes3 = "3m"
    case minutes5 = "5m"
    case minutes15 = "15m"
    case minutes30 = "30m"
    case hour1 = "1h"
    case manual = "manual"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .seconds15: return "15 秒"
        case .seconds30: return "30 秒"
        case .minutes1: return "1 分钟"
        case .minutes3: return "3 分钟"
        case .minutes5: return "5 分钟"
        case .minutes15: return "15 分钟"
        case .minutes30: return "30 分钟"
        case .hour1: return "1 小时"
        case .manual: return "仅手动"
        }
    }

    public var intervalSeconds: TimeInterval? {
        switch self {
        case .seconds15: return 15
        case .seconds30: return 30
        case .minutes1: return 60
        case .minutes3: return 180
        case .minutes5: return 300
        case .minutes15: return 900
        case .minutes30: return 1_800
        case .hour1: return 3_600
        case .manual: return nil
        }
    }

    /// 只向后随机延后的最大抖动秒数（步长越大占比越小，对齐 Agent HUD STEPS 表）
    public var maxSpreadSeconds: TimeInterval {
        switch self {
        case .seconds15: return 5
        case .seconds30: return 10
        case .minutes1: return 20
        case .minutes3: return 60
        case .minutes5: return 90
        case .minutes15: return 180
        case .minutes30: return 240
        case .hour1: return 300
        case .manual: return 0
        }
    }
}

/// 单个额度来源的轮询节拍配置：基础步长 + 随机延后抖动开关。
public struct QuotaRefreshPace: Codable, Sendable, Equatable {
    public var every: QuotaRefreshInterval
    public var spread: Bool

    public init(every: QuotaRefreshInterval, spread: Bool = true) {
        self.every = every
        self.spread = spread
    }

    public var intervalSeconds: TimeInterval? { every.intervalSeconds }

    public var maxSpreadSeconds: TimeInterval {
        spread ? every.maxSpreadSeconds : 0
    }

    /// 对话运行中缩至步长的 2/3（对应 Agent HUD Pace::running）
    public var runningIntervalSeconds: TimeInterval? {
        intervalSeconds.map { $0 * 2.0 / 3.0 }
    }

    /// 两次自动查询的最小冷却间距：步长的 1/3，仅手动时保持 60s（对应 Agent HUD Pace::spacing）
    public var spacingSeconds: TimeInterval {
        intervalSeconds.map { $0 / 3.0 } ?? 60
    }

    /// 与 Agent HUD `pace::default` 一致的默认安全档位：
    /// Codex / Claude Code 默认 3 分钟 + 随机抖动；Antigravity 默认仅手动。
    public static func defaultPace(for source: AgentSource) -> QuotaRefreshPace {
        switch source {
        case .codex, .claude:
            return QuotaRefreshPace(every: .minutes3, spread: true)
        case .antigravity:
            return QuotaRefreshPace(every: .manual, spread: true)
        }
    }
}
