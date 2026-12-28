import NotchPanelCore
import SwiftUI

/// 与当前屏刘海条同宽的状态浮层。额度、会话与录音共享可用宽度，长内容纵向排布。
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
    private let availableSize: CGSize
    private let iconWidth: CGFloat = 14

    public init(
        snapshot: AgentMonitorSnapshot,
        geometry: NotchGeometrySnapshot = .forScreen(),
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
        availableSize = geometry.hoverPopoverFrame().size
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
        .frame(width: availableSize.width)
        .frame(maxHeight: availableSize.height, alignment: .top)
        .background {
            RoundedRectangle(cornerRadius: NotchRadius.notch, style: .continuous)
                .fill(LinearGradient(colors: [NotchTheme.notchBlack, NotchPalette.canvas],
                                     startPoint: .top, endPoint: .bottom))
        }
        .overlay {
            RoundedRectangle(cornerRadius: NotchRadius.notch, style: .continuous)
                .strokeBorder(NotchPalette.borderColor(for: contrast), lineWidth: 0.75)
                .allowsHitTesting(false)
        }
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: "打开工作台", onOpenWorkspace)
        .preferredColorScheme(.dark)
    }

    private var details: some View {
        let statuses = displayedStatuses
        return VStack(alignment: .leading, spacing: NotchSpace.xs) {
            if isRecording { recordingBanner }
            if !isAIMonitorEnabled || barSlots.isEmpty {
                Text(isAIMonitorEnabled ? "未选择额度监控来源" : "AI 监控已关闭")
                    .font(NotchType.callout)
                    .foregroundStyle(NotchPalette.textSecondary)
                    .padding(.vertical, NotchSpace.xxs)
            } else {
                ForEach(statuses) { status in
                    if isRecording || status.source != statuses.first?.source { separator }
                    sourceDetailCard(status)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, NotchGeometrySnapshot.ringCenterX - iconWidth / 2)
        .padding(.vertical, NotchSpace.xs)
        .contentShape(Rectangle())
        .onTapGesture(perform: onOpenWorkspace)
    }

    private var separator: some View {
        Rectangle()
            .fill(NotchPalette.separatorColor(for: contrast))
            .frame(height: contrast == .increased ? 1 : 0.5)
            .accessibilityHidden(true)
    }

    private var recordingBanner: some View {
        let tint = isRecordingPaused ? NotchPalette.warning : NotchPalette.recording
        return HStack(spacing: 5) {
            Image(systemName: isRecordingPaused ? "pause.fill" : "circle.fill")
                .font(.system(size: isRecordingPaused ? 10 : 7))
                .frame(width: iconWidth)
                .foregroundStyle(tint)
            Text("\(isRecordingPaused ? "已暂停" : "录音中") · \(recordingSourceMode.shortBadge)")
                .font(NotchType.calloutSemibold)
                .foregroundStyle(NotchPalette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Text(NotchFormatters.clockDuration(recordingElapsed))
                .font(NotchType.captionMono)
                .foregroundStyle(tint)
                .fixedSize()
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

    private func sourceDetailCard(_ status: AgentSourceConnectionStatus) -> some View {
        let session = snapshot.sessions.first { $0.source == status.source }
        let rows = resolvedQuotaRows(status: status, session: session)
        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 4) {
                headerLabels(status, session: session)
                if let onRefreshQuota {
                    NotchIconButton(
                        systemName: "arrow.clockwise",
                        isLoading: refreshingSources.contains(status.source),
                        size: 24,
                        helpText: "手动刷新 \(status.source.displayName) 额度"
                    ) { onRefreshQuota(status.source) }
                    .fixedSize()
                }
            }
            if !rows.isEmpty {
                ForEach(rows) { row in quotaProgressRow(row) }
            } else if !status.summary.isEmpty, status.summary != status.state.displayLabel {
                Text(status.summary)
                    .font(NotchType.calloutRegular)
                    .foregroundStyle(NotchPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let session, !session.projectName.isEmpty || !session.modelName.isEmpty {
                sessionFooter(session)
            }
        }
    }

    private func headerLabels(_ status: AgentSourceConnectionStatus, session: AgentSessionSnapshot?) -> some View {
        let slot = barSlots.first { $0.source == status.source }
        let current = status.state == .connected ? session : nil
        let state = current?.state.displayLabel ?? status.state.displayLabel
        let detail = current.map { Self.relativeUpdateLabel($0.state, updatedAt: $0.updatedAt) } ?? state
        let tint = current == nil ? NotchTheme.connectionColor(for: status.state)
            : (current?.state == .running ? NotchPalette.success : NotchPalette.textSecondary)
        let name = HStack(spacing: 5) {
            if let slot {
                let color = slot.remainingPercent.map { NotchTheme.quotaColor(remainingPercent: $0) }
                ringSlotGlyph(slot: slot, color: color ?? NotchPalette.textTertiary)
                    .frame(width: iconWidth, height: 16)
                    .accessibilityHidden(true)
            }
            Text(status.source.displayName)
                .font(NotchType.bodySemibold)
                .foregroundStyle(NotchPalette.textPrimary)
            if let slot, barSlots.count > 1 {
                Text(slot.position.shortLabel)
                    .font(NotchType.caption)
                    .foregroundStyle(NotchPalette.textTertiary)
            }
        }
        let badge = NotchStatusBadge(label: detail, color: tint)
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 4) {
                name.fixedSize()
                Spacer(minLength: 0)
                badge.fixedSize()
            }
            HStack(spacing: 4) {
                name.fixedSize()
                Spacer(minLength: 0)
                NotchStatusBadge(label: state, color: tint).fixedSize().notchHelp(detail)
            }
            VStack(alignment: .leading, spacing: 3) {
                name
                badge
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func sessionFooter(_ session: AgentSessionSnapshot) -> some View {
        HStack(spacing: 5) {
            if !session.projectName.isEmpty {
                Image(systemName: "folder")
                    .font(NotchType.caption)
                    .frame(width: iconWidth)
                    .accessibilityHidden(true)
                Text(session.projectName)
                    .font(NotchType.captionMedium)
                    .truncationMode(.middle)
                    .notchHelp(session.projectName)
            }
            if !session.modelName.isEmpty {
                if !session.projectName.isEmpty { Spacer(minLength: 0) }
                Text(session.modelName)
                    .font(NotchType.captionMono)
                    .truncationMode(.middle)
                    .notchHelp(session.modelName)
            }
        }
        .lineLimit(1)
        .foregroundStyle(NotchPalette.textSecondary)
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
            let title = Text(row.title)
                .font(NotchType.captionMedium)
                .foregroundStyle(NotchPalette.textPrimary)
            let value = Text("\(Int(row.remainingPercent.rounded()))%")
                .font(NotchType.calloutMono)
                .foregroundStyle(color)
                .fixedSize()
            if let resetText = row.resetText {
                let reset = Text(resetText).font(NotchType.caption).foregroundStyle(NotchPalette.textSecondary)
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        title.fixedSize()
                        reset.fixedSize()
                        Spacer(minLength: 0)
                        value
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            title.fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                            value
                        }
                        reset.fixedSize(horizontal: false, vertical: true)
                    }
                }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    title.fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    value
                }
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
            .frame(height: 4)
            .accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func ringSlotGlyph(slot: AgentQuotaBarSlot, color: Color) -> some View {
        if barSlots.count == 1 {
            let line = NotchGeometrySnapshot.singleRingStroke
            let diameter = NotchGeometrySnapshot.singleRingDiameter
            let progress: CGFloat = {
                guard let remaining = slot.remainingPercent else { return 0.12 }
                if remaining <= 0.5 { return 0 }
                return CGFloat(max(0.06, min(1.0, remaining / 100.0)))
            }()
            ZStack {
                Circle().stroke(Color.white.opacity(0.18), lineWidth: line)
                if progress > 0 {
                    Circle()
                        .trim(from: 1 - progress, to: 1)
                        .stroke(color, style: StrokeStyle(lineWidth: line, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
            }
            .frame(width: diameter, height: diameter)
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
