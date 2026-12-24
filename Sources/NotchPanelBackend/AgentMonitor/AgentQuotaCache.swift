import Foundation
import NotchPanelCore

struct AgentQuotaCache: Codable, Sendable {
    static let retention: TimeInterval = 30 * 86_400
    let source: AgentSource
    let observedAt: Date
    var triedAt: Date?
    var lastAttemptAt: Date { triedAt ?? observedAt }
    let fiveHour: QuotaWindow?
    let weekly: QuotaWindow?
    let pools: [NamedQuotaWindow]

    init(_ source: AgentSource, at date: Date, quotas: LogQuotas) {
        self.source = source
        observedAt = date
        fiveHour = quotas.five
        weekly = quotas.week
        pools = quotas.pools
    }

    var quotas: LogQuotas { .init(five: fiveHour, week: weekly, pools: pools) }

    func isValid(at now: Date) -> Bool {
        (0...Self.retention).contains(now.timeIntervalSince(observedAt)) && !quotas.isEmpty
    }

    // A failed command must never replace the last good reading, even byte-for-byte.
    private struct FailedAttempt: Codable {
        let triedAt: Date
    }

    static func saveFailure(_ source: AgentSource, at date: Date, to directory: URL?) throws {
        guard let directory else { return }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("\(source.rawValue)-attempt.json")
        try JSONEncoder().encode(FailedAttempt(triedAt: date)).write(to: url, options: .atomic)
    }

    static func restore(_ source: AgentSource, from directory: URL?, now: Date) -> (reading: Self?, attempt: Date?) {
        var reading = loadReading(source, from: directory, now: now)
        if let date = reading?.triedAt, date > now || date < (reading?.observedAt ?? .distantPast) {
            reading?.triedAt = nil
        }
        let last = reading?.lastAttemptAt
        guard let url = directory?.appendingPathComponent("\(source.rawValue)-attempt.json"),
              let data = boundedData(url, limit: 1024),
              let failed = try? JSONDecoder().decode(FailedAttempt.self, from: data),
              (0...retention).contains(now.timeIntervalSince(failed.triedAt)),
              failed.triedAt > (last ?? .distantPast) else { return (reading, last) }
        reading?.triedAt = failed.triedAt
        return (reading, failed.triedAt)
    }

    static func loadMetadata(_ source: AgentSource, from directory: URL?, now: Date) -> Date? {
        restore(source, from: directory, now: now).attempt
    }

    static func load(_ source: AgentSource, from directory: URL?, now: Date) -> Self? {
        restore(source, from: directory, now: now).reading
    }

    private static func loadReading(_ source: AgentSource, from directory: URL?, now: Date) -> Self? {
        guard let url = directory?.appendingPathComponent("\(source.rawValue)-usage.json"),
              let data = boundedData(url), let value = try? JSONDecoder().decode(Self.self, from: data),
              value.source == source, value.isValid(at: now),
              value.fiveHour.map({ $0.kind == .fiveHour && (0...100).contains($0.usedPercent) }) ?? true,
              value.weekly.map({ $0.kind == .weekly && (0...100).contains($0.usedPercent) }) ?? true,
              value.pools.allSatisfy({ (0...100).contains($0.usedPercent) }) else { return nil }
        return value
    }

    func save(to directory: URL?) throws {
        guard let directory else { return }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(self)
        guard data.count <= 2 * 1024 * 1024 else { throw QuotaError.invalid }
        try data.write(to: directory.appendingPathComponent("\(source.rawValue)-usage.json"), options: .atomic)
    }

    static func fetch(_ source: AgentSource, runner: CLIRunner, codexHome: URL?, claudeConfig: URL,
                      now: @Sendable () -> Date) async throws -> Self {
        let quotas: LogQuotas
        switch source {
        case .codex: quotas = try await CodexQuotaClient.refresh(runner, home: codexHome)
        case .claude: return try await ClaudeQuotaClient.refresh(runner, config: claudeConfig, now: now)
        case .antigravity: quotas = try await AntigravityQuotaClient.refresh(runner)
        }
        return Self(source, at: now(), quotas: quotas)
    }
}

struct AgentQuotaReadings {
    var saved: AgentQuotaCache?
    var report: AgentQuotaCache?
    private var configFile: LogFile?
    private var passive: AgentQuotaCache?

    private(set) var passiveObservedAt: Date?

    mutating func invalidateConfig() {
        configFile = nil
        passive = nil
    }

    mutating func latest(_ source: AgentSource, logs: [URL: ParsedLog], config: URL, now: Date) -> AgentQuotaCache? {
        if source == .claude {
            let file = LogFile(config)
            if configFile != file {
                configFile = file
                passive = file == nil ? nil : ClaudeQuotaClient.cached(config, now: now)
            }
        }
        if let report {
            let age = now.timeIntervalSince(report.observedAt)
            if source == .antigravity ? age > 300 : age >= 21_600 { self.report = nil }
        }
        var candidates = logs.values.sorted { $0.file.url.path > $1.file.url.path }.compactMap { log -> AgentQuotaCache? in
            guard !log.quotas.isEmpty else { return nil }
            return AgentQuotaCache(source, at: log.quotaObservedAt ?? log.file.modified, quotas: log.quotas)
        }
        if let passive { candidates.append(passive) }
        passiveObservedAt = candidates.filter { $0.isValid(at: now) }.map(\.observedAt).max()
        candidates += [saved, report].compactMap { $0 }
        return candidates.reduce(nil as AgentQuotaCache?) { best, next in
            guard next.isValid(at: now), next.observedAt >= (best?.observedAt ?? .distantPast) else { return best }
            return next
        }
    }
}

