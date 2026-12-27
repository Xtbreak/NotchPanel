import Foundation
import NotchPanelCore
@testable import NotchPanelBackend
import Testing

private final class PausedClaude: @unchecked Sendable {
    private let lock = NSLock()
    private var calls = 0
    var count: Int { lock.withLock { calls } }
    let release = DispatchSemaphore(value: 0)

    func answer(_ request: CLIRequest) throws -> Data {
        guard request.name == "claude" else { throw QuotaError.invalid }
        let first = lock.withLock {
            calls += 1
            return calls == 1
        }
        if first {
            guard release.wait(timeout: .now() + 5) == .success else { throw QuotaError.invalid }
            return Data(#"{"type":"control_response","response":{"response":{"rate_limits_available":false}}}"#.utf8)
        }
        guard request.arguments == ["auth", "status", "--json"] else { throw QuotaError.invalid }
        return Data(#"{"loggedIn":false}"#.utf8)
    }
}

@Suite struct MonitorReliabilityTests {
    private let start = #"{"type":"event_msg","payload":{"type":"task_started","turn_id":"a"}}"#
    private let done = #"{"type":"event_msg","payload":{"type":"task_complete","turn_id":"a"}}"#

    private func tempFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private func append(_ url: URL, _ text: String) throws -> LogFile {
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(text.utf8))
        return try #require(LogFile(url))
    }

    @Test func incompleteFinalRowIsRetriedWithoutReplayingPreviousRows() throws {
        let folder = try tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("fixture.jsonl")
        try Data().write(to: url)
        let empty = CodexLogAdapter.parse(try #require(LogFile(url)))
        #expect(empty.cursor?.nextLine == 0)
        let first = start + "\n"
        let partial = try append(url, first + String(done.dropLast(4)))
        let running = CodexLogAdapter.parse(partial, previous: empty)
        #expect(running.cursor?.nextLine == first.utf8.count)
        #expect(running.state == .running)
        let finished = try append(url, String(done.suffix(4)))
        let last = CodexLogAdapter.parse(finished, previous: running)
        #expect(last.cursor?.nextLine == finished.size)
        #expect(last.completedIDs == ["a"])
        let after = try append(url, "\ninvalid\n" + start + "\n")
        let resumed = CodexLogAdapter.parse(after, previous: last)
        #expect(resumed.completedIDs.isEmpty)
        #expect(resumed.state == .running)
        #expect(resumed.turnID == "a")
    }

    @Test func truncationRewriteRotationAndOversizedLines() throws {
        let folder = try tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("fixture.jsonl")
        try Data((start + "\n").utf8).write(to: url)
        let old = CodexLogAdapter.parse(try #require(LogFile(url)))
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.truncate(atOffset: 0)
        try handle.write(contentsOf: Data("{}\n".utf8))
        let short = CodexLogAdapter.parse(try #require(LogFile(url)), previous: old)
        #expect(short.turnID == nil)
        let new = try append(url, String(repeating: "{}\n", count: 50))
        #expect(new.inode == old.file.inode)
        let rewritten = CodexLogAdapter.parse(new, previous: old)
        #expect(rewritten.turnID == nil)
        try Data((String(repeating: "{}\n", count: 60) + start + "\n").utf8).write(to: url, options: .atomic)
        let rotated = try #require(LogFile(url))
        #expect(rotated.inode != new.inode)
        let running = CodexLogAdapter.parse(rotated, previous: rewritten)
        #expect(running.turnID == "a")
        let huge = try append(url, String(repeating: "x", count: 530_000))
        let skipped = CodexLogAdapter.parse(huge, previous: running)
        #expect(skipped.cursor?.skippingOversizedLine == true)
        let next = CodexLogAdapter.parse(try append(url, done + "\n" + start + "\n"), previous: skipped)
        #expect(next.completedIDs.isEmpty)
        #expect(next.state == .running)
    }

    @Test func alternativeFormatsPreserveTurnAndUsage() throws {
        let folder = try tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("fixture.jsonl")
        try Data(#"{"type":"user","uuid":"b","message":{"content":"test"}}"#.utf8).write(to: url)
        let claude = ClaudeLogAdapter.parse(try #require(LogFile(url)))
        let reply = #"{"type":"assistant","message":{"stop_reason":"end_turn","usage":{"input_tokens":38}}}"#
        let full = ClaudeLogAdapter.parse(try append(url, "\n" + reply), previous: claude)
        #expect(full.completedTurnID == "b")
        #expect(full.used == 38)
        try Data(#"{"type":"PLANNER_RESPONSE","model":"gemini","input_tokens":23}"#.utf8).write(to: url)
        let agy = AntigravityLogAdapter.parse(try #require(LogFile(url)))
        let end = #"{"type":"PLANNER_RESPONSE","status":"DONE","step_index":12}"#
        let result = AntigravityLogAdapter.parse(try append(url, "\n" + end), previous: agy)
        #expect(result.completedTurnID == "step_12")
        #expect(result.used == 23 && result.window == 1_000_000)
    }

    @Test func customRootsAreOfflineAndIsolatedByDefault() async throws {
        let folder = try tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let monitor = LiveAgentMonitorService(codexRoot: folder, claudeRoot: folder, antigravityRoot: folder)
        await monitor.start()
        #expect(!monitor.debugResourceState().listening)
        #expect(await monitor.refreshQuota(for: .claude) == "测试环境未启用命令行查询")
        let stamp = Int(Date().timeIntervalSince1970 * 1000)
        let config = #"{"oauthAccount":{"accountUuid":"test"},"cachedUsageUtilization":{"accountUuid":"test","fetchedAtMs":\#(stamp),"utilization":{"five_hour":{"utilization":32}}}}"#
        try Data(config.utf8).write(to: folder.appendingPathComponent(".claude.json"))
        await monitor.refreshNow()
        #expect(monitor.debugResourceState().snapshot.status(for: .claude)?.fiveHourQuota?.usedPercent == 32)
        await monitor.stop()
    }

    enum Exit: CaseIterable { case normal, disableSource, disableAll, stop, cancel }

    @Test(arguments: Exit.allCases)
    func pauseEndsBeforeFollowUp(_ mode: Exit) async throws {
        let folder = try tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let command = PausedClaude()
        defer { command.release.signal() }
        let monitor = LiveAgentMonitorService(codexRoot: folder, claudeRoot: folder, antigravityRoot: folder,
                                              cacheDirectory: folder, cliRunner: CLIRunner(command.answer))
        await monitor.start()
        let request = Task { await monitor.refreshQuota(for: .claude) }
        for _ in 0..<200 where command.count == 0 { try await Task.sleep(for: .milliseconds(10)) }
        #expect(command.count == 1)
        let start = ContinuousClock.now
        switch mode {
        case .normal: command.release.signal()
        case .disableSource: await monitor.updateSettings(.init(claudeEnabled: false))
        case .disableAll: await monitor.updateSettings(.init(enabled: false))
        case .stop: await monitor.stop()
        case .cancel: request.cancel()
        }
        let message = await request.value
        #expect(start.duration(to: .now) < .seconds(3))
        #expect(command.count == (mode == .normal ? 2 : 1))
        if mode == .normal {
            #expect(message == "Claude 未登录")
        } else {
            #expect(message == (mode == .cancel ? "已取消刷新" : "该来源已停用"))
            #expect(AgentQuotaCache.loadMetadata(.claude, from: folder, now: Date()) == nil)
        }
        await monitor.stop()
        let state = monitor.debugResourceState()
        #expect(!state.quotaTimerActive && !state.timerActive && state.watcherCount == 0)
    }
}

extension MonitorReliabilityTests {
    @Test("同一文件原地重写并保留相同尾部时重建状态") func identicalTailAfterRewrite() throws {
        let folder = try tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("fixture.jsonl")
        let first = start + "\n" + String(repeating: "{}\n", count: 100)
        try Data(first.utf8).write(to: url)
        let old = CodexLogAdapter.parse(try #require(LogFile(url)))
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.truncate(atOffset: 0)
        try handle.write(contentsOf: Data((first.replacingOccurrences(of:"\"a\"",with: "\"b\"")+"{}\n").utf8))
        let next = try #require(LogFile(url))
        let incremental = CodexLogAdapter.parse(next, previous: old)
        let reference = CodexLogAdapter.parse(next)
        #expect(incremental.turnID == reference.turnID)
    }
}
