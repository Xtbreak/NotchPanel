import NotchPanelCore
import SwiftUI

/// 鼠标悬停刘海时在下方轻弹的原生毛玻璃状态气泡，列出所有活跃 AI 会话明细
public struct NotchHoverPopoverView: View {
    public let snapshot: AgentMonitorSnapshot
    public let isAIMonitorEnabled: Bool
    public let isRecording: Bool
    public let recordingSourceMode: AudioSourceMode
    public let recordingElapsed: TimeInterval
    public let onOpenWorkspace: () -> Void

    public init(
        snapshot: AgentMonitorSnapshot,
        isAIMonitorEnabled: Bool,
        isRecording: Bool,
        recordingSourceMode: AudioSourceMode,
        recordingElapsed: TimeInterval,
        onOpenWorkspace: @escaping () -> Void
    ) {
        self.snapshot = snapshot
        self.isAIMonitorEnabled = isAIMonitorEnabled
        self.isRecording = isRecording
        self.recordingSourceMode = recordingSourceMode
        self.recordingElapsed = recordingElapsed
        self.onOpenWorkspace = onOpenWorkspace
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if isRecording {
                HStack(spacing: 8) {
                    Circle()
                        .fill(NotchTheme.recordingAmber)
                        .frame(width: 7, height: 7)
                    Text("录音中 · \(recordingSourceMode.shortBadge)")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(NotchTheme.recordingAmber)
                    Spacer()
                    Text(formatDuration(recordingElapsed))
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(NotchTheme.textSecondary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(NotchTheme.recordingAmber.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }

            if !isAIMonitorEnabled {
                Text("AI 监控已关闭 · 点击刘海打开工作台")
                    .font(.system(size: 12))
                    .foregroundStyle(NotchTheme.textSecondary)
            } else if snapshot.sessions.isEmpty {
                Text("暂无活跃 AI 会话 · 点击刘海打开工作台")
                    .font(.system(size: 12))
                    .foregroundStyle(NotchTheme.textSecondary)
            } else {
                HStack {
                    Text("AI 活跃会话")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(NotchTheme.textSecondary)
                    Spacer()
                    Text("左条: 额度 · 右条: 上下文")
                        .font(.system(size: 10))
                        .foregroundStyle(NotchTheme.textTertiary)
                }

                VStack(spacing: 8) {
                    ForEach(snapshot.sessions) { session in
                        sessionRow(session)
                    }
                }
            }
        }
        .padding(12)
        .frame(width: 318)
        .background {
            ZStack {
                VisualEffectView(material: .popover, blendingMode: .behindWindow)
                Color.black.opacity(0.45)
            }
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(NotchTheme.hairlineBorder, lineWidth: 1)
        }
        .onTapGesture {
            onOpenWorkspace()
        }
    }

    @ViewBuilder
    private func sessionRow(_ session: AgentSessionSnapshot) -> some View {
        let isPrimary = session.id == snapshot.primarySessionID
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text(session.source.shortTag)
                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(isPrimary ? Color.black : NotchTheme.textPrimary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(
                        isPrimary ? NotchTheme.quotaNormal : Color.white.opacity(0.14),
                        in: Capsule()
                    )

                Text(session.projectName)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(NotchTheme.textPrimary)
                    .lineLimit(1)

                Spacer()

                Text(session.state.displayLabel)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(session.state == .running ? NotchTheme.contextNormal : NotchTheme.textSecondary)
            }

            HStack(spacing: 10) {
                metricPill(
                    label: "上下文",
                    valueText: session.contextUsedPercent.map { "\(Int($0.rounded()))%" } ?? "—",
                    color: NotchTheme.contextColor(for: session.contextUsedPercent ?? 0)
                )

                if let five = session.fiveHourQuota {
                    metricPill(
                        label: "5h",
                        valueText: "\(Int(five.usedPercent.rounded()))%",
                        color: NotchTheme.quotaColor(for: five.usedPercent)
                    )
                }

                if let weekly = session.weeklyQuota {
                    metricPill(
                        label: "周",
                        valueText: "\(Int(weekly.usedPercent.rounded()))%",
                        color: NotchTheme.quotaColor(for: weekly.usedPercent)
                    )
                } else if session.fiveHourQuota == nil {
                    metricPill(label: "额度", valueText: "本地不可见", color: NotchTheme.textTertiary)
                }

                Spacer()

                Text(session.modelName)
                    .font(.system(size: 10))
                    .foregroundStyle(NotchTheme.textTertiary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .background(
            isPrimary ? NotchTheme.cardSurfaceSelected : NotchTheme.cardSurface,
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
    }

    @ViewBuilder
    private func metricPill(label: String, valueText: String, color: Color) -> some View {
        HStack(spacing: 3) {
            Text(label)
                .font(.system(size: 10))
                .foregroundStyle(NotchTheme.textTertiary)
            Text(valueText)
                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(color)
        }
    }

    private func formatDuration(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }
}