func boundedData(_ url: URL, limit: Int = 2 * 1024 * 1024) -> Data? {
    guard let file = LogFile(url), file.size <= limit,
          let handle = try? FileHandle(forReadingFrom: url) else { return nil }
    defer { try? handle.close() }
    guard let data = try? handle.read(upToCount: limit + 1), data.count <= limit else { return nil }
    return data
}

extension QuotaWindow {
    func normalized(_ now: Date) -> Self {
        guard let resetsAt, resetsAt <= now else { return self }
        return Self(kind: kind, usedPercent: 0, resetsAt: resetsAt)
    }

    func named(_ id: String, label: String) -> NamedQuotaWindow {
        .init(id: id, label: label, kind: kind, usedPercent: usedPercent, resetsAt: resetsAt)
    }
}

extension NamedQuotaWindow {
    var window: QuotaWindow { .init(kind: kind, usedPercent: usedPercent, resetsAt: resetsAt) }

    func normalized(_ now: Date) -> Self {
        window.normalized(now).named(id, label: label)
    }
}

func quotaNumber(_ raw: Any?) -> Double? {
    guard let value = raw as? NSNumber, CFGetTypeID(value) != CFBooleanGetTypeID(),
          value.doubleValue.isFinite else { return nil }
    return value.doubleValue
}

func quotaBoolean(_ raw: Any?) -> Bool? {
    guard let value = raw as? NSNumber, CFGetTypeID(value) == CFBooleanGetTypeID() else { return nil }
    return value.boolValue
}

func quotaDate(_ raw: Any?) -> Date? {
    if let seconds = quotaNumber(raw) {
        return Date(timeIntervalSince1970: seconds >= 1e12 ? seconds / 1000 : seconds)
    }
    guard let string = raw as? String else { return nil }
    let formatter = ISO8601DateFormatter()
    if let date = formatter.date(from: string) { return date }
    formatter.formatOptions.insert(.withFractionalSeconds)
    return formatter.date(from: string)
}

func quotaObject(_ data: Data) -> LogObject? {
    try? JSONSerialization.jsonObject(with: data) as? LogObject
}

struct QuotaError: Error {
    let message: String
    static let invalid = Self("无法解析额度数据")

    init(_ text: String) {
        message = String(text.prefix(180))
    }

    static func reported(_ error: Any?) -> Self {
        guard let text = (error as? String) ?? (error as? LogObject)?["message"] as? String,
              !text.isEmpty else { return .invalid }
        let sensitive = #"(?i)(bearer\s+|sk-|api[_ -]?key\s*[:=]|token\s*[:=]|authorization\s*:)"#
        guard text.range(of: sensitive, options: .regularExpression) == nil else {
            return Self("额度查询失败，请检查登录状态")
        }
        return Self(text)
    }
}

private func executableHeader(_ url: URL) -> Data? {
    guard let file = try? FileHandle(forReadingFrom: url) else { return nil }
    defer { try? file.close() }
    return try? file.read(upToCount: 4096)
}

func isRealAntigravityCLI(_ url: URL, readBytes: (URL) -> Data? = executableHeader) -> Bool {
    guard let data = readBytes(url), !data.isEmpty else { return false }
    guard data.starts(with: [35, 33]) else { return true }
    guard data.count < 4096, let script = String(data: data, encoding: .utf8) else { return false }
    let lines = script.split(separator: "\n", omittingEmptySubsequences: false)
    guard lines.count == 2 || (lines.count == 3 && lines.last == ""),
          lines.first == "#!/bin/bash" else { return false }
    let wrapper = #/^\s*(?:[A-Za-z_][A-Za-z0-9_]*=(?:"[^"`$]*"|[A-Za-z0-9_./:+-]+)\s+)*exec\s+"(/[^"\`$\\]+)"\s+"\$@"\s*$/#
    guard let match = lines[1].wholeMatch(of: wrapper),
          let target = readBytes(URL(fileURLWithPath: String(match.1))), !target.isEmpty else { return false }
    return !target.starts(with: [35, 33])
}

func findExecutable(named name: String) -> URL? {
    let fm = FileManager.default
    let path = ProcessInfo.processInfo.environment["PATH"] ?? ""
    let dirs = [fm.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin").path,
                "/opt/homebrew/bin", "/usr/local/bin"] + path.split(separator: ":").map(String.init)
    for dir in dirs {
        let url = URL(fileURLWithPath: dir).appendingPathComponent(name)
        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDirectory), !isDirectory.boolValue,
              fm.isExecutableFile(atPath: url.path) else { continue }
        if name != "agy" || isRealAntigravityCLI(url) { return url }
    }
    return nil
}
