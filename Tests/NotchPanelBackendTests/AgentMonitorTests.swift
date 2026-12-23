import Foundation
import Testing
import NotchPanelCore
@testable import NotchPanelBackend

private final class Fixture: @unchecked Sendable {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let date = Date()
    private let lock = NSLock()
    private var offset: TimeInterval = 0
    var now: Date { lock.withLock { date.addingTimeInterval(offset) } }
    func advance(_ seconds: TimeInterval) { lock.withLock { offset += seconds } }

    var codex: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy/MM/dd"
        return "codex/" + formatter.string(from: date) + "/rollout-a.jsonl"
    }
    let claude = "claude/project/session.jsonl"
    let anti = "anti/abcdef123456/.system_generated/logs/transcript.jsonl"

    func service(settingsURL: URL? = nil) -> LiveAgentMonitorService {
        LiveAgentMonitorService(codexRoot: root.appendingPathComponent("codex"),
                                claudeRoot: root.appendingPathComponent("claude"),
                                antigravityRoot: root.appendingPathComponent("anti"),
                                claudeStatuslinePort: nil, claudeSettingsURL: settingsURL,
                                debounceNanoseconds: 10_000_000,
                                discoveryIntervalSeconds: 3600, now: { self.now })
    }

    @discardableResult
    func write(_ path: String, _ text: String, age: Double = 0) throws -> LogFile {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data((text + "\n").utf8).write(to: url)
        try FileManager.default.setAttributes([.modificationDate: date.addingTimeInterval(-age)], ofItemAtPath: url.path)
        return try #require(LogFile(url))
    }

    func append(_ file: LogFile, _ text: String) throws {
        let handle = try FileHandle(forWritingTo: file.url)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: Data((text + "\n").utf8))
    }

    deinit { try? FileManager.default.removeItem(at: root) }
}

private actor Events {
    var values: [AgentCompletionEvent] = []
    func record(_ event: AgentCompletionEvent) { values.append(event) }
}

@Suite struct AgentMonitorTests {
    private let started = #"{"type":"event_msg","payload":{"type":"task_started","turn_id":"new","model_context_window":1000}}"#
    private let done = #"{"type":"event_msg","payload":{"type":"task_complete","turn_id":"new"}}"#
    private let usage = #"{"type":"event_msg","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":190,"output_tokens":10},"model_context_window":1000},"rate_limits":{"primary":{"used_percentage":88,"window_minutes":10080,"resets_at":1},"secondary":{"usedPercent":42,"window_minutes":300,"resetsAt":4102444800000}}}}"#
    private let assistant = #"{"type":"assistant","message":{"stop_reason":"end_turn","model":"opus","usage":{"input_tokens":10000,"cache_creation_input_tokens":20000,"cache_read_input_tokens":25000,"output_tokens":5000}}}"#
    private let planner = #"{"type":"PLANNER_RESPONSE","model":"Gemini","input_tokens":50000,"cache_read_tokens":40000,"output_tokens":10000,"tool_calls":[{}],"status":"DONE"}"#
    private var request: Data {
        let body = #"{"rate_limits":{"five_hour":{"used_percentage":15,"resets_at":"2100-01-01T00:00:00Z"},"seven_day":{"used_percentage":75,"resets_at":4102444800}}}"#
        return Data("POST /usage/claude HTTP/1.1\r\nContent-Length: \(body.utf8.count)\r\n\r\n\(body)".utf8)
    }

    @Test func codexWindows() throws {
        let f = Fixture()
        let meta = #"{"type":"turn_context","payload":{"cwd":"/a/b","model":"m"}}"#
        let file = try f.write(f.codex, [meta, started, usage, done].joined(separator: "\n"))
        let log = CodexLogAdapter.parse(file)
        let s = log.snapshot(now: f.date)
        #expect(log.turnID == "new" && log.completedTurnID == "new")
        #expect(s.state == .completed && s.projectName == "b" && s.modelName == "m")
        #expect(s.contextUsedPercent == 20)
        #expect(s.weeklyQuota?.kind == .weekly && s.weeklyQuota?.usedPercent == 0)
        #expect(s.fiveHourQuota == QuotaWindow(kind: .fiveHour, usedPercent: 42, resetsAt: Date(timeIntervalSince1970: 4102444800)))
    }

