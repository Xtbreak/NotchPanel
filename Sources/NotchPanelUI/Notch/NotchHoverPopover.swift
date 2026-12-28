import NotchPanelCore
import SwiftUI

/// 鼠标触碰刘海额度环时弹出的墨岩状态气泡：
/// 无重复汇总行；单来源清爽平铺，多来源独立无阴影分层卡；各额度池独立细进度条与重置时间一目了然。
public struct NotchHoverPopoverView: View {
    public let snapshot: AgentMonitorSnapshot
    public let barSlots: [AgentQuotaBarSlot]
    public let isAIMonitorEnabled: Bool
    public let isRecording: Bool
    public let isRecordingPaused: Bool
    public let recordingSourceMode: AudioSourceMode
    public let recordingElapsed: TimeInterval
    public let refreshingSources: Set<AgentSource>
    public let onRefreshQuota: ((AgentSource) -> Void)?
    public let onOpenWorkspace: () -> Void

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    public init(
        snapshot: AgentMonitorSnapshot,
        barSlots: [AgentQuotaBarSlot],
        isAIMonitorEnabled: Bool,
        isRecording: Bool,
        isRecordingPaused: Bool = false,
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
        self.isRecordingPaused = isRecordingPaused
        self.recordingSourceMode = recordingSourceMode
        self.recordingElapsed = recordingElapsed
        self.refreshingSources = refreshingSources
        self.onRefreshQuota = onRefreshQuota
        self.onOpenWorkspace = onOpenWorkspace
    }

