import Foundation
import Testing
import NotchPanelCore
@testable import NotchPanelBackend

private final class Fixture: @unchecked Sendable {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let date = Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970))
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

    var config: URL { root.appendingPathComponent(".claude.json") }
    func service(settingsURL: URL? = nil, runner: CLIRunner = CLIRunner { _ in
        Issue.record("非手动刷新不得调用 CLI")
        throw QuotaError.invalid
    }, receiver: StatuslineFactory? = nil) -> LiveAgentMonitorService {
        let roots: [AgentSource: URL] = [.codex: root.appendingPathComponent("codex"),
            .claude: root.appendingPathComponent("claude"), .antigravity: root.appendingPathComponent("anti")]
        return LiveAgentMonitorService(roots: roots, claudeSettingsURL: settingsURL, debounceNanoseconds: 10_000_000,
            discoveryIntervalSeconds: 3600, now: { self.now }, cacheDirectory: root, claudeGlobalConfigURL: config,
            cliRunner: runner, codexHome: root, receiverFactory: receiver)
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
        let rows = [#"{"type":"user","cwd":"/a/demo","uuid":"u","message":{}}"#,
            #"{"type":"user","uuid":"tool","message":{"content":[{"type":"tool_result"}]}}"#,
            assistant,
            #"{"type":"user","isMeta":true,"message":{}}"#,
            #"{"type":"user","isSidechain":true,"message":{}}"#].joined(separator: "\n")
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
        let reader = Task { for await event in service.completionFlashStream { await events.record(event) } }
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
        func check(_ codex: AgentConnectionState, _ claude: AgentConnectionState) {
            let statuses = service.debugResourceState().snapshot.sourceStatuses
            #expect(statuses.map(\.source) == [.codex, .claude, .antigravity])
            #expect(statuses.map(\.state) == [codex, claude, .disabled])
        }
        check(.missingData, .missingData)
        try f.write("codex/placeholder", "")
        try f.write("claude/placeholder", "")
        await service.refreshNow()
        check(.waitingSession, .waitingSession)
        try f.write(f.codex, started, age: 10)
        await service.refreshNow()
        #expect(service.debugResourceState().snapshot.status(for: .codex) ==
            .init(source: .codex, state: .waitingQuota, summary: "已连日志 · 待读取额度", activeSessionCount: 1))
        let file = try f.write(f.codex.replacingOccurrences(of: "-a.", with: "-b."), usage)
        await service.refreshNow()
        #expect(service.debugResourceState().snapshot.status(for: .codex) ==
            .init(source: .codex, state: .connected, summary: "已连接 · 42%", activeSessionCount: 2,
                  latestQuotaPercent: 42, latestQuotaLabel: "5小时额度", lastUpdatedAt: file.modified,
                  fiveHourQuota: .init(kind: .fiveHour, usedPercent: 42, resetsAt: Date(timeIntervalSince1970: 4102444800)),
                  weeklyQuota: .init(kind: .weekly, usedPercent: 0, resetsAt: Date(timeIntervalSince1970: 1))))
        await service.updateSettings(.init(codexEnabled: false, claudeEnabled: false))
        check(.disabled, .disabled)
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
        #expect(snapshot.sessions.isEmpty && snapshot.displayedQuotaPercent == 75)
        #expect(snapshot.status(for: .claude) ==
            .init(source: .claude, state: .connected, summary: "已连接 · 75%",
                  latestQuotaPercent: 75, latestQuotaLabel: "周额度", lastUpdatedAt: f.date,
                  fiveHourQuota: .init(kind: .fiveHour, usedPercent: 15, resetsAt: Date(timeIntervalSince1970: 4102444800)),
                  weeklyQuota: .init(kind: .weekly, usedPercent: 75, resetsAt: Date(timeIntervalSince1970: 4102444800))))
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
        #expect(CodexLogAdapter.discover(f.root.appendingPathComponent("codex"), now: f.date).directories.count == 11)
        let found = ClaudeLogAdapter.discover(f.root.appendingPathComponent("claude"))
        #expect(found.recent(f.date).map { $0.url.lastPathComponent } == (0..<6).map { "\($0).jsonl" })
        #expect(found.recent(f.date.addingTimeInterval(43201)).isEmpty)
    }

    private func agy(_ groups: String) -> Data {
        Data(#"{"status":"SUCCESS","command":{"name":"usage","data":{"groups":[\#(groups)]}}}"#.utf8)
    }

    @Test func antigravityGroupsAndExecutables() throws {
        let first = #"{"name":"Gemini Carbon","buckets":[{"id":"a","window":"5h","remaining_fraction":0.75,"reset_time":"1970-01-01T00:00:00Z"},{"id":"a_weekly","remaining_fraction":0.5}]}"#
        let second = #"{"name":"Claude","buckets":[{"id":"3p-5h","remaining_fraction":0.25},{"id":"3p-weekly","remaining_fraction":1}]}"#
        let single = try AntigravityQuotaClient.parse(agy(first))
        #expect(single.pools.map(\.label) == ["5 小时额度", "周额度"] && single.five?.resetsAt == nil)
        let all = try AntigravityQuotaClient.parse(agy(first + "," + second))
        #expect(all.five?.usedPercent == 75 && all.week?.usedPercent == 50)
        #expect(all.pools.map(\.label) == ["Carbon · 5小时", "Carbon · 周额度", "3rd-party · 5小时", "3rd-party · 周额度"])
        #expect(throws: QuotaError.self) { try AntigravityQuotaClient.parse(agy(first + "," + first)) }
        do {
            _ = try AntigravityQuotaClient.parse(Data(#"{"status":"ERROR","error":"请登录"}"#.utf8))
            Issue.record("应当拒绝错误响应")
        } catch let error as QuotaError { #expect(error.message == "请登录") }
        let url = URL(fileURLWithPath: "/bin/agy"), binary = Data([0xcf, 0xfa])
        let wrapper = Data("#!/bin/bash\nexec \"/real/agy\" \"$@\"\n".utf8)
        #expect(isRealAntigravityCLI(url) { _ in binary })
        #expect(isRealAntigravityCLI(url) { $0.path == "/real/agy" ? binary : wrapper })
        #expect(!isRealAntigravityCLI(url) { _ in wrapper })
        #expect(!isRealAntigravityCLI(url) { _ in Data("#!/bin/bash\nopen -a IDE".utf8) })
    }

    @Test func antigravityReportAndSharedListener() async throws {
        final class Listener: StatuslineListening {}
        let f = Fixture()
        try f.write(f.anti, planner)
        let response = agy(#"{"buckets":[{"id":"gemini-5h","remaining_fraction":0.25}]}"#)
        let service = f.service(runner: CLIRunner { command in
            #expect(command.arguments == ["-p", "/usage", "--output-format", "json"] && command.timeout == 60)
            #expect(command.environment["AGY_CLI_DISABLE_AUTO_UPDATE"] == "true")
            return response
        }, receiver: { _, _, _ in Listener() })
        let only = AgentMonitorSettings(codexEnabled: false, claudeEnabled: false, antigravityEnabled: true)
        await service.updateSettings(only)
        await service.start()
        #expect(service.debugResourceState().listening)
        #expect(await service.refreshQuota(for: .antigravity) == nil)
        await service.stop()
        #expect(!service.debugResourceState().listening)
        await service.start()
        f.advance(1)
        let stamp = ISO8601DateFormatter().string(from: f.now)
        let body = #"{"observedAt":"\#(stamp)","quota":{"gemini-5h":{"remaining_fraction":0.75},"3p-weekly":{"remaining_fraction":1.1}}}"#
        await service.ingestStatusline(Data("POST /usage/antigravity HTTP/1.1\r\nContent-Length: \(body.utf8.count)\r\n\r\n\(body)".utf8))
        let snapshot = service.debugResourceState().snapshot
        #expect(snapshot.sessions.first?.fiveHourQuota?.usedPercent == 25)
        #expect(snapshot.status(for: .antigravity)?.quotaPools.count == 1)
        f.advance(300)
        await service.refreshNow()
        #expect(service.debugResourceState().snapshot.status(for: .antigravity)?.latestQuotaPercent == 25)
        f.advance(1)
        await service.refreshNow()
        #expect(service.debugResourceState().snapshot.status(for: .antigravity)?.latestQuotaPercent == 75)
        await service.updateSettings(.init(codexEnabled: false, claudeEnabled: false))
        let state = service.debugResourceState()
        #expect(state.watcherCount == 0 && !state.timerActive && !state.listening)
        await service.stop()
    }

    @Test func codexManualCacheAndHandshake() async throws {
        let f = Fixture()
        var ready = false, sent: [String] = []
        let complete = try CodexQuotaClient.handle(["id": 1, "result": LogObject()], initialized: &ready) { sent.append($0) }
        #expect(!complete && ready && sent == [#"{"method":"initialized"}"#, #"{"id":2,"method":"account/rateLimits/read"}"#])
        let fallback = Data(#"{"id":2,"result":{"rateLimits":{"primary":{"usedPercent":21},"secondary":{"usedPercent":30}}}}"#.utf8)
        #expect(try CodexQuotaClient.parse(fallback).week?.usedPercent == 30)
        let service = f.service(runner: CLIRunner { command in
            #expect(command.environment["CODEX_HOME"] == f.root.path && command.stdin?.contains("initialize") == true)
            #expect(command.arguments == ["app-server", "--listen", "stdio://"] && command.timeout == 30)
            guard f.now == f.date else { throw QuotaError.invalid }
            return Data(#"{"id":2,"result":{"rateLimitsByLimitId":{"spark":{"limitName":"Spark","primary":{"usedPercent":85,"resetsAt":1}},"codex":{"primary":{"usedPercent":70,"windowDurationMins":1440},"secondary":{"usedPercent":40,"windowDurationMins":300,"resetsAt":"2100-01-01T00:00:00Z"}}}}}"#.utf8)
        })
        try f.write(f.codex, usage, age: 10)
        await service.start()
        #expect(await service.refreshQuota(for: .codex) == nil)
        let snapshot = service.debugResourceState().snapshot
        let status = try #require(snapshot.status(for: .codex))
        #expect(status.weeklyQuota?.usedPercent == 70 && snapshot.sessions.first?.fiveHourQuota?.usedPercent == 40)
        #expect(status.quotaPools.map(\.usedPercent) == [40, 70, 0])
        let url = f.root.appendingPathComponent("codex-usage.json"), saved = try Data(contentsOf: url)
        f.advance(5)
        #expect(await service.refreshQuota(for: .codex) != nil)
        #expect(try Data(contentsOf: url) == saved)
        await service.stop()
        await service.start()
        #expect(service.debugResourceState().snapshot.status(for: .codex) == status)
        await service.stop()
        for delta in [-1.0, 2_592_001] {
            #expect(AgentQuotaCache.load(.codex, from: f.root, now: f.date.addingTimeInterval(delta)) == nil)
        }
    }

    @Test func claudeConfigAndEngine() async throws {
        let f = Fixture()
        let config = #"{"oauthAccount":{"accountUuid":"a"},"cachedUsageUtilization":{"accountUuid":"a","fetchedAtMs":\#(Int(f.date.timeIntervalSince1970)*1000),"utilization":{"five_hour":{"utilization":12}}}}"#
        try f.write(".claude.json", config.replacingOccurrences(of: #""a","fetched"#, with: #""b","fetched"#))
        #expect(ClaudeQuotaClient.cached(f.config, now: f.date) == nil)
        try f.write(".claude.json", config)
        #expect(ClaudeQuotaClient.cached(f.config, now: f.date.addingTimeInterval(2_592_000)) != nil)
        #expect(ClaudeQuotaClient.cached(f.config, now: f.date.addingTimeInterval(2_592_001)) == nil)
        let service = f.service(runner: CLIRunner { command in
            #expect(f.now > f.date && command.stdin?.contains("get_usage") == true && command.timeout == 40)
            #expect(command.environment["CLAUDE_CODE_ENTRYPOINT"] == "notchpanel")
            return Data(#"{"type":"control_response","response":{"response":{"rate_limits_available":true,"rate_limits":{"seven_day":{"utilization":47},"seven_day_sonnet":{"used_percentage":19},"limits":[{"kind":"weekly_scoped","scope":"opus","utilization":37}]}}}}"#.utf8)
        })
        await service.start()
        #expect(service.debugResourceState().snapshot.status(for: .claude)?.latestQuotaPercent == 12)
        #expect(await service.refreshQuota(for: .claude) == nil)
        f.advance(61)
        #expect(await service.refreshQuota(for: .claude) == nil)
        let status = service.debugResourceState().snapshot.status(for: .claude)
        #expect(status?.weeklyQuota?.usedPercent == 47 && status?.quotaPools.map(\.label) == ["Sonnet · 周额度", "Opus · 周额度"])
        await service.stop()
    }

    @Test(arguments: [true, false]) func claudeAuth(loggedIn: Bool) async {
        let f = Fixture()
        let service = f.service(runner: CLIRunner { command in
            if command.stdin != nil { return Data(#"{"type":"control_response","response":{"response":{"rate_limits_available":false}}}"#.utf8) }
            #expect(command.arguments == ["auth", "status", "--json"] && command.timeout == 10)
            return Data("{\"loggedIn\":\(loggedIn)}".utf8)
        })
        await service.start()
        let error = await service.refreshQuota(for: .claude)
        #expect(error?.contains(loggedIn ? "API Key" : "未登录") == true)
        await service.stop()
    }
}
