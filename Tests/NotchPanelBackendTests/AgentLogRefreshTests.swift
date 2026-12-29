import Foundation
import NotchPanelCore
import Testing
@testable import NotchPanelBackend

private final class RefreshFixture: @unchecked Sendable {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let lock = NSLock()
    private var offset: TimeInterval = 0
    let epoch = Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970))
    var now: Date { lock.withLock { epoch.addingTimeInterval(offset) } }
    func advance(_ duration: TimeInterval) { lock.withLock { offset += duration } }

    var codex: URL { root.appendingPathComponent("codex") }
    var claude: URL { root.appendingPathComponent("claude") }
    var anti: URL { root.appendingPathComponent("antigravity") }

    func service(interval: TimeInterval = 3600) -> LiveAgentMonitorService {
        LiveAgentMonitorService(codexRoot: codex, claudeRoot: claude, antigravityRoot: anti,
                                debounceNanoseconds: 25_000_000, discoveryIntervalSeconds: interval,
                                now: { self.now }, cacheDirectory: root)
    }

    func rollout(_ name: String, daysAgo: Int = 0) -> URL {
        let days = CodexLogAdapter.discover(codex, now: now).directories
        return days[daysAgo + 1].appendingPathComponent("rollout-\(name).jsonl")
    }

    func write(_ url: URL, _ line: String, age: Double = 0) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data((line + "\n").utf8).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(-age)], ofItemAtPath: url.path)
    }

    func append(_ url: URL, _ line: String) throws {
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: Data((line + "\n").utf8))
        try FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: url.path)
    }

    deinit { try? FileManager.default.removeItem(at: root) }
}

@Suite struct AgentLogRefreshTests {
    private actor Flashes {
        var events: [AgentCompletionEvent] = []
        func record(_ event: AgentCompletionEvent) { events.append(event) }
    }

    private let started = #"{"type":"event_msg","payload":{"type":"task_started","turn_id":"a"}}"#
    private let done = #"{"type":"event_msg","payload":{"type":"task_complete","turn_id":"a"}}"#
    private let usage = #"{"type":"event_msg","payload":{"type":"token_count","info":{"last_token_usage":{"total_tokens":74},"model_context_window":1000},"rate_limits":{"primary":{"used_percentage":45}}}}"#

    private func wait(_ service: LiveAgentMonitorService, until condition: (AgentMonitorSnapshot) -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(4)
        while ContinuousClock.now < deadline {
            if condition(service.debugResourceState().snapshot) { return }
            try await Task.sleep(for: .milliseconds(15))
        }
        try #require(condition(service.debugResourceState().snapshot))
    }

