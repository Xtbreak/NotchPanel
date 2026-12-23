import NotchPanelCore
import SwiftUI

/// 刘海常驻微交互条：
/// - 总宽度固定为 physicalNotchWidth + 22pt，右侧严格 0pt 贴合物理刘海
/// - 左侧 22pt 固定黑底内精确排布：4pt + 6pt 录音呼吸黄灯 + 3pt + 7.5pt 额度竖条区 + 1.5pt
/// - 竖条仅展示 AI 账号使用额度（单来源展示 1 条，多选开启双条时分别展示左 / 右来源）
/// - 对应 AI 回复完成时，仅该来源所在竖条闪烁 2 秒，与录音慢速平滑呼吸一眼区分
public struct NotchBarView: View {
    public let geometry: NotchGeometrySnapshot
    public let isRecording: Bool
    public let isAIMonitorEnabled: Bool
    public let barSlots: [AgentQuotaBarSlot]
    public let completionEvent: AgentCompletionEvent?
    public let onTap: () -> Void
    public let onHoverChange: (Bool) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var isBreathingHigh = false
    @ViewState private var blinkIntensities: [AgentSource: Double] = [:]
    @ViewState private var blinkTasks: [AgentSource: Task<Void, Never>] = [:]

    public init(
        geometry: NotchGeometrySnapshot,
        isRecording: Bool,
        isAIMonitorEnabled: Bool,
        barSlots: [AgentQuotaBarSlot],
        completionEvent: AgentCompletionEvent?,
        onTap: @escaping () -> Void,
        onHoverChange: @escaping (Bool) -> Void
    ) {
        self.geometry = geometry
        self.isRecording = isRecording
        self.isAIMonitorEnabled = isAIMonitorEnabled
        self.barSlots = barSlots
        self.completionEvent = completionEvent
        self.onTap = onTap
        self.onHoverChange = onHoverChange
    }

    public var body: some View {
        ZStack(alignment: .leading) {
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

                recordingDot
                    .frame(width: 6, height: 6)

                Color.clear.frame(width: 3)

                quotaBarsArea
                    .frame(width: 7.5, height: 16, alignment: .center)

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
        .onDisappear {
            blinkTasks.values.forEach { $0.cancel() }
            blinkTasks.removeAll()
        }
        .onChange(of: isRecording) { _, newValue in
            syncBreathingAnimation(recording: newValue)
        }
        .onChange(of: completionEvent?.id) { _, newID in
            guard newID != nil, let event = completionEvent, isAIMonitorEnabled else { return }
            triggerCorrespondingBlink(for: event.source)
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
    private var quotaBarsArea: some View {
        if !isAIMonitorEnabled || barSlots.isEmpty {
            Color.clear
        } else if barSlots.count == 1, let single = barSlots.first {
            quotaMicroBar(slot: single, barWidth: 3.0)
        } else {
            HStack(spacing: 2.5) {
                ForEach(barSlots.prefix(2)) { slot in
                    quotaMicroBar(slot: slot, barWidth: 2.5)
                }
            }
        }
    }

    @ViewBuilder
    private func quotaMicroBar(slot: AgentQuotaBarSlot, barWidth: CGFloat) -> some View {
        let barHeight: CGFloat = 16
        let blink = blinkIntensities[slot.source] ?? 0
        let isBlinking = blink > 0.001
        let accent = NotchTheme.agentAccentColor(for: slot.source)

        let normalFillColor: Color = {
            if let percent = slot.usedPercent {
                return NotchTheme.agentQuotaBarColor(source: slot.source, percent: percent)
            }
            return accent.opacity(0.45)
        }()

        let normalHeight: CGFloat = {
            guard let percent = slot.usedPercent else { return 2.5 }
            let clamped = max(0, min(100, percent))
            return max(3, barHeight * CGFloat(clamped / 100.0))
        }()

        let activeFillHeight: CGFloat = isBlinking && blink > 0.35 ? barHeight : normalHeight
        let activeFillColor: Color = isBlinking && blink > 0.35 ? Color.white : normalFillColor
        let barOpacity: Double = isBlinking ? (0.20 + 0.80 * blink) : 1.0

        ZStack(alignment: .bottom) {
            Capsule(style: .continuous)
                .fill(Color.white.opacity(slot.usedPercent == nil ? 0.14 : 0.24))
                .frame(width: barWidth, height: barHeight)

            Capsule(style: .continuous)
                .fill(activeFillColor)
                .frame(width: barWidth, height: activeFillHeight)
                .animation(.easeOut(duration: 0.20), value: normalHeight)
        }
        .opacity(barOpacity)
        .overlay(alignment: .center) {
            if isBlinking && blink > 0.35 {
                Capsule(style: .continuous)
                    .fill(accent.opacity(0.85 * blink))
                    .frame(width: barWidth + 2.4, height: barHeight + 1.5)
                    .blur(radius: 2.2)
                    .allowsHitTesting(false)
            }
        }
        .frame(width: barWidth, height: barHeight)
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

    /// 对应来源竖条持续 2 秒清晰闪烁（与缓慢的录音呼吸灯一眼区分）
    private func triggerCorrespondingBlink(for source: AgentSource) {
        let targetSource: AgentSource
        if barSlots.contains(where: { $0.source == source }) {
            targetSource = source
        } else if barSlots.count == 1, let fallback = barSlots.first?.source {
            targetSource = fallback
        } else {
            return
        }

        blinkTasks[targetSource]?.cancel()
        blinkTasks[targetSource] = Task { @MainActor in
            defer {
                blinkTasks.removeValue(forKey: targetSource)
            }

            if reduceMotion {
                withAnimation(.easeInOut(duration: 0.15)) {
                    blinkIntensities[targetSource] = 1.0
                }
                try? await Task.sleep(for: .milliseconds(1700))
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.15)) {
                    blinkIntensities[targetSource] = 0
                }
                return
            }

            // 5 次明暗高对比闪烁 + 柔和收尾，总时长约 2.0 秒
            for cycle in 0..<5 {
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.08)) {
                    blinkIntensities[targetSource] = 1.0
                }
                try? await Task.sleep(for: .milliseconds(210))
                guard !Task.isCancelled else { return }
                if cycle < 4 {
                    withAnimation(.easeIn(duration: 0.08)) {
                        blinkIntensities[targetSource] = 0.08
                    }
                    try? await Task.sleep(for: .milliseconds(180))
                } else {
                    withAnimation(.easeOut(duration: 0.23)) {
                        blinkIntensities[targetSource] = 0
                    }
                    try? await Task.sleep(for: .milliseconds(230))
                }
            }
            if !Task.isCancelled {
                blinkIntensities[targetSource] = 0
            }
        }
    }
}
