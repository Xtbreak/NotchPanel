import NotchPanelCore
import SwiftUI

/// 刘海常驻微交互条：
/// - 总宽度固定为 physicalNotchWidth + 22pt，右侧严格 0pt 贴合物理刘海
/// - 左侧 22pt 固定黑底内精确排布：4pt + 6pt 呼吸黄灯 + 3pt + 2.5pt 额度条 + 2.5pt + 2.5pt 上下文条 + 1.5pt
/// - AI 消息完成时，竖条触发短促锐利脉冲快闪，与录音慢速平滑呼吸一眼区分
public struct NotchBarView: View {
    public let geometry: NotchGeometrySnapshot
    public let isRecording: Bool
    public let isAIMonitorEnabled: Bool
    public let quotaPercent: Double?
    public let contextPercent: Double?
    public let completionFlashToken: UUID?
    public let onTap: () -> Void
    public let onHoverChange: (Bool) -> Void

    @ViewState private var isBreathingHigh = false
    @ViewState private var pulseIntensity: Double = 0

    public init(
        geometry: NotchGeometrySnapshot,
        isRecording: Bool,
        isAIMonitorEnabled: Bool,
        quotaPercent: Double?,
        contextPercent: Double?,
        completionFlashToken: UUID?,
        onTap: @escaping () -> Void,
        onHoverChange: @escaping (Bool) -> Void
    ) {
        self.geometry = geometry
        self.isRecording = isRecording
        self.isAIMonitorEnabled = isAIMonitorEnabled
        self.quotaPercent = quotaPercent
        self.contextPercent = contextPercent
        self.completionFlashToken = completionFlashToken
        self.onTap = onTap
        self.onHoverChange = onHoverChange
    }

    public var body: some View {
        ZStack(alignment: .leading) {
            // 纯黑刘海一体底板（圆角贴合 MacBook 物理刘海底部弧度）
            UnevenRoundedRectangle(
                topLeadingRadius: 0,
                bottomLeadingRadius: 10,
                bottomTrailingRadius: 10,
                topTrailingRadius: 0,
                style: .continuous
            )
            .fill(NotchTheme.notchBlack)

            // 左侧固定 22pt 指示区（总宽恒定，内部并排互不遮挡）
            HStack(spacing: 0) {
                Color.clear.frame(width: 4)

                // 1. 录音呼吸黄灯（6pt 直径，平滑循环呼吸）
                recordingDot
                    .frame(width: 6, height: 6)

                Color.clear.frame(width: 3)

                // 2. 额度竖条 + 上下文竖条（2.5pt + 2.5pt 间距 + 2.5pt）
                HStack(spacing: 2.5) {
                    verticalMicroBar(
                        percent: isAIMonitorEnabled ? quotaPercent : nil,
                        fillColor: NotchTheme.quotaColor(for: quotaPercent ?? 0)
                    )
                    verticalMicroBar(
                        percent: isAIMonitorEnabled ? contextPercent : nil,
                        fillColor: NotchTheme.contextColor(for: contextPercent ?? 0)
                    )
                }
                .overlay(alignment: .center) {
                    // 3. AI 消息完成脉冲快闪光晕（短促锐利冰蓝白闪光）
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(NotchTheme.completionPulse)
                        .frame(width: 9, height: 16)
                        .opacity(pulseIntensity * 0.92)
                        .blur(radius: pulseIntensity > 0 ? 1.8 : 0)
                        .allowsHitTesting(false)
                }

                Color.clear.frame(width: 1.5)
            }
            .frame(width: NotchGeometrySnapshot.fixedLeftExtension, height: geometry.notchHeight)
        }
        .frame(
            width: geometry.collapsedBarFrame.width,
            height: geometry.collapsedBarFrame.height
        )
        .contentShape(Rectangle())
        .onTapGesture {
            onTap()
        }
        .onHover { hovering in
            onHoverChange(hovering)
        }
        .onAppear {
            syncBreathingAnimation(recording: isRecording)
        }
        .onChange(of: isRecording) { _, newValue in
            syncBreathingAnimation(recording: newValue)
        }
        .onChange(of: completionFlashToken) { _, newValue in
            guard newValue != nil else { return }
            triggerCompletionPulse()
        }
    }

    @ViewBuilder
    private var recordingDot: some View {
        Circle()
            .fill(NotchTheme.recordingAmber)
            .opacity(isRecording ? (isBreathingHigh ? 1.0 : 0.30) : 0.0)
            .shadow(
                color: NotchTheme.recordingAmber.opacity(isRecording ? (isBreathingHigh ? 0.78 : 0.18) : 0),
                radius: isBreathingHigh ? 3.5 : 1.0
            )
    }

    @ViewBuilder
    private func verticalMicroBar(percent: Double?, fillColor: Color) -> some View {
        let barHeight: CGFloat = 16
        let clamped = max(0, min(100, percent ?? 0))
        let fillHeight = percent == nil ? 0 : max(3, barHeight * CGFloat(clamped / 100.0))

        ZStack(alignment: .bottom) {
            Capsule(style: .continuous)
                .fill(Color.white.opacity(percent == nil ? 0.0 : 0.24))
                .frame(width: 2.5, height: barHeight)

            if percent != nil {
                Capsule(style: .continuous)
                    .fill(pulseIntensity > 0.35 ? NotchTheme.completionPulse : fillColor)
                    .frame(width: 2.5, height: fillHeight)
                    .animation(.easeOut(duration: 0.25), value: fillHeight)
            }
        }
        .frame(width: 2.5, height: barHeight)
    }

    private func syncBreathingAnimation(recording: Bool) {
        if recording {
            isBreathingHigh = false
            withAnimation(.easeInOut(duration: 0.78).repeatForever(autoreverses: true)) {
                isBreathingHigh = true
            }
        } else {
            withAnimation(.easeOut(duration: 0.18)) {
                isBreathingHigh = false
            }
        }
    }

    /// 3 拍短促锐利脉冲快闪，与缓慢的录音呼吸灯肉眼一眼区分
    private func triggerCompletionPulse() {
        Task { @MainActor in
            for _ in 0..<3 {
                withAnimation(.easeOut(duration: 0.07)) {
                    pulseIntensity = 1.0
                }
                try? await Task.sleep(for: .milliseconds(110))
                withAnimation(.easeIn(duration: 0.11)) {
                    pulseIntensity = 0.08
                }
                try? await Task.sleep(for: .milliseconds(120))
            }
            withAnimation(.easeOut(duration: 0.16)) {
                pulseIntensity = 0
            }
        }
    }
}