    @Test("合并追加只更新变化文件，保留会话排序、额度和其他来源")
    func appendsSkipDiscovery() async throws {
        let f = RefreshFixture()
        let first = f.rollout("a")
        let second = f.rollout("b")
        try f.write(first, started)
        try f.write(second, started, age: 12)
        try f.write(f.claude.appendingPathComponent("p/log.jsonl"), #"{"type":"user","uuid":"c"}"#, age: 9)
        try f.write(f.anti.appendingPathComponent("a/.system_generated/logs/transcript.jsonl"),
                    #"{"type":"USER_INPUT"}"#, age: 7)
        let service = f.service()
        await service.updateSettings(.init(antigravityEnabled: true))
        await service.start()
        let initial = service.debugResourceState()
        #expect(initial.snapshot.sessions.count == 4)
        #expect(initial.snapshot.primarySessionID?.hasSuffix("rollout-a.jsonl") == true)
        f.advance(1)
        try f.append(first, done)
        try f.append(second, usage)
        try await wait(service) {
            $0.primarySessionID?.hasSuffix("rollout-b.jsonl") == true && $0.displayedQuotaPercent == 45 &&
                $0.sessions.contains { $0.state == .completed } && $0.sessions.first?.contextUsedTokens == 74
        }
        let after = service.debugResourceState()
        #expect(after.discoveryCounts == initial.discoveryCounts)
        #expect(after.watcherCounts == initial.watcherCounts)
        #expect(after.snapshot.sessions.count == 4)
        await service.stop()
    }

    @Test("新增文件、同路径替换和删除触发来源内重新发现")
    func directoryAndRotation() async throws {
        let f = RefreshFixture()
        try f.write(f.rollout("first"), started)
        let next = f.rollout("next")
        let service = f.service()
        await service.start()
        let counts = service.debugResourceState().discoveryCounts
        try f.write(next, usage)
        try await wait(service) { $0.sessions.count == 2 && $0.displayedQuotaPercent == 45 }
        try f.write(next, done)
        try await wait(service) { $0.sessions.contains { $0.state == .completed } && $0.displayedQuotaPercent == nil }
        try FileManager.default.removeItem(at: next)
        try await wait(service) { $0.sessions.count == 1 && $0.sessions.first?.state == .running }
        let after = service.debugResourceState().discoveryCounts
        #expect(after[.claude] == counts[.claude])
        #expect((after[.codex] ?? 0) > (counts[.codex] ?? 0))
        await service.stop()
    }

    @Test("第七个会话完成与首个追加同批到达，下一轮开始前必须提示且每轮只提示一次", arguments: [0, 8])
    func seventhCompletesBeforeNextTurn(daysAgo: Int) async throws {
        let f = RefreshFixture()
        for index in 1...6 { try f.write(f.rollout("\(index)"), started, age: Double(index)) }
        let first = f.rollout("1")
        let seventh = f.rollout("7", daysAgo: daysAgo)
        try f.write(seventh, started, age: 7)
        let service = f.service() // 定时发现间隔一小时，不允许周期兜底掩盖事件路径漏报。
        let flashes = Flashes()
        let reader = Task { for await event in service.completionFlashStream { await flashes.record(event) } }
        defer { reader.cancel() }
        await service.start()
        let initial = service.debugResourceState().snapshot
        #expect(initial.sessions.count == 6 && !initial.sessions.contains { $0.id.hasSuffix("rollout-7.jsonl") })

        f.advance(1)
        let firstCompletion = f.now
        try f.append(seventh, done)
        try f.append(first, #"{"type":"turn_context","payload":{"model":"ack"}}"#)
        try await wait(service) { $0.sessions.contains { $0.modelName == "ack" } }
        #expect(service.debugResourceState().snapshot.sessions.contains {
            $0.id.hasSuffix("rollout-7.jsonl") && $0.state == .completed
        })

        // 下一轮覆盖上一轮最终状态，事后全量扫描也无法补发上一轮的提醒。
        f.advance(1)
        try f.append(seventh, #"{"type":"event_msg","payload":{"type":"task_started","turn_id":"b"}}"#)
        await service.refreshNow()
        f.advance(1)
        let secondCompletion = f.now
        let doneB = #"{"type":"event_msg","payload":{"type":"task_complete","turn_id":"b"}}"#
        try f.append(seventh, doneB)
        try await wait(service) { $0.sessions.contains { $0.id.hasSuffix("rollout-7.jsonl") && $0.state == .completed } }
        f.advance(1)
        try f.append(seventh, doneB)
        await service.refreshNow()
        try f.append(first, done)
        await service.refreshNow()
        await service.stop()

        // 第一个会话最后结束，收到它的事件时，之前两个提醒都应已进入记录。
        let deadline = ContinuousClock.now + .seconds(2)
        while await flashes.events.last?.sessionID.hasSuffix("rollout-1.jsonl") != true, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        let events = await flashes.events
        #expect(events.last?.sessionID.hasSuffix("rollout-1.jsonl") == true)
        #expect(events.filter { $0.sessionID.hasSuffix("rollout-7.jsonl") }.map(\.completedAt)
                == [firstCompletion, secondCompletion])
    }

    @Test("已知日志追加时发现尚未监听的日期、空项目首个文件和延迟生成的 transcript",
          arguments: [AgentSource.claude, .codex, .antigravity])
    func newConversationInUnwatchedDirectory(source: AgentSource) async throws {
        let f = RefreshFixture()
        let active = f.rollout("active")
        try f.write(active, started)
        let target: URL
        let existing: URL
        let content: String
        switch source {
        case .claude:
            existing = f.claude.appendingPathComponent("empty")
            target = existing.appendingPathComponent("new.jsonl")
            content = #"{"type":"user","uuid":"user-a"}"# + "\n" +
                #"{"type":"assistant","uuid":"assistant-a","message":{"stop_reason":"end_turn"}}"#
        case .codex:
            target = f.rollout("new", daysAgo: 4)
            existing = target.deletingLastPathComponent().deletingLastPathComponent()
            content = started + "\n" + done
        case .antigravity:
            existing = f.anti.appendingPathComponent("conversation")
            target = existing.appendingPathComponent(".system_generated/logs/transcript.jsonl")
            content = #"{"type":"PLANNER_RESPONSE","step_index":6,"status":"DONE"}"#
        }
        // 先创建父目录，让新增文件不依赖监控根目录本身的写入事件。
        try FileManager.default.createDirectory(at: existing, withIntermediateDirectories: true)
        let service = f.service()
        let flashes = Flashes()
        let reader = Task { for await event in service.completionFlashStream { await flashes.record(event) } }
        defer { reader.cancel() }
        await service.updateSettings(.init(antigravityEnabled: true))
        await service.start()
        #expect(service.debugResourceState().snapshot.sessions.count == 1)
        f.advance(1)
        try f.write(target, content)
        try f.append(active, #"{"type":"turn_context","payload":{"model":"ack"}}"#)
        try await wait(service) { $0.sessions.contains { $0.modelName == "ack" } }
        let snapshot = service.debugResourceState().snapshot
        let completed = snapshot.sessions.first {
            $0.source == source && $0.id.hasSuffix("/" + target.lastPathComponent)
        }
        #expect(completed?.state == .completed)
        await service.stop()
        let deadline = ContinuousClock.now + .seconds(1)
        while await flashes.events.isEmpty, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        let events = await flashes.events
        #expect(events.count == 1 && events.first?.sessionID == completed?.id)
    }

    @Test("定时发现能找回旧目录中重新活跃但不在前六的会话")
    func previouslyUnwatchedConversation() async throws {
        let f = RefreshFixture()
        for i in 0..<6 { try f.write(f.rollout("active\(i)"), started, age: Double(i)) }
        let old = f.rollout("old", daysAgo: 8)
        try f.write(old, started, age: 10)
        let service = f.service(interval: 0.15)
        await service.start()
        let initial = service.debugResourceState().snapshot
        #expect(initial.sessions.count == 6 && !initial.sessions.contains { $0.id.hasSuffix("rollout-old.jsonl") })
        f.advance(1)
        try f.append(old, usage)
        try await wait(service) {
            $0.sessions.count == 6 && $0.primarySessionID?.hasSuffix("rollout-old.jsonl") == true &&
                $0.displayedQuotaPercent == 45
        }
        await service.stop()
    }

    @Test("追加时过期会话退出，跨日时移除第十一天的日志", arguments: [false, true])
    func expiry(midnight: Bool) async throws {
        let f = RefreshFixture()
        if midnight {
            let end = try #require(Calendar.current.dateInterval(of: .day, for: f.now)?.end)
            f.advance(end.timeIntervalSince(f.now) - 5)
        }
        let active = f.rollout("active")
        try f.write(active, started)
        try f.write(f.rollout("old", daysAgo: 9), started, age: midnight ? 2 : 43_199)
        let service = f.service()
        await service.start()
        #expect(service.debugResourceState().snapshot.sessions.count == 2)
        f.advance(10)
        try f.append(active, usage)
        try await wait(service) { $0.sessions.count == 1 && $0.displayedQuotaPercent == 45 }
        await service.stop()
    }
}
