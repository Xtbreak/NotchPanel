import Foundation
import NotchPanelCore

enum CodexLogAdapter {
    static func discover(_ root: URL, now: Date) -> LogDiscovery {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let days = (0...9).compactMap { offset -> URL? in
            guard let date = calendar.date(byAdding: .day, value: -offset, to: now) else { return nil }
            let c = calendar.dateComponents([.year, .month, .day], from: date)
            guard let y = c.year, let m = c.month, let d = c.day else { return nil }
            return root.appendingPathComponent(String(format: "%04d/%02d/%02d", y, m, d))
        }
        let files = days.flatMap { children($0) }.filter { $0.lastPathComponent.hasPrefix("rollout-") }
        return LogDiscovery(directories: [root] + days, candidates: files)
    }

    static func parse(_ file: LogFile, previous: ParsedLog? = nil) -> ParsedLog {
        let log = file.read(source: .codex, project: "Codex", previous: previous) { log, row in
            guard let payload = row["payload"] as? LogObject else { return }
            switch row["type"] as? String {
            case "session_meta", "turn_context":
                log.setProject(payload["cwd"])
                if let model = payload["model"] as? String { log.model = model }
            case "event_msg":
                switch payload["type"] as? String {
                case "task_started":
                    log.state = .running
                    log.turnID = payload["turn_id"] as? String
                    if let n = payload["model_context_window"] as? Int, n > 0 { log.window = n }
                case "task_complete": log.complete(payload["turn_id"] as? String)
                case "turn_aborted": log.state = .idle
                case "error": log.state = .error
                case "token_count":
                    if let info = payload["info"] as? LogObject {
                        if let n = info["model_context_window"] as? Int, n > 0 { log.window = n }
                        if let usage = info["last_token_usage"] as? LogObject {
                            log.used = usage["total_tokens"] as? Int ?? tokenSum(usage, "input_tokens", "output_tokens")
                        }
                    }
                    if let limits = payload["rate_limits"] as? LogObject {
                        let quotas = windows(limits)
                        if !quotas.isEmpty {
                            if let five = quotas.five { log.quotas.five = five }
                            if let week = quotas.week { log.quotas.week = week }
                            log.quotaObservedAt = quotaDate(row["timestamp"]) ?? file.modified
                        }
                    }
                default: break
                }
            default: break
            }
        }
        return log
    }

    static func windows(_ limits: LogObject) -> LogQuotas {
        var quotas = LogQuotas()
        for key in ["primary", "secondary"] {
            guard let entry = limits[key] as? LogObject else { continue }
            let kind: QuotaWindowKind
            if let value = entry["window_minutes"] ?? entry["windowDurationMins"], !(value is NSNull) {
                guard let minutes = quotaNumber(value) else { continue }
                if minutes <= 360 { kind = .fiveHour }
                else if minutes >= 1440 { kind = .weekly }
                else { continue }
            } else {
                kind = key == "primary" ? .fiveHour : .weekly
            }
            guard let window = quotaWindow(entry, kind: kind) else { continue }
            if kind == .fiveHour { quotas.five = window } else { quotas.week = window }
        }
        return quotas
    }
}
