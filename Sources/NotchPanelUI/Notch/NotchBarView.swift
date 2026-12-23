import NotchPanelCore
import SwiftUI

/// 刘海常驻微交互条：
/// - 总宽度固定为 physicalNotchWidth + 22pt，右侧严格 0pt 贴合物理刘海
/// - 左侧 22pt 固定黑底内精确排布：3pt + 5.5pt 录音呼吸黄灯 + 2pt + 10pt 额度指示区 + 1.5pt
/// - 单来源展示环形额度进度环，双来源并排展示左 / 右额度竖条
/// - 对应 AI 回复完成时，仅该来源所在图形闪烁 2 秒，与录音慢速平滑呼吸一眼区分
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
                Color.clear.frame(width: 3)

                recordingDot
                    .frame(width: 5.5, height: 5.5)

                Color.clear.frame(width: 2)

                quotaBarsArea
                    .frame(width: 10, height: 16, alignment: .center)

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
            quotaProgressRing(slot: single)
        } else {
            HStack(spacing: 2.5) {
                ForEach(barSlots.prefix(2)) { slot in
                    quotaMicroBar(slot: slot, barWidth: 2.5)
                }
            }
        }
    }

    @ViewBuilder
    private func quotaProgressRing(slot: AgentQuotaBarSlot) -> some View {
        let blink = blinkIntensities[slot.source] ?? 0
        let isBlinking = blink > 0.001
        let isBrightPeak = isBlinking && blink > 0.35
        let accent = NotchTheme.agentAccentColor(for: slot.source)

        let normalStrokeColor: Color = {
            if let percent = slot.usedPercent {
                return NotchTheme.agentQuotaBarColor(source: slot.source, percent: percent)
            }
            return accent.opacity(0.50)
        }()

        let normalProgress: CGFloat = {
            guard let percent = slot.usedPercent else { return 0.14 }
            let clamped = max(0, min(100, percent))
            return max(0.08, CGFloat(clamped / 100.0))
        }()

        let ringProgress: CGFloat = isBrightPeak ? 1.0 : normalProgress
        let strokeColor: Color = isBrightPeak ? Color.white : normalStrokeColor
        let ringOpacity: Double = isBlinking ? (0.20 + 0.80 * blink) : 1.0

        ZStack {
            Circle()
                .stroke(
                    Color.white.opacity(slot.usedPercent == nil ? 0.16 : 0.24),
                    lineWidth: 1.8
                )

            Circle()
                .trim(from: 0, to: ringProgress)
                .stroke(
                    strokeColor,
                    style: StrokeStyle(lineWidth: 1.8, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .animation(.easeOut(duration: 0.22), value: normalProgress)
        }
        .frame(width: 8.2, height: 8.2)
        .opacity(ringOpacity)
        .overlay {
            if isBrightPeak {
                Circle()
                    .stroke(accent.opacity(0.90 * blink), lineWidth: 2.4)
                    .frame(width: 9.2, height: 9.2)
                    .blur(radius: 1.9)
                    .allowsHitTesting(false)
            }
        }
        .frame(width: 10, height: 10)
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