    @Test func claudeUsage() throws {
        let f = Fixture()
        let rows = [
            #"{"type":"user","cwd":"/a/demo","uuid":"u","message":{}}"#,
            #"{"type":"user","uuid":"tool","message":{"content":[{"type":"tool_result"}]}}"#,
            assistant,
            #"{"type":"user","isMeta":true,"message":{}}"#,
            #"{"type":"user","isSidechain":true,"message":{}}"#
        ].joined(separator: "\n")
        for large in [false, true] {
            let file = try f.write(f.claude, large ? rows.replacingOccurrences(of: "opus", with: "opus[1M]") : rows)
            let log = ClaudeLogAdapter.parse(file)
            let s = log.snapshot(now: f.date)
            #expect(s.state == .completed && log.completedTurnID == "u")
            #expect(s.projectName == "demo" && s.contextUsedTokens == 60000)
            #expect(s.contextWindowTokens == (large ? 1000000 : 200000))
            #expect(s.contextUsedPercent == (large ? 6 : 30))
        }
    }

    @Test func statuslineExpires() async throws {
        let f = Fixture()
        try f.write(f.claude, assistant)
        let service = f.service()
        await service.start()
        #expect(parseStatuslineHTTPRequest(request.dropLast()) == nil)
        #expect(service.debugResourceState().snapshot.sessions.first?.primaryQuota == nil)
        await service.ingestStatusline(request)
        let s = try #require(service.debugResourceState().snapshot.sessions.first)
        #expect(s.fiveHourQuota?.usedPercent == 15 && s.weeklyQuota?.usedPercent == 75)
        #expect(s.fiveHourQuota?.resetsAt == Date(timeIntervalSince1970: 4102444800))
        f.advance(21601)
        await service.updateSettings(.init())
        let expired = try #require(service.debugResourceState().snapshot.sessions.first)
        #expect(expired.fiveHourQuota == nil && expired.weeklyQuota == nil)
        await service.stop()
    }

