import Foundation
import NotchPanelCore

enum AntigravityLogAdapter {
    static func discover(_ root: URL) -> LogDiscovery {
        let logs = children(root, directories: true).map {
            $0.appendingPathComponent(".system_generated/logs")
        }
        return LogDiscovery(directories: [root], candidates: logs.map { $0.appendingPathComponent("transcript.jsonl") })
    }

    static func parse(_ file: LogFile, previous: ParsedLog? = nil) -> ParsedLog {
        let conversation = file.url.deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().lastPathComponent
        var log = file.read(source: .antigravity, project: "Antigravity · " + conversation.prefix(8), previous: previous) { log, row in
            switch row["type"] as? String {
            case "USER_INPUT", "GENERIC": log.state = .running
            case "PLANNER_RESPONSE":
                if let model = row["model"] as? String { log.model = model }
                let tokens = tokenSum(row["tokens"] as? LogObject ?? row, "input_tokens", "cache_read_tokens", "output_tokens")
                if tokens > 0 { log.used = tokens }
                if let calls = row["tool_calls"] as? [Any], !calls.isEmpty {
                    log.state = .running
                } else {
                    switch row["status"] as? String {
                    case "DONE":
                        log.complete((row["step_index"] as? Int).map { "step_\($0)" })
                    case "ERROR", "FAILED": log.state = .error
                    default: log.state = .running
                    }
                }
            default: break
            }
        }
        log.estimateWindow()
        return log
    }
}
