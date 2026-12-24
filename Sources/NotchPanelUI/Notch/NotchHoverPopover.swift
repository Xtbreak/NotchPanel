import NotchPanelCore
import SwiftUI

/// 鼠标悬停刘海时在下方轻弹的近黑石墨状态气泡：
/// 单一信息源无重复呈现：环标与来源、5小时/周额度独立进度条及重置时间、当前项目与模型。
public struct NotchHoverPopoverView: View {
    public let snapshot: AgentMonitorSnapshot
    public let barSlots: [AgentQuotaBarSlot]
    public let isAIMonitorEnabled: Bool
    public let isRecording: Bool
    public let recordingSourceMode: AudioSourceMode
    public let recordingElapsed: TimeInterval
    public let refreshingSources: Set<AgentSource>
    public let onRefreshQuota: ((AgentSource) -> Void)?
    public let onOpenWorkspace: () -> Void

    public init(
        snapshot: AgentMonitorSnapshot,
        barSlots: [AgentQuotaBarSlot],
        isAIMonitorEnabled: Bool,
        isRecording: Bool,
        recordingSourceMode: AudioSourceMode,
        recordingElapsed: TimeInterval,
        refreshingSources: Set<AgentSource> = [],
        onRefreshQuota: ((AgentSource) -> Void)? = nil,
        onOpenWorkspace: @escaping () -> Void
    ) {
        self.snapshot = snapshot
        self.barSlots = barSlots
        self.isAIMonitorEnabled = isAIMonitorEnabled
        self.isRecording = isRecording
        self.recordingSourceMode = recordingSourceMode
        self.recordingElapsed = recordingElapsed
        self.refreshingSources = refreshingSources
        self.onRefreshQuota = onRefreshQuota
        self.onOpenWorkspace = onOpenWorkspace
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if isRecording {
                HStack(spacing: 8) {
                    Circle()
                        .fill(NotchTheme.recordingAmber)
                        .frame(width: 6, height: 6)
                    Text("录音中 · \(recordingSourceMode.shortBadge)")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(NotchTheme.recordingAmber)
                    Spacer()
                    Text(NotchFormatters.clockDuration(recordingElapsed))
                        .font(.system(size: 11, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(NotchTheme.textSecondary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(NotchTheme.recordingAmber.opacity(0.11), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            }

            if !isAIMonitorEnabled {
                Text("AI 监控已关闭")
                    .font(.system(size: 11.5))
                    .foregroundStyle(NotchTheme.textSecondary)
            } else if barSlots.isEmpty {
                Text("未选择额度监控来源")
                    .font(.system(size: 11.5))
                    .foregroundStyle(NotchTheme.textSecondary)
            } else {
                VStack(spacing: 7) {
                    ForEach(displayedStatuses) { status in
                        sourceDetailCard(status)
                    }
                }
            }
        }
        .padding(10)
        .frame(width: 320)
        .background {
            ZStack {
                VisualEffectView(material: .hudWindow, blendingMode: .behindWindow)
                NotchTheme.popoverGraphite.opacity(0.95)
            }
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(NotchTheme.hairlineBorder, lineWidth: 0.75)
        }
        .onTapGesture {
            onOpenWorkspace()
        }
    }

    private var displayedStatuses: [AgentSourceConnectionStatus] {
        let enabledSources = barSlots.map(\.source)
        let extra = AgentSource.quotaSupportedSources.filter { src in
            !enabledSources.contains(src) && snapshot.status(for: src)?.state != .disabled && snapshot.status(for: src) != nil
        }
        return (enabledSources + extra).map { source in
            snapshot.status(for: source) ?? AgentSourceConnectionStatus(
                source: source,
                state: .waitingSession,
                summary: "检测中"
            )
        }
    }

    @ViewBuilder
    private func sourceDetailCard(_ status: AgentSourceConnectionStatus) -> some View {
        let slot = barSlots.first(where: { $0.source == status.source })
        let latestSession = snapshot.sessions.first(where: { $0.source == status.source })
        let ringTag: String? = barSlots.count > 1 ? slot?.position.shortLabel : nil
        let remainingPercent = status.latestQuotaPercent.map { max(0, min(100, 100 - $0)) }
        let primaryColor = remainingPercent.map { NotchTheme.quotaColor(remainingPercent: $0) } ?? NotchTheme.textTertiary

        VStack(alignment: .leading, spacing: 9) {
            // 1. 头部：环标 + 来源名 + 右侧实时状态（不重复百分比）
            HStack(spacing: 6) {
                if let slot {
                    ringSlotGlyph(slot: slot, color: primaryColor)
                } else {
                    Circle()
                        .fill(NotchTheme.connectionColor(for: status.state))
                        .frame(width: 6.5, height: 6.5)
                }

                Text(status.source.displayName)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(NotchTheme.textPrimary)

                if let ringTag {
                    Text(ringTag)
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(NotchTheme.textSecondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(Color.white.opacity(0.08), in: Capsule())
                }

                Spacer(minLength: 4)

                statusBadge(status: status, session: latestSession)

                if let onRefreshQuota {
                    let isRefreshing = refreshingSources.contains(status.source)
                    Button {
                        onRefreshQuota(status.source)
                    } label: {
                        Group {
                            if isRefreshing {
                                ProgressView()
                                    .controlSize(.mini)
                                    .scaleEffect(0.62)
                            } else {
                                Image(systemName: "arrow.clockwise")
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .foregroundStyle(NotchTheme.textSecondary)
                            }
                        }
                        .frame(width: 20, height: 20)
                        .background(Color.white.opacity(0.06), in: Circle())
                        .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .disabled(isRefreshing)
                    .help("手动刷新 \(status.source.displayName) 额度")
                }
            }

            // 2. 额度明细：5小时额度与周额度独立进度条 + 重置时间
            let quotaRows = resolvedQuotaRows(status: status, session: latestSession)
            if !quotaRows.isEmpty {
                VStack(spacing: 7) {
                    ForEach(quotaRows) { row in
                        quotaProgressRow(row)
                    }
                }
            } else {
                Text(status.summary)
                    .font(.system(size: 11))
                    .foregroundStyle(NotchTheme.textSecondary)
            }

            // 3. 当前会话上下文：项目名 + 模型名
            if let session = latestSession,
               (!session.projectName.isEmpty || !session.modelName.isEmpty) {
                Rectangle()
                    .fill(NotchTheme.subtleBorder)
                    .frame(height: 0.5)

                HStack(spacing: 8) {
                    if !session.projectName.isEmpty {
                        HStack(spacing: 4) {
                            Image(systemName: "folder")
                                .font(.system(size: 9.5))
                                .foregroundStyle(NotchTheme.textTertiary)
                            Text(session.projectName)
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(NotchTheme.textSecondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }

                    Spacer(minLength: 6)

                    if !session.modelName.isEmpty {
                        Text(session.modelName)
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .foregroundStyle(NotchTheme.textTertiary)
                            .lineLimit(1)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 4.5, style: .continuous))
                    }
                }
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9.5)
        .obsidianCard(cornerRadius: 10)
    }

    @ViewBuilder
    private func statusBadge(status: AgentSourceConnectionStatus, session: AgentSessionSnapshot?) -> some View {
        if status.state == .connected, let session {
            let isRunning = session.state == .running
            HStack(spacing: 4.5) {
                Circle()
                    .fill(isRunning ? NotchTheme.contextNormal : NotchTheme.textTertiary.opacity(0.65))
                    .frame(width: 5, height: 5)
                Text(isRunning ? "运行中" : Self.relativeUpdateLabel(session.state, updatedAt: session.updatedAt))
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(isRunning ? NotchTheme.contextNormal : NotchTheme.textTertiary)
            }
        } else {
            HStack(spacing: 4.5) {
                Circle()
                    .fill(NotchTheme.connectionColor(for: status.state))
                    .frame(width: 5, height: 5)
                Text(status.state.displayLabel)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(NotchTheme.connectionColor(for: status.state))
            }
        }
    }

    private struct QuotaRowData: Identifiable {
        let id: String
        let title: String
        let remainingPercent: Double
        let resetText: String?
    }

    private func resolvedQuotaRows(
        status: AgentSourceConnectionStatus,
        session: AgentSessionSnapshot?
    ) -> [QuotaRowData] {
        if !status.quotaPools.isEmpty && status.source != .claude {
            return status.quotaPools.map { pool in
                QuotaRowData(
                    id: pool.id,
                    title: pool.label,
                    remainingPercent: pool.remainingPercent,
                    resetText: pool.resetsAt.map { Self.formatResetTime($0) }
                )
            }
        }
        var rows: [QuotaRowData] = []
        if let five = status.fiveHourQuota ?? session?.fiveHourQuota {
            rows.append(QuotaRowData(
                id: "5h",
                title: "5 小时额度",
                remainingPercent: five.remainingPercent,
                resetText: five.resetsAt.map { Self.formatResetTime($0) }
            ))
        }
        if let weekly = status.weeklyQuota ?? session?.weeklyQuota {
            rows.append(QuotaRowData(
                id: "weekly",
                title: "周额度",
                remainingPercent: weekly.remainingPercent,
                resetText: weekly.resetsAt.map { Self.formatResetTime($0) }
            ))
        }
        if status.source == .claude && !status.quotaPools.isEmpty {
            rows.append(contentsOf: status.quotaPools.map { pool in
                QuotaRowData(
                    id: pool.id,
                    title: pool.label,
                    remainingPercent: pool.remainingPercent,
                    resetText: pool.resetsAt.map { Self.formatResetTime($0) }
                )
            })
        }
        if rows.isEmpty, let used = status.latestQuotaPercent {
            rows.append(QuotaRowData(
                id: "fallback",
                title: status.latestQuotaLabel ?? "剩余额度",
                remainingPercent: max(0, min(100, 100 - used)),
                resetText: nil
            ))
        }
        return rows
    }

    private func quotaProgressRow(_ row: QuotaRowData) -> some View {
        let color = NotchTheme.quotaColor(remainingPercent: row.remainingPercent)
        let ratio = max(0, min(1, row.remainingPercent / 100.0))
        return VStack(alignment: .leading, spacing: 4.5) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(row.title)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(NotchTheme.textSecondary)

                if let resetText = row.resetText {
                    Text(resetText)
                        .font(.system(size: 10))
                        .foregroundStyle(NotchTheme.textTertiary)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                Text("\(Int(row.remainingPercent.rounded()))%")
                    .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(color)
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule(style: .continuous)
                        .fill(Color.white.opacity(0.08))
                    if ratio > 0 {
                        Capsule(style: .continuous)
                            .fill(color)
                            .frame(width: max(5, geo.size.width * CGFloat(ratio)))
                    }
                }
            }
            .frame(height: 4.5)
        }
    }

    @ViewBuilder
    private func ringSlotGlyph(slot: AgentQuotaBarSlot, color: Color) -> some View {
        if barSlots.count == 1 {
            let progress: CGFloat = {
                guard let remaining = slot.remainingPercent else { return 0.14 }
                if remaining <= 0.5 { return 0 }
                return CGFloat(max(0.08, min(1.0, remaining / 100.0)))
            }()
            ZStack {
                Circle().stroke(Color.white.opacity(0.20), lineWidth: 1.9)
                if progress > 0 {
                    Circle()
                        .trim(from: 1 - progress, to: 1)
                        .stroke(color, style: StrokeStyle(lineWidth: 1.9, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
            }
            .frame(width: 12, height: 12)
        } else {
            let isOuter = slot.position == .left
            ZStack {
                Circle()
                    .stroke(isOuter ? color : Color.white.opacity(0.18), lineWidth: isOuter ? 1.8 : 1.1)
                    .frame(width: 12, height: 12)
                Circle()
                    .stroke(isOuter ? Color.white.opacity(0.18) : color, lineWidth: isOuter ? 1.1 : 1.8)
                    .frame(width: 7, height: 7)
            }
            .frame(width: 13, height: 13)
        }
    }

    private static func formatResetTime(_ date: Date, now: Date = Date()) -> String {
        let delta = date.timeIntervalSince(now)
        if delta <= 60 { return "即将重置" }
        if delta < 86_400 {
            let hours = Int(delta) / 3600
            let minutes = (Int(delta) % 3600) / 60
            if hours > 0 {
                return minutes > 0 ? "\(hours)小时\(minutes)分后重置" : "\(hours)小时后重置"
            }
            return "\(minutes)分钟后重置"
        }
        let cal = Calendar.current
        let weekdays = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"]
        let wd = weekdays[max(0, min(6, cal.component(.weekday, from: date) - 1))]
        let hour = cal.component(.hour, from: date)
        let minute = cal.component(.minute, from: date)
        return String(format: "%@ %02d:%02d 重置", wd, hour, minute)
    }

    private static func relativeUpdateLabel(_ state: AgentSessionState, updatedAt: Date, now: Date = Date()) -> String {
        let base = state == .completed ? "已完成" : state.displayLabel
        let delta = max(0, Int(now.timeIntervalSince(updatedAt)))
        if delta < 60 { return "\(base) · 刚刚" }
        if delta < 3600 { return "\(base) · \(delta / 60)分前" }
        if delta < 86_400 { return "\(base) · \(delta / 3600)小时前" }
        return base
    }
}
