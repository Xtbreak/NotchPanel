import Foundation
import NotchPanelCore

/// Confined to LiveAgentMonitorService's serial queue, including timer callbacks.
final class AgentQuotaScheduler {
    private struct Schedule {
        var lastAttemptAt: Date
        var nextDueAt: Date?
        var lastPace: QuotaRefreshPace?
        var wasRunning = false
    }

    private let queue: DispatchQueue
    private let drawSpread: @Sendable (TimeInterval) -> TimeInterval
    private let completionFollowUpDelay: TimeInterval
    private var schedules: [AgentSource: Schedule] = [:]
    private var timer: DispatchSourceTimer?
    private var armedDate: Date?
    var isTimerActive: Bool { timer != nil }

    init(queue: DispatchQueue,
         drawSpread: @escaping @Sendable (TimeInterval) -> TimeInterval = { $0 > 0 ? Double.random(in: 0...$0) : 0 },
         completionFollowUpDelay: TimeInterval = 3) {
        self.queue = queue
        self.drawSpread = drawSpread
        self.completionFollowUpDelay = completionFollowUpDelay
    }

    func enable(_ source: AgentSource, lastAttemptAt: Date?, now: Date) {
        schedules[source] = Schedule(lastAttemptAt: lastAttemptAt ?? now)
    }

    func disable(_ source: AgentSource) {
        schedules[source] = nil
    }

    func cancelAll() {
        schedules.removeAll()
        cancelTimer()
    }

    func nextScheduledDate(for source: AgentSource) -> Date? {
        schedules[source]?.nextDueAt
    }

    func isDue(_ source: AgentSource, at now: Date) -> Bool {
        guard let due = nextScheduledDate(for: source) else { return false }
        return due <= now
    }

    private func nextDate(from anchor: Date, pace: QuotaRefreshPace, running: Bool) -> Date? {
        guard let step = running ? pace.runningIntervalSeconds : pace.intervalSeconds else { return nil }
        let limit = pace.maxSpreadSeconds
        let spread = pace.spread ? min(limit, max(0, drawSpread(limit))) : 0
        return anchor.addingTimeInterval(step + spread)
    }

    func recordAttempt(for source: AgentSource, at date: Date, pace: QuotaRefreshPace, isRunning: Bool) {
        guard schedules[source] != nil else { return }
        schedules[source] = Schedule(lastAttemptAt: date,
                                     nextDueAt: nextDate(from: date, pace: pace, running: isRunning),
                                     lastPace: pace, wasRunning: isRunning)
    }

    func update(_ source: AgentSource, pace: QuotaRefreshPace, isRunning: Bool, completed: Bool,
                observedAt: Date?, now: Date) {
        guard var state = schedules[source] else { return }
        let finished = completed || (state.wasRunning && !isRunning)
        let began = !state.wasRunning && isRunning
        var recompute = state.lastPace != pace
        if let observedAt, observedAt <= now, observedAt > state.lastAttemptAt {
            state.lastAttemptAt = observedAt
            recompute = true
        }
        state.lastPace = pace
        state.wasRunning = isRunning
        let anchor = state.lastAttemptAt
        if pace.every == .manual {
            state.nextDueAt = nil
        } else {
            let earliest = anchor.addingTimeInterval(pace.spacingSeconds)
            if recompute {
                state.nextDueAt = nextDate(from: anchor, pace: pace, running: isRunning)
            } else if began, let due = state.nextDueAt, due > now,
                      let accelerated = nextDate(from: anchor, pace: pace, running: true) {
                state.nextDueAt = min(due, max(earliest, accelerated))
            }
            if finished, let due = state.nextDueAt {
                let followUp = now.addingTimeInterval(completionFollowUpDelay)
                state.nextDueAt = min(due, max(earliest, followUp))
            }
        }
        schedules[source] = state
    }

    func arm(now: Date, isRefreshing: (AgentSource) -> Bool, onDue: @escaping @Sendable () -> Void) {
        let earliest = schedules.compactMap { source, state in
            isRefreshing(source) ? nil : state.nextDueAt
        }.min()
        // Repeated log events must not keep pushing an imminent deadline out by one second.
        guard earliest != armedDate else { return }
        cancelTimer()
        guard let earliest else { return }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + max(1.0, earliest.timeIntervalSince(now)))
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            self.cancelTimer()
            onDue()
        }
        self.timer = timer
        armedDate = earliest
        timer.activate()
    }

    private func cancelTimer() {
        timer?.cancel()
        timer = nil
        armedDate = nil
    }

    deinit { timer?.cancel() }
}
