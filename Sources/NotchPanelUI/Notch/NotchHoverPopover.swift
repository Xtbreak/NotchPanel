import NotchPanelCore
import SwiftUI

/// 鼠标悬停刘海时在下方轻弹的近黑石墨状态气泡：
/// 展示单环 / 外环与内环分别对应哪个 AI、各来源连接状态与账号使用额度明细。
public struct NotchHoverPopoverView: View {
    public let snapshot: AgentMonitorSnapshot
    public let barSlots: [AgentQuotaBarSlot]
    public let isAIMonitorEnabled: Bool
    public let isRecording: Bool
    public let recordingSourceMode: AudioSourceMode
    public let recordingElapsed: TimeInterval
    public let onOpenWorkspace: () -> Void

    public init(
        snapshot: AgentMonitorSnapshot,
        barSlots: [AgentQuotaBarSlot],
        isAIMonitorEnabled: Bool,
        isRecording: Bool,
        recordingSourceMode: AudioSourceMode,
        recordingElapsed: TimeInterval,
        onOpenWorkspace: @escaping () -> Void
    ) {
        self.snapshot = snapshot
        self.barSlots = barSlots
        self.isAIMonitorEnabled = isAIMonitorEnabled
        self.isRecording = isRecording
        self.recordingSourceMode = recordingSourceMode
        self.recordingElapsed = recordingElapsed
        self.onOpenWorkspace = onOpenWorkspace
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 9) {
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
                ringLegendHeader

                VStack(spacing: 6) {
                    ForEach(displayedStatuses) { status in
                        sourceStatusCard(status)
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

    private var ringLegendHeader: some View {
        HStack(spacing: 8) {
            ForEach(barSlots) { slot in
                let remaining = slot.remainingPercent
                let tierColor = remaining.map { NotchTheme.quotaColor(remainingPercent: $0) } ?? NotchTheme.textTertiary

                HStack(spacing: 6) {
                    ringSlotGlyph(slot: slot, color: tierColor)

                    Text(barSlots.count > 1 ? "\(slot.position.shortLabel)：\(slot.source.displayName)" : slot.source.displayName)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(NotchTheme.textPrimary)

                    Text(remaining.map { "剩 \(Int($0.rounded()))%" } ?? "—")
                        .font(.system(size: 11, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(remaining == nil ? NotchTheme.textTertiary : tierColor)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(NotchTheme.subtleBorder, lineWidth: 0.6)
                )
            }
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
                Circle().stroke(Color.white.opacity(0.20), lineWidth: 1.8)
                if progress > 0 {
                    Circle()
                        .trim(from: 1 - progress, to: 1)
                        .stroke(color, style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
            }
            .frame(width: 11, height: 11)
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

    @ViewBuilder
    private func sourceStatusCard(_ status: AgentSourceConnectionStatus) -> some View {
        let latestSession = snapshot.sessions.first(where: { $0.source == status.source })
        let ringTag: String? = barSlots.count > 1
            ? barSlots.first(where: { $0.source == status.source })?.position.shortLabel
            : nil
        let remainingPercent = status.latestQuotaPercent.map { max(0, min(100, 100 - $0)) }
        let tier = remainingPercent.map { AgentQuotaTier.from(remainingPercent: $0) }
        let displaySummary: String = {
            if status.state == .connected, let remainingPercent {
                return "已连接 · 剩 \(Int(remainingPercent.rounded()))%"
            }
            return status.summary
        }()

        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Circle()
                    .fill(NotchTheme.connectionColor(for: status.state))
                    .frame(width: 6, height: 6)

                Text(status.source.displayName)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(NotchTheme.textPrimary)

                if let ringTag {
                    Text(ringTag)
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(NotchTheme.textSecondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(Color.white.opacity(0.08), in: Capsule())
                }

                if let tier {
                    let tierColor = NotchTheme.quotaTierColor(for: tier)
                    Text(tier.displayLabel)
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(tierColor)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(tierColor.opacity(0.14), in: Capsule())
                }

                Spacer()

                Text(displaySummary)
                    .font(.system(size: 10.5, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(NotchTheme.connectionColor(for: status.state))
            }

            HStack(spacing: 10) {
                if let five = latestSession?.fiveHourQuota {
                    metricPill(
                        label: "5小时剩",
                        valueText: "\(Int(five.remainingPercent.rounded()))%",
                        color: NotchTheme.quotaColor(remainingPercent: five.remainingPercent)
                    )
                }
                if let weekly = latestSession?.weeklyQuota {
                    metricPill(
                        label: "周剩",
                        valueText: "\(Int(weekly.remainingPercent.rounded()))%",
                        color: NotchTheme.quotaColor(remainingPercent: weekly.remainingPercent)
                    )
                }
                if latestSession?.fiveHourQuota == nil && latestSession?.weeklyQuota == nil,
                   let rem = remainingPercent {
                    metricPill(
                        label: "\(status.latestQuotaLabel ?? "额度")剩",
                        valueText: "\(Int(rem.rounded()))%",
                        color: NotchTheme.quotaColor(remainingPercent: rem)
                    )
                }

                Spacer()

                if let session = latestSession {
                    Text(session.state.displayLabel)
                        .font(.system(size: 10))
                        .foregroundStyle(session.state == .running ? NotchTheme.contextNormal : NotchTheme.textTertiary)
                }
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .obsidianCard(cornerRadius: 8)
    }

    @ViewBuilder
    private func metricPill(label: String, valueText: String, color: Color) -> some View {
        HStack(spacing: 3) {
            Text(label)
                .font(.system(size: 10))
                .foregroundStyle(NotchTheme.textTertiary)
            Text(valueText)
                .font(.system(size: 10.5, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(color)
        }
    }
}