    public var body: some View {
        ViewThatFits(in: .vertical) {
            details.fixedSize(horizontal: false, vertical: true)
            ScrollView { details }
                .notchScroll()
        }
        .frame(maxHeight: 460)
        .frame(width: 324)
        .background {
            ZStack {
                if !reduceTransparency {
                    VisualEffectView(material: .hudWindow, blendingMode: .behindWindow)
                }
                NotchPalette.surface3.opacity(reduceTransparency ? 1.0 : 0.96)
            }
            .clipShape(RoundedRectangle(cornerRadius: NotchRadius.l, style: .continuous))
        }
        .overlay {
            RoundedRectangle(cornerRadius: NotchRadius.l, style: .continuous)
                .strokeBorder(NotchPalette.borderColor(for: contrast, strong: true), lineWidth: 0.75)
        }
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: "打开工作台", onOpenWorkspace)
        .preferredColorScheme(.dark)
    }

    private var details: some View {
        let statuses = displayedStatuses
        let isSingleFlat = statuses.count == 1 && !isRecording

        return VStack(alignment: .leading, spacing: NotchSpace.xs) {
            if isRecording {
                recordingBanner
            }

            if !isAIMonitorEnabled {
                Text("AI 监控已关闭")
                    .font(NotchType.callout)
                    .foregroundStyle(NotchPalette.textSecondary)
                    .padding(NotchSpace.xxs)
            } else if barSlots.isEmpty {
                Text("未选择额度监控来源")
                    .font(NotchType.callout)
                    .foregroundStyle(NotchPalette.textSecondary)
                    .padding(NotchSpace.xxs)
            } else {
                VStack(spacing: NotchSpace.xs) {
                    ForEach(statuses) { status in
                        sourceDetailCard(status, embedded: isSingleFlat)
                    }
                }
            }
        }
        .padding(NotchSpace.sm)
        .contentShape(Rectangle())
        .onTapGesture(perform: onOpenWorkspace)
    }

    private var recordingBanner: some View {
        let tint = isRecordingPaused ? NotchPalette.warning : NotchPalette.recording
        return HStack(spacing: NotchSpace.xs) {
            Image(systemName: isRecordingPaused ? "pause.fill" : "circle.fill")
                .font(.system(size: isRecordingPaused ? 10 : 6))
                .foregroundStyle(tint)
            Text("\(isRecordingPaused ? "已暂停" : "录音中") · \(recordingSourceMode.shortBadge)")
                .font(NotchType.calloutSemibold)
                .foregroundStyle(NotchPalette.textPrimary)
            Spacer()
            Text(NotchFormatters.clockDuration(recordingElapsed))
                .font(NotchType.captionMono)
                .monospacedDigit()
                .foregroundStyle(tint)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: NotchRadius.s, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: NotchRadius.s, style: .continuous)
                .strokeBorder(tint.opacity(0.28), lineWidth: 0.75)
        )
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
    private func sourceDetailCard(_ status: AgentSourceConnectionStatus, embedded: Bool) -> some View {
        let slot = barSlots.first(where: { $0.source == status.source })
        let latestSession = snapshot.sessions.first(where: { $0.source == status.source })
        let ringTag: String? = barSlots.count > 1 ? slot?.position.shortLabel : nil
        let remainingPercent = status.latestQuotaPercent.map { max(0, min(100, 100 - $0)) }
        let primaryColor = remainingPercent.map { NotchTheme.quotaColor(remainingPercent: $0) } ?? NotchPalette.textTertiary

        let content = VStack(alignment: .leading, spacing: 10) {
            // 1. 头部：环标 + 来源名 + 可选环位 + 状态指示 + 手动刷新
            HStack(spacing: 6) {
                if let slot {
                    ringSlotGlyph(slot: slot, color: primaryColor)
                } else {
                    Circle()
                        .fill(NotchTheme.connectionColor(for: status.state))
                        .frame(width: 6.5, height: 6.5)
                }

                Text(status.source.displayName)
                    .font(NotchType.headline)
                    .foregroundStyle(NotchPalette.textPrimary)

                if let ringTag {
                    Text(ringTag)
                        .font(NotchType.captionMedium)
                        .foregroundStyle(NotchPalette.textSecondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(NotchPalette.hoverOverlay, in: RoundedRectangle(cornerRadius: NotchRadius.xs, style: .continuous))
                }

                Spacer(minLength: NotchSpace.xxs)

                statusBadge(status: status, session: latestSession)

                if let onRefreshQuota {
                    let isRefreshing = refreshingSources.contains(status.source)
                    NotchIconButton(
                        systemName: "arrow.clockwise",
                        isLoading: isRefreshing,
                        size: 24,
                        helpText: "手动刷新 \(status.source.displayName) 额度"
                    ) {
                        onRefreshQuota(status.source)
                    }
                }
            }

            // 2. 额度池明细：不与头部重复；若无额度且摘要与头部状态一致则不再重复占行
            let quotaRows = resolvedQuotaRows(status: status, session: latestSession)
            if !quotaRows.isEmpty {
                VStack(spacing: NotchSpace.xs) {
                    ForEach(quotaRows) { row in
                        quotaProgressRow(row)
                    }
                }
            } else if status.summary != status.state.displayLabel && !status.summary.isEmpty {
                Text(status.summary)
                    .font(NotchType.calloutRegular)
                    .foregroundStyle(NotchPalette.textSecondary)
            }

            // 3. 当前会话上下文：项目名 + 模型名
            if let session = latestSession,
               (!session.projectName.isEmpty || !session.modelName.isEmpty) {
                Rectangle()
                    .fill(NotchPalette.separatorColor(for: contrast))
                    .frame(height: 0.5)

                HStack(spacing: NotchSpace.xs) {
                    if !session.projectName.isEmpty {
                        HStack(spacing: NotchSpace.xxs) {
                            Image(systemName: "folder")
                                .font(.system(size: 10.5))
                                .foregroundStyle(NotchPalette.textTertiary)
                            Text(session.projectName)
                                .font(NotchType.captionMedium)
                                .foregroundStyle(NotchPalette.textSecondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }

                    Spacer(minLength: NotchSpace.xxs)

                    if !session.modelName.isEmpty {
                        Text(session.modelName)
                            .font(NotchType.captionMono)
                            .foregroundStyle(NotchPalette.textTertiary)
                            .lineLimit(1)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(NotchPalette.hoverOverlay, in: RoundedRectangle(cornerRadius: NotchRadius.xs, style: .continuous))
                    }
                }
            }
        }

        if embedded {
            content.padding(NotchSpace.xxs)
        } else {
            content
                .padding(.horizontal, NotchSpace.sm)
                .padding(.vertical, 10)
                .obsidianCard(cornerRadius: NotchRadius.m)
        }
    }

    @ViewBuilder
    private func statusBadge(status: AgentSourceConnectionStatus, session: AgentSessionSnapshot?) -> some View {
        if status.state == .connected, let session {
            let isRunning = session.state == .running
            NotchStatusBadge(
                label: isRunning ? "运行中" : Self.relativeUpdateLabel(session.state, updatedAt: session.updatedAt),
                color: isRunning ? NotchPalette.success : NotchPalette.textTertiary,
                textColor: isRunning ? NotchPalette.success : NotchPalette.textTertiary
            )
        } else {
            let color = NotchTheme.connectionColor(for: status.state)
            NotchStatusBadge(label: status.state.displayLabel, color: color)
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
        return VStack(alignment: .leading, spacing: NotchSpace.xxs) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(row.title)
                    .lineLimit(1)
                    .help(row.title)
                    .font(NotchType.captionMedium)
                    .foregroundStyle(NotchPalette.textSecondary)

                if let resetText = row.resetText {
                    Text(resetText)
                        .help(resetText)
                        .font(NotchType.caption)
                        .foregroundStyle(NotchPalette.textTertiary)
                        .lineLimit(1)
                }

                Spacer(minLength: NotchSpace.xxs)

                Text("\(Int(row.remainingPercent.rounded()))%")
                    .font(NotchType.calloutMono)
                    .monospacedDigit()
                    .foregroundStyle(color)
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule(style: .circular)
                        .fill(NotchPalette.borderHairline)
                    if ratio > 0 {
                        Capsule(style: .circular)
                            .fill(color)
                            .frame(width: geo.size.width * CGFloat(ratio))
                    }
                }
            }
            .frame(height: 5)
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
                Circle().stroke(NotchPalette.borderStrong, lineWidth: 2.0)
                if progress > 0 {
                    Circle()
                        .trim(from: 1 - progress, to: 1)
                        .stroke(color, style: StrokeStyle(lineWidth: 2.0, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
            }
            .frame(width: 13, height: 13)
        } else {
            let isOuter = slot.position == .left
            ZStack {
                Circle()
                    .stroke(isOuter ? color : NotchPalette.borderStrong, lineWidth: isOuter ? 1.8 : 1.1)
                    .frame(width: 13, height: 13)
                Circle()
                    .stroke(isOuter ? NotchPalette.borderStrong : color, lineWidth: isOuter ? 1.1 : 1.8)
                    .frame(width: 7.5, height: 7.5)
            }
            .frame(width: 14, height: 14)
        }
    }

    static func formatResetTime(_ date: Date, now: Date = Date()) -> String {
        let delta = date.timeIntervalSince(now)
        if delta <= 0 { return "已到重置时间，待更新" }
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
