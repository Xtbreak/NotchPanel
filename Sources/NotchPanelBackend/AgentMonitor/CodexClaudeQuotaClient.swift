import Foundation
import NotchPanelCore

enum CodexQuotaClient {
    static func refresh(_ runner: CLIRunner, home: URL?) async throws -> LogQuotas {
        let initialize = #"{"id":1,"method":"initialize","params":{"clientInfo":{"name":"notchpanel","title":"NotchPanel","version":"1.0.0"}}}"#
        let data = try await runner.run(.init(name: "codex", arguments: ["app-server", "--listen", "stdio://"],
                                              timeout: 30, environment: home.map { ["CODEX_HOME": $0.path] } ?? [:],
                                              stdin: initialize, output: .codex))
        return try parse(data)
    }

    // Called for each stdout line. Ignore notifications and out-of-order responses.
    static func handle(_ row: LogObject, initialized: inout Bool, send: (String) throws -> Void) throws -> Bool {
        guard quotaNumber(row["id"]) == (initialized ? 2 : 1) else { return false }
        guard row["result"] is LogObject else { throw QuotaError("Codex 额度查询失败，请检查登录状态") }
        if initialized { return true }
        try send(#"{"method":"initialized"}"#)
        try send(#"{"id":2,"method":"account/rateLimits/read"}"#)
        initialized = true
        return false
    }

    static func parse(_ data: Data) throws -> LogQuotas {
        guard let row = quotaObject(data), quotaNumber(row["id"]) == 2,
              let result = row["result"] as? LogObject else { throw QuotaError.invalid }
        let byID = result["rateLimitsByLimitId"] as? [String: LogObject] ?? [:]
        let keys = byID.keys.sorted { lhs, rhs in
            if lhs == "codex" || rhs == "codex" { return lhs == "codex" && rhs != "codex" }
            return lhs < rhs
        }
        var quotas = CodexLogAdapter.windows(byID["codex"] ?? [:])
        if quotas.isEmpty, let single = result["rateLimits"] as? LogObject {
            quotas = CodexLogAdapter.windows(single)
        }
        if keys.contains(where: { $0 != "codex" }) {
            for key in keys {
                guard let entry = byID[key] else { continue }
                let label = entry["limitName"] as? String ?? (key == "codex" ? "Codex" : key)
                let windows = CodexLogAdapter.windows(entry)
                for window in [windows.five, windows.week].compactMap({ $0 }) {
                    let suffix = window.kind == .fiveHour ? "5小时" : "周额度"
                    quotas.pools.append(window.named("\(key)-\(window.kind.rawValue)", label: "\(label) · \(suffix)"))
                }
            }
        }
        guard !quotas.isEmpty else { throw QuotaError.invalid }
        return quotas
    }
}

enum ClaudeQuotaClient {
    static var globalConfigURL: URL {
        let dir = ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"].flatMap {
            $0.isEmpty ? nil : URL(fileURLWithPath: $0)
        }
        return (dir ?? FileManager.default.homeDirectoryForCurrentUser).appendingPathComponent(".claude.json")
    }

    static func cached(_ url: URL, now: Date) -> AgentQuotaCache? {
        guard let data = boundedData(url), let config = quotaObject(data),
              let oauth = config["oauthAccount"] as? LogObject, let uuid = oauth["accountUuid"] as? String,
              !uuid.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let usage = config["cachedUsageUtilization"] as? LogObject, usage["accountUuid"] as? String == uuid,
              let ms = quotaNumber(usage["fetchedAtMs"]), ms > 0,
              let limits = usage["utilization"] as? LogObject else { return nil }
        let value = AgentQuotaCache(.claude, at: Date(timeIntervalSince1970: ms / 1000), quotas: windows(limits))
        return value.isValid(at: now) ? value : nil
    }

    static func refresh(_ runner: CLIRunner, config: URL, now: @Sendable () -> Date) async throws -> AgentQuotaCache {
        let date = now()
        if let value = cached(config, now: date), date.timeIntervalSince(value.observedAt) <= 60 { return value }
        let input = #"{"type":"control_request","request_id":"notchpanel-usage","request":{"subtype":"get_usage","skip_behaviors":true}}"#
        let args = ["-p", "--input-format", "stream-json", "--output-format", "stream-json", "--verbose",
                    "--settings", #"{"disableAllHooks":true}"#]
        let data = try await runner.run(.init(name: "claude", arguments: args, timeout: 40,
                                              environment: ["CLAUDE_CODE_ENTRYPOINT": "notchpanel"],
                                              stdin: input, output: .claude))
        guard let row = quotaObject(data), isResponse(row), let response = row["response"] as? LogObject else {
            throw QuotaError.invalid
        }
        if response["subtype"] as? String == "error" { throw QuotaError.reported(response["error"]) }
        guard let result = response["response"] as? LogObject else { throw QuotaError.invalid }
        guard quotaBoolean(result["rate_limits_available"]) == true else {
            let auth = try await runner.run(.init(name: "claude", arguments: ["auth", "status", "--json"], timeout: 10))
            guard let loggedIn = quotaBoolean(quotaObject(auth)?["loggedIn"]) else { throw QuotaError.invalid }
            throw QuotaError(loggedIn ? "Claude 使用 API Key 登录，无订阅额度" : "Claude 未登录")
        }
        guard var limits = result["rate_limits"] as? LogObject else { throw QuotaError.invalid }
        if limits["limits"] == nil { limits["limits"] = result["limits"] }
        let quotas = windows(limits)
        guard !quotas.isEmpty else { throw QuotaError.invalid }
        return AgentQuotaCache(.claude, at: now(), quotas: quotas)
    }

    static func isResponse(_ row: LogObject) -> Bool {
        guard row["type"] as? String == "control_response", let response = row["response"] as? LogObject else {
            return false
        }
        let id = response["request_id"] as? String ?? row["request_id"] as? String
        return id == nil || id == "notchpanel-usage"
    }

    static func windows(_ limits: LogObject) -> LogQuotas {
        func read(_ key: String, _ kind: QuotaWindowKind) -> QuotaWindow? {
            (limits[key] as? LogObject).flatMap { quotaWindow($0, kind: kind) }
        }
        var result = LogQuotas(five: read("five_hour", .fiveHour), week: read("seven_day", .weekly))
        func add(_ family: String, _ window: QuotaWindow?) {
            let name = family.lowercased().replacingOccurrences(of: "seven_day_", with: "")
            guard let window, !name.isEmpty, !result.pools.contains(where: { $0.id == "seven_day_" + name }) else { return }
            result.pools.append(window.named("seven_day_" + name, label: "\(name.capitalized) · 周额度"))
        }
        for family in ["opus", "sonnet", "haiku", "fable", "mythos"] {
            add(family, read("seven_day_" + family, .weekly))
        }
        for item in limits["limits"] as? [LogObject] ?? [] where item["kind"] as? String == "weekly_scoped" {
            let fields = ["model_family", "family", "model", "scope", "name", "id", "label"]
            if let family = fields.compactMap({ item[$0] as? String }).first {
                add(family, quotaWindow(item, kind: .weekly))
            }
        }
        return result
    }
}
