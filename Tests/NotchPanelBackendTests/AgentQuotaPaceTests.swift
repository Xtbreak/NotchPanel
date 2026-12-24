import Foundation
import Testing
import NotchPanelCore
@testable import NotchPanelBackend

private final class PaceFixture: @unchecked Sendable {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let epoch = Date(timeIntervalSince1970: 1_800_000_000)
    private let lock = NSLock()
    private var offset: TimeInterval = 0
    private var commands: [String] = []
    private var failing = false

    var now: Date { lock.withLock { at(offset) } }
    var calls: [String] { lock.withLock { commands } }
    func at(_ seconds: TimeInterval) -> Date { epoch.addingTimeInterval(seconds) }
    func jump(to seconds: TimeInterval) { lock.withLock { offset = seconds } }
    func failCommands(_ fail: Bool = true) { lock.withLock { failing = fail } }

    private func reply(_ command: CLIRequest) throws -> Data {
        let fail = lock.withLock {
            commands.append(command.name)
            return failing
        }
        if fail { throw QuotaError.invalid }
        switch command.name {
        case "codex":
            return Data(#"{"id":2,"result":{"rateLimitsByLimitId":{"codex":{"primary":{"usedPercent":24},"secondary":{"usedPercent":57}},"extra":{"primary":{"usedPercent":33}}}}}"#.utf8)
        case "claude":
            return Data(#"{"type":"control_response","response":{"response":{"rate_limits_available":true,"rate_limits":{"five_hour":{"utilization":35}}}}}"#.utf8)
        case "agy":
            return Data(#"{"status":"SUCCESS","command":{"name":"usage","data":{"groups":[{"buckets":[{"id":"gemini-5h","remaining_fraction":0.25}]}]}}}"#.utf8)
        default:
            Issue.record("意外命令")
            throw QuotaError.invalid
        }
    }

    func service(spread: TimeInterval = 45, runner: CLIRunner? = nil) -> LiveAgentMonitorService {
        LiveAgentMonitorService(codexRoot: root.appendingPathComponent("codex"),
            claudeRoot: root.appendingPathComponent("claude"), antigravityRoot: root.appendingPathComponent("agy"),
            claudeStatuslinePort: nil, discoveryIntervalSeconds: 3600, now: { self.now }, cacheDirectory: root,
            claudeGlobalConfigURL: root.appendingPathComponent(".claude.json"),
            cliRunner: runner ?? CLIRunner { try self.reply($0) }, codexHome: root,
            drawSpread: { min($0, spread) })
    }

    func write(_ path: String, _ text: String) throws {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data((text + "\n").utf8).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: url.path)
    }

    func rollout(_ text: String, name: String = "a") throws {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy/MM/dd"
        try write("codex/" + formatter.string(from: now) + "/rollout-\(name).jsonl", text)
    }

    deinit { try? FileManager.default.removeItem(at: root) }
}

@Suite struct AgentQuotaPaceTests {
    private let onlyCodex = AgentMonitorSettings(claudeEnabled: false, codexPace: .init(every: .minutes3, spread: false))
    private let started = #"{"type":"event_msg","payload":{"type":"task_started","turn_id":"one"}}"#
    private let done = #"{"type":"event_msg","payload":{"type":"task_complete","turn_id":"one"}}"#

    @Test func defaultsAndConcurrentDueSources() async {
        let f = PaceFixture()
        let service = f.service()
        let settings = AgentMonitorSettings(antigravityEnabled: true)
        #expect(settings.codexPace == .init(every: .minutes3, spread: true))
        #expect(settings.claudePace == settings.codexPace)
        #expect(settings.antigravityPace == .init(every: .manual, spread: true))
        await service.updateSettings(settings)
        await service.start()
        #expect(!service.debugResourceState().listening)
        #expect(service.nextScheduledDate(for: .codex) == f.at(225))
        #expect(service.nextScheduledDate(for: .claude) == f.at(225))
        #expect(service.nextScheduledDate(for: .antigravity) == nil)
        f.jump(to: 224)
        await service.runDueScheduledRefreshes()
        #expect(f.calls.isEmpty)
        f.jump(to: 225)
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<4 { group.addTask { await service.runDueScheduledRefreshes() } }
        }
        #expect(f.calls.sorted() == ["claude", "codex"])
        #expect(service.nextScheduledDate(for: .codex) == f.at(450))
        #expect(service.nextScheduledDate(for: .claude) == f.at(450))
        f.jump(to: 36_000)
        await service.runDueScheduledRefreshes()
        #expect(f.calls.sorted() == ["claude", "claude", "codex", "codex"])
        #expect(service.nextScheduledDate(for: .antigravity) == nil)
        await service.stop()
    }

    @Test func settingsRecomputeFromOriginalAnchor() async {
        let f = PaceFixture()
        let service = f.service()
        var settings = AgentMonitorSettings(claudeEnabled: false)
        await service.updateSettings(settings)
        await service.start()
        #expect(service.nextScheduledDate(for: .codex) == f.at(225))
        f.jump(to: 50)
        settings.codexPace.every = .minutes5
        await service.updateSettings(settings)
        #expect(service.nextScheduledDate(for: .codex) == f.at(345))
        await service.updateSettings(onlyCodex)
        #expect(service.nextScheduledDate(for: .codex) == f.at(180))
        f.jump(to: 179)
        await service.runDueScheduledRefreshes()
        #expect(f.calls.isEmpty)
        f.jump(to: 180)
        await service.runDueScheduledRefreshes()
        #expect(f.calls == ["codex"])
        #expect(service.nextScheduledDate(for: .codex) == f.at(360))
        await service.stop()
    }

    @Test(arguments: [20, 80]) func runningAndCompletion(finish: Int) async throws {
        let f = PaceFixture()
        let service = f.service()
        await service.updateSettings(onlyCodex)
        await service.start()
        f.jump(to: 10)
        try f.rollout(started)
        await service.refreshNow()
        #expect(service.nextScheduledDate(for: .codex) == f.at(120))
        f.jump(to: Double(finish))
        try f.rollout(started + "\n" + done)
        await service.refreshNow()
        let due = max(60, Double(finish) + 3)
        #expect(service.nextScheduledDate(for: .codex) == f.at(due))
        f.jump(to: due - 1)
        await service.runDueScheduledRefreshes()
        #expect(f.calls.isEmpty)
        f.jump(to: due)
        await service.runDueScheduledRefreshes()
        #expect(f.calls == ["codex"])
        #expect(service.nextScheduledDate(for: .codex) == f.at(due + 180))
        await service.stop()
    }

    @Test func completionWhileAnotherSessionRuns() async throws {
        let f = PaceFixture()
        try f.rollout(started)
        let service = f.service()
        await service.updateSettings(onlyCodex)
        await service.start()
        f.jump(to: 70)
        try f.rollout(done, name: "b")
        await service.refreshNow()
        #expect(service.nextScheduledDate(for: .codex) == f.at(73))
        f.jump(to: 73)
        await service.runDueScheduledRefreshes()
        #expect(service.nextScheduledDate(for: .codex) == f.at(193))
        await service.stop()
    }

    @Test func passiveReadingsDeferBothCommands() async throws {
        let f = PaceFixture()
        let service = f.service(spread: 0)
        await service.start()
        f.jump(to: 180)
        let stamp = Int(f.at(170).timeIntervalSince1970)
        try f.rollout(#"{"timestamp":\#(stamp),"type":"event_msg","payload":{"type":"token_count","rate_limits":{"primary":{"usedPercent":17}}}}"#)
        try f.write(".claude.json", #"{"oauthAccount":{"accountUuid":"x"},"cachedUsageUtilization":{"accountUuid":"x","fetchedAtMs":\#((stamp + 5) * 1000),"utilization":{"five_hour":{"utilization":22}}}}"#)
        await service.runDueScheduledRefreshes()
        #expect(f.calls.isEmpty)
        #expect(service.nextScheduledDate(for: .codex) == f.at(350))
        #expect(service.nextScheduledDate(for: .claude) == f.at(355))
        f.jump(to: 350)
        await service.runDueScheduledRefreshes()
        #expect(f.calls == ["codex"])
        f.jump(to: 355)
        await service.runDueScheduledRefreshes()
        #expect(f.calls == ["codex", "claude"])
        await service.stop()
    }

    @Test func antigravityRequiresExplicitOptIn() async {
        let f = PaceFixture()
        let service = f.service()
        var settings = AgentMonitorSettings(codexEnabled: false, claudeEnabled: false, antigravityEnabled: true)
        await service.updateSettings(settings)
        await service.start()
        #expect(!service.debugResourceState().quotaTimerActive)
        settings.antigravityPace.every = .minutes15
        await service.updateSettings(settings)
        #expect(service.debugResourceState().quotaTimerActive)
        #expect(service.nextScheduledDate(for: .antigravity) == f.at(945))
        f.jump(to: 944)
        await service.runDueScheduledRefreshes()
        #expect(f.calls.isEmpty)
        f.jump(to: 945)
        await service.runDueScheduledRefreshes()
        #expect(f.calls == ["agy"])
        #expect(service.nextScheduledDate(for: .antigravity) == f.at(1890))
        settings.antigravityPace.every = .manual
        await service.updateSettings(settings)
        #expect(service.nextScheduledDate(for: .antigravity) == nil)
        #expect(!service.debugResourceState().quotaTimerActive)
        f.jump(to: 36_000)
        await service.runDueScheduledRefreshes()
        #expect(f.calls == ["agy"])
        #expect(await service.refreshQuota(for: .antigravity) == nil)
        #expect(f.calls == ["agy", "agy"])
        #expect(service.nextScheduledDate(for: .antigravity) == nil)
        await service.stop()
    }

    @Test(arguments: [true, false]) func failedAttemptSurvivesRestart(withReading: Bool) async throws {
        let f = PaceFixture()
        let service = f.service()
        await service.updateSettings(onlyCodex)
        await service.start()
        if withReading {
            #expect(await service.refreshQuota(for: .codex) == nil)
            #expect(AgentQuotaCache.load(.codex, from: f.root, now: f.now)?.triedAt == f.at(0))
        }
        let original = AgentQuotaCache.load(.codex, from: f.root, now: f.now)
        f.failCommands()
        f.jump(to: 180)
        await service.runDueScheduledRefreshes()
        #expect(service.nextScheduledDate(for: .codex) == f.at(360))
        #expect(AgentQuotaCache.loadMetadata(.codex, from: f.root, now: f.now) == f.at(180))
        let cached = AgentQuotaCache.load(.codex, from: f.root, now: f.now)
        if withReading {
            let reading = try #require(cached)
            #expect(reading.observedAt == f.at(0))
            #expect(reading.triedAt == f.at(180))
            #expect(reading.fiveHour == original?.fiveHour && reading.weekly == original?.weekly)
            #expect(reading.pools == original?.pools && !reading.pools.isEmpty)
        } else {
            #expect(cached == nil)
        }
        await service.stop()
        f.jump(to: 230)
        f.failCommands(false)
        let restarted = f.service()
        await restarted.updateSettings(onlyCodex)
        await restarted.start()
        #expect(restarted.nextScheduledDate(for: .codex) == f.at(360))
        let status = restarted.debugResourceState().snapshot.status(for: .codex)
        #expect(status?.lastUpdatedAt == original?.observedAt)
        #expect(status?.fiveHourQuota == original?.fiveHour)
        f.jump(to: 359)
        await restarted.runDueScheduledRefreshes()
        #expect(f.calls.count == (withReading ? 2 : 1))
        f.jump(to: 360)
        await restarted.runDueScheduledRefreshes()
        #expect(f.calls.count == (withReading ? 3 : 2))
        #expect(AgentQuotaCache.loadMetadata(.codex, from: f.root, now: f.now) == f.at(360))
        await restarted.stop()
    }

    @Test func legacyCacheFallsBackToObservation() async throws {
        let f = PaceFixture()
        let quotas = LogQuotas(five: .init(kind: .fiveHour, usedPercent: 12))
        try AgentQuotaCache(.codex, at: f.now, quotas: quotas).save(to: f.root)
        f.jump(to: 100)
        let reading = try #require(AgentQuotaCache.load(.codex, from: f.root, now: f.now))
        #expect(reading.triedAt == nil && reading.lastAttemptAt == f.at(0))
        let service = f.service()
        await service.updateSettings(onlyCodex)
        await service.start()
        #expect(service.nextScheduledDate(for: .codex) == f.at(180))
        #expect(f.calls.isEmpty)
        await service.stop()
    }

    @Test func disablingAndStoppingReleaseTimers() async {
        let f = PaceFixture()
        let service = f.service()
        await service.updateSettings(onlyCodex)
        await service.start()
        for disabled in [AgentMonitorSettings(codexEnabled: false, claudeEnabled: false),
                         AgentMonitorSettings(enabled: false), nil] {
            #expect(service.debugResourceState().quotaTimerActive)
            if let disabled { await service.updateSettings(disabled) }
            else { await service.stop() }
            #expect(!service.debugResourceState().timerActive)
            #expect(service.nextScheduledDate(for: .codex) == nil)
            f.jump(to: f.now.timeIntervalSince(f.at(0)) + 3600)
            await service.runDueScheduledRefreshes()
            #expect(f.calls.isEmpty)
            if disabled != nil { await service.updateSettings(onlyCodex) }
        }
    }

    @Test func staleResultCannotAffectReenabledSource() async {
        let f = PaceFixture()
        let entered = AsyncStream<Void>.makeStream()
        let release = DispatchSemaphore(value: 0)
        let service = f.service(runner: CLIRunner { _ in
            entered.continuation.yield(())
            guard release.wait(timeout: .now() + 5) == .success else { throw QuotaError.invalid }
            return Data(#"{"id":2,"result":{"rateLimits":{"primary":{"usedPercent":29}}}}"#.utf8)
        })
        await service.updateSettings(onlyCodex)
        await service.start()
        let request = Task { await service.refreshQuota(for: .codex) }
        var iterator = entered.stream.makeAsyncIterator()
        _ = await iterator.next()
        f.jump(to: 190)
        await service.runDueScheduledRefreshes()
        await service.updateSettings(.init(enabled: false))
        await service.updateSettings(onlyCodex)
        f.jump(to: 200)
        release.signal()
        #expect(await request.value != nil)
        #expect(AgentQuotaCache.loadMetadata(.codex, from: f.root, now: f.now) == nil)
        #expect(service.nextScheduledDate(for: .codex) == f.at(370))
        #expect(service.debugResourceState().snapshot.displayedQuotaPercent == nil)
        await service.stop()
    }
}
