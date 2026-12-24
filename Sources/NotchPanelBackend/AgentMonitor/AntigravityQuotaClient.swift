import Foundation
import NotchPanelCore

enum AntigravityQuotaClient {
    static func refresh(_ runner: CLIRunner) async throws -> LogQuotas {
        let result = try await runner.run(.init(name: "agy", arguments: ["-p", "/usage", "--output-format", "json"],
                                                timeout: 60, environment: ["AGY_CLI_DISABLE_AUTO_UPDATE": "true"]))
        return try parse(result)
    }

    static func parse(_ data: Data) throws -> LogQuotas {
        guard let row = quotaObject(data) else { throw QuotaError.invalid }
        if row["status"] as? String == "ERROR" { throw QuotaError.reported(row["error"]) }
        guard row["status"] as? String == "SUCCESS", let command = row["command"] as? LogObject,
              command["name"] as? String == "usage", let payload = command["data"] as? LogObject,
              let groups = payload["groups"] as? [LogObject] else { throw QuotaError.invalid }
        var seen = Set<String>()
        var buckets: [Bucket] = []
        for group in groups {
            let name = group["name"] as? String ?? group["display_name"] as? String ?? ""
            let groupID = group["id"] as? String ?? ""
            guard let entries = group["buckets"] as? [LogObject] else { throw QuotaError.invalid }
            for entry in entries {
                guard let id = entry["id"] as? String, !id.isEmpty, seen.insert(id).inserted else {
                    throw QuotaError.invalid
                }
                if let bucket = Bucket(id: id, groupID: groupID, group: name, entry: entry) {
                    buckets.append(bucket)
                }
            }
        }
        guard !buckets.isEmpty else { throw QuotaError.invalid }
        return summarize(buckets, multiple: groups.count > 1)
    }

    static func statusline(_ object: LogObject) -> StatuslinePayload? {
        guard let timestamp = object["observedAt"] as? String, let date = quotaDate(timestamp),
              let quota = object["quota"] as? [String: LogObject] else { return nil }
        let buckets = quota.keys.sorted().compactMap { id in
            Bucket(id: id, groupID: "", group: "", entry: quota[id] ?? [:])
        }
        guard !buckets.isEmpty else { return nil }
        return StatuslinePayload(quotas: summarize(buckets, multiple: Set(buckets.map(\.pool)).count > 1),
                                 observedAt: date)
    }

    private static func summarize(_ buckets: [Bucket], multiple: Bool) -> LogQuotas {
        var result = LogQuotas()
        result.pools = buckets.map { bucket in
            let five = bucket.window.kind == .fiveHour
            let label = multiple ? bucket.pool + (five ? " · 5小时" : " · 周额度") : (five ? "5 小时额度" : "周额度")
            return bucket.window.named(bucket.id, label: label)
        }
        result.summarizePools()
        return result
    }

    private struct Bucket {
        let id: String
        let pool: String
        let window: QuotaWindow

        init?(id: String, groupID: String, group: String, entry: LogObject) {
            guard !id.isEmpty, let fraction = quotaNumber(entry["remaining_fraction"] ?? entry["remainingFraction"]),
                  (0...1).contains(fraction) else { return nil }
            let suffix = id.lowercased().split { $0 == "-" || $0 == "_" }.last.map(String.init)
            let kind: QuotaWindowKind
            switch (entry["window"] as? String)?.lowercased() ?? suffix {
            case "5h": kind = .fiveHour
            case "weekly": kind = .weekly
            default: return nil
            }
            let reset = quotaDate(entry["reset_time"] ?? entry["resetTime"])
            let validReset = reset.flatMap { $0.timeIntervalSince1970 > 86_400 ? $0 : nil }
            self.id = id
            window = QuotaWindow(kind: kind, usedPercent: (1 - fraction) * 100, resetsAt: validReset)
            let base = id.replacingOccurrences(of: #"(?i)[-_](5h|weekly)$"#, with: "", options: .regularExpression)
            let keys = [base, groupID].map { $0.lowercased().replacingOccurrences(of: "_", with: "-") }
            let name = group.lowercased()
            let words = name.split { !$0.isLetter && !$0.isNumber }
            if keys.contains("gemini-carbon") || words.contains("carbon") { pool = "Carbon" }
            else if keys.contains("gemini-argon") || words.contains("argon") { pool = "Argon" }
            else if keys.contains("3p") || name.contains("claude") || name.contains("gpt") || name.contains("3rd") {
                pool = "3rd-party"
            } else if keys.contains("gemini") || name.contains("gemini") { pool = "Gemini" }
            else { pool = group.isEmpty ? (entry["name"] as? String ?? base) : group }
        }
    }
}