    @Test func plannerReadOnly() throws {
        let f = Fixture()
        let file = try f.write(f.anti, planner)
        let s = AntigravityLogAdapter.parse(file).snapshot(now: f.date)
        #expect(s.state == .running && s.contextUsedPercent == 10)
        #expect(s.projectName == "Antigravity · abcdef12" && s.primaryQuota == nil)
        try f.append(file, #"{"type":"PLANNER_RESPONSE","tool_calls":[],"status":"DONE","step_index":9}"#)
        let before = try Data(contentsOf: file.url)
        let log = AntigravityLogAdapter.parse(try #require(LogFile(file.url)))
        #expect(log.state == .completed && log.completedTurnID == "step_9")
        #expect(try Data(contentsOf: file.url) == before)
    }

    @Test func boundedTailAndStall() throws {
        let f = Fixture()
        let data = usage + "\n" + String(repeating: "x", count: 530000) + "\n{\n" + started
        let log = CodexLogAdapter.parse(try f.write(f.codex, data, age: 901))
        #expect(log.state == .running && log.used == nil)
        #expect(log.snapshot(now: f.date).state == .idle)
    }

    @Test func preferenceAndFallback() async throws {
        let f = Fixture()
        try f.write(f.codex, started + "\n" + usage, age: 10)
        try f.write(f.claude, assistant)
        try f.write(f.anti, planner, age: 5)
        let service = f.service()
        await service.updateSettings(.init(antigravityEnabled: true))
        await service.start()
        await service.ingestStatusline(request)
        let cases: [(AgentBarDisplayPreference, AgentSource, Double, Double)] = [
            (.autoLatest, .antigravity, 10, 42), (.codex, .codex, 20, 42),
            (.claude, .claude, 30, 75), (.antigravity, .antigravity, 10, 42)
        ]
        for (preference, source, context, quota) in cases {
            await service.updateSettings(.init(antigravityEnabled: true, barDisplayPreference: preference))
            let s = service.debugResourceState().snapshot
            #expect(s.sessions.map(\.source) == [.antigravity, .codex, .claude])
            #expect(s.primarySessionID == s.sessions.first(where: { $0.source == source })?.id)
            #expect(s.displayedContextPercent == context && s.displayedQuotaPercent == quota)
            #expect(s.displayedQuotaLabel == (quota == 75 ? "周额度" : "5小时额度"))
        }
        await service.updateSettings(.init(claudeEnabled: false, antigravityEnabled: true, barDisplayPreference: .claude))
        let fallback = service.debugResourceState().snapshot
        #expect(fallback.primarySessionID == fallback.sessions.first?.id)
        await service.stop()
    }

    @Test func appendFlashesOnce() async throws {
        let f = Fixture()
        try f.write(f.codex.replacingOccurrences(of: "-a.", with: "-b."), done)
        let file = try f.write(f.codex, started)
        let service = f.service()
        let events = Events()
        let reader = Task {
            for await event in service.completionFlashStream { await events.record(event) }
        }
        defer { reader.cancel() }
        await service.start()
        let id = service.debugResourceState().snapshot.primarySessionID
        try f.append(file, done)
        for _ in 0..<100 {
            if await !events.values.isEmpty { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(await events.values.map(\.sessionID) == [id].compactMap { $0 })
        try f.append(file, done)
        await service.updateSettings(.init())
        try await Task.sleep(for: .milliseconds(100))
        #expect(await events.values.count == 1)
        await service.stop()
    }

    @Test func releaseResources() async throws {
        let f = Fixture()
        try f.write(f.anti, planner)
        try f.write(f.codex, started)
        try f.write(f.claude, assistant)
        let service = f.service()
        await service.updateSettings(.init(antigravityEnabled: true))
        await service.start()
        let initial = service.debugResourceState()
        let count = try #require(initial.watcherCounts[.antigravity])
        #expect(count > 0 && initial.timerActive && !initial.listening)
        await service.updateSettings(.init(antigravityEnabled: false))
        let after = service.debugResourceState()
        #expect(after.watcherCount == initial.watcherCount - count)
        #expect(after.snapshot.sessions.allSatisfy { $0.source != .antigravity })
        for disable in [true, false] {
            if disable { await service.updateSettings(.init(enabled: false)) }
            else {
                await service.updateSettings(.init())
                #expect(service.debugResourceState().watcherCount > 0)
                await service.stop()
            }
            let state = service.debugResourceState()
            #expect(state.watcherCount == 0 && !state.timerActive && !state.listening)
            #expect(state.snapshot == .empty)
            var iterator = service.snapshotStream.makeAsyncIterator()
            #expect(await iterator.next() == .empty)
        }
    }

    @Test func unchangedRefreshKeepsOriginalSnapshot() async throws {
        let f = Fixture()
        try f.write(f.codex, started)
        let service = f.service()
        await service.start()
        let initial = service.debugResourceState().snapshot
        #expect(initial.sessions.first?.state == .running)
        f.advance(60)
        await service.updateSettings(.init(hoverPopoverEnabled: false))
        // A duplicate publication would replace the unread element in the one-slot stream.
        var iterator = service.snapshotStream.makeAsyncIterator()
        #expect(await iterator.next() == initial)
        f.advance(841)
        await service.updateSettings(.init())
        #expect(service.debugResourceState().snapshot.sessions.first?.state == .idle)
        await service.stop()
    }

    @Test func refreshNowDetectsDirectoriesAndNewLogs() async throws {
        let f = Fixture()
        let service = f.service()
        await service.start()
        let missing = service.debugResourceState().snapshot.sourceStatuses
        #expect(missing == [
            .init(source: .codex, state: .missingData, summary: "未检测到 Codex 目录"),
            .init(source: .claude, state: .missingData, summary: "未检测到 Claude 目录")
        ])
        try f.write("codex/placeholder", "")
        try f.write("claude/placeholder", "")
        await service.refreshNow()
        #expect(service.debugResourceState().snapshot.sourceStatuses == [
            .init(source: .codex, state: .waitingSession, summary: "已就绪 · 暂无近期会话"),
            .init(source: .claude, state: .waitingSession, summary: "已就绪 · 暂无会话")
        ])
        try f.write(f.codex, started, age: 10)
        await service.refreshNow()
        #expect(service.debugResourceState().snapshot.status(for: .codex) ==
            .init(source: .codex, state: .waitingQuota, summary: "已连日志 · 待读取额度", activeSessionCount: 1))
        let file = try f.write(f.codex.replacingOccurrences(of: "-a.", with: "-b."), usage)
        await service.refreshNow()
        #expect(service.debugResourceState().snapshot.status(for: .codex) ==
            .init(source: .codex, state: .connected, summary: "已连接 · 42%", activeSessionCount: 2,
                  latestQuotaPercent: 42, latestQuotaLabel: "5小时额度", lastUpdatedAt: file.modified))
        await service.updateSettings(.init(codexEnabled: false, claudeEnabled: false))
        #expect(service.debugResourceState().snapshot.sourceStatuses == [
            .init(source: .codex, state: .disabled, summary: "未启用"),
            .init(source: .claude, state: .disabled, summary: "未启用")
        ])
        #expect(!service.debugResourceState().timerActive)
        await service.stop()
    }

    @Test func refreshReadsBoundedClaudeSettings() async throws {
        let f = Fixture()
        try f.write(f.claude, assistant)
        let service = f.service(settingsURL: f.root.appendingPathComponent("settings.json"))
        await service.start()
        for (text, configured) in [("{}", false), ("43821", true),
                                   ("43821" + String(repeating: " ", count: 256 * 1024), false),
                                   ("/usage/claude", true)] {
            try f.write("settings.json", text)
            await service.refreshNow()
            #expect(service.debugResourceState().snapshot.status(for: .claude) ==
                .init(source: .claude, state: .waitingQuota,
                      summary: configured ? "等待额度上报" : "未配置额度上报",
                      activeSessionCount: 1, statuslineConfigured: configured))
        }
        await service.stop()
    }

    @Test func claudeReportWithoutSession() async throws {
        let f = Fixture()
        let service = f.service()
        await service.start()
        await service.ingestStatusline(request)
        let snapshot = service.debugResourceState().snapshot
        #expect(snapshot.sessions.isEmpty)
        #expect(snapshot.status(for: .claude) ==
            .init(source: .claude, state: .connected, summary: "已连接 · 75%",
                  latestQuotaPercent: 75, latestQuotaLabel: "周额度", lastUpdatedAt: f.date))
        f.advance(60)
        await service.refreshNow()
        #expect(service.debugResourceState().snapshot == snapshot)
        f.advance(21540)
        await service.refreshNow()
        #expect(service.debugResourceState().snapshot.status(for: .claude)?.state == .missingData)
        await service.stop()
    }

    @Test func fileLimits() throws {
        let f = Fixture()
        for index in 0..<8 {
            try f.write("claude/p/\(index).jsonl", assistant, age: Double(index * 10))
        }
        let found = ClaudeLogAdapter.discover(f.root.appendingPathComponent("claude"))
        #expect(found.recent(f.date).map { $0.url.lastPathComponent } == (0..<6).map { "\($0).jsonl" })
        #expect(found.recent(f.date.addingTimeInterval(43201)).isEmpty)
    }
}
